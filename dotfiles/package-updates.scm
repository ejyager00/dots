#!/usr/bin/env -S guile --no-auto-compile -s
!#
;;; Report upstream updates for the packages defined in the personal channel.
;;; Usage: package-updates [-v] [CHANNEL-DIR]   (default: ~/.guix-channel/guix)
;;; Everything goes through `guix refresh'; %custom-checks below is a fallback
;;; for packages it cannot check.  The channel's own updaters, in
;;; (guix import ejyager00), only load from a pulled channel, not via -L, so
;;; the fallback covers them until then.
;;; -v also prints guix refresh's raw output.

(use-modules (ice-9 format)
             (ice-9 match)
             (ice-9 popen)
             (ice-9 regex)
             (ice-9 textual-ports)
             (srfi srfi-1)
             (srfi srfi-26))

(define home (getenv "HOME"))
(define args (cdr (command-line)))
(define verbose? (member "-v" args))
(define channel-dir
  (match (remove (cut string=? "-v" <>) args)
    ((dir . _) dir)
    (_ (string-append home "/.guix-channel/guix"))))

(define (run . cmd)
  "Run CMD with stderr merged into stdout; return trimmed output, or #f on
failure."
  (let* ((port (apply open-pipe* OPEN_READ "sh" "-c" "exec \"$@\" 2>&1" "sh" cmd))
         (out  (get-string-all port)))
    (and (zero? (status:exit-val (close-pipe port)))
         (string-trim-right out))))

(define (run* . cmd)
  "Like run, but return output even on failure."
  (let* ((port (apply open-pipe* OPEN_READ "sh" "-c" "exec \"$@\" 2>&1" "sh" cmd))
         (out  (get-string-all port)))
    (close-pipe port)
    out))

(define (json-field url filter)
  "Fetch URL and extract FILTER with jq, or #f."
  (let ((auth (getenv "GUIX_GITHUB_TOKEN")))
    (and=> (run "sh" "-c"
                (string-append
                 "curl -fsSL "
                 (if (and auth (string-contains url "api.github.com"))
                     "-H \"Authorization: Bearer $GUIX_GITHUB_TOKEN\" "
                     "")
                 "\"$0\" | jq -er \"$1\"")
                url filter)
           (lambda (s) (and (not (string-null? s)) s)))))

(define (github-release repo prefix)
  "Latest non-prerelease tag of REPO with PREFIX stripped."
  (lambda (_)
    (and=> (json-field (string-append "https://api.github.com/repos/" repo
                                      "/releases/latest")
                       ".tag_name")
           (lambda (tag)
             (if (string-prefix? prefix tag)
                 (substring tag (string-length prefix))
                 tag)))))

;; name -> (lambda (current-version) latest-version-or-#f)
(define %custom-checks
  `(("codex"            . ,(github-release "openai/codex" "rust-v"))
    ("t3code"           . ,(github-release "pingdotgg/t3code" "v"))
    ("brave-origin-bin" . ,(github-release "brave/brave-browser" "v"))
    ;; go-fetch-vendored origins: no updater can follow them.
    ("tailscale"        . ,(github-release "tailscale/tailscale" "v"))
    ("tailscaled"       . ,(github-release "tailscale/tailscale" "v"))
    ("opentofu"         . ,(github-release "opentofu/opentofu" "v"))
    ("ghostty"
     ;; Debian revision tags (1.4.0+2) map to versions like 1.4.0-2.
     . ,(lambda (_)
          (and=> ((github-release "dariogriffo/ghostty-debian" "") #f)
                 (cut string-map (lambda (c) (if (char=? c #\+) #\- c)) <>))))
    ("muse-code"
     . ,(lambda (_)
          (json-field "https://api.meta.ai/muse-code/channels/muse-stable"
                      ".version")))
    ("antigravity-cli"
     ;; The manifest's "version" lacks the build id; the URL has both.
     . ,(lambda (_)
          (and=> (json-field
                  "https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_amd64.json"
                  ".url")
                 (lambda (url)
                   (and=> (string-match "/antigravity-cli/([^/]+)/" url)
                          (cut match:substring <> 1))))))
    ("porter"
     ;; Commit-pinned: compare git-version's short hash against HEAD.
     . ,(lambda (current)
          (and=> (run "git" "ls-remote" "https://github.com/ejyager00/porter"
                      "HEAD")
                 (lambda (out)
                   (let ((head (substring out 0 7))
                         (base (string-join
                                (drop-right (string-split current #\-) 1)
                                "-")))
                     (if (string-suffix? head current)
                         current
                         (string-append base "-?." head)))))))))

;;; Channel packages: `guix package -A' rows whose location is in CHANNEL-DIR.
(define packages                        ;list of (name . version)
  (filter-map
   (lambda (line)
     (match (map string-trim-both (string-split line #\tab))
       ((name version _ location)
        ;; Locations are relative to the load path, or absolute when the
        ;; file differs from the pulled channel's copy.
        (let ((file (car (string-split location #\:))))
          (and (if (absolute-file-name? file)
                   (string-prefix? (string-append channel-dir "/") file)
                   (file-exists? (string-append channel-dir "/" file)))
               (cons name version))))
       (_ #f)))
   (string-split (or (run "guix" "package" "-L" channel-dir "-A")
                     (error "guix package -A failed"))
                 #\newline)))

;;; Results: list of (name current latest-or-#f).
(define refresh-results
  (let* ((specs (filter-map (match-lambda
                              ((name . version)
                               (string-append name "@" version)))
                            packages))
         (out   (apply run* "guix" "refresh" "-L" channel-dir specs)))
    (when verbose? (display out) (newline))
    (filter-map
     (lambda (line)
       (cond
        ((string-match ": ([^ ]+) would be upgraded from ([^ ]+) to ([^ ]+)$"
                       line)
         => (lambda (m) (map (cut match:substring m <>) '(1 2 3))))
        ((string-match ": ([^ ]+) is already the latest version of ([^ ]+)$"
                       line)
         => (lambda (m)
              (let ((v (match:substring m 1)))
                (list (match:substring m 2) v v))))
        ((or (string-match "no updater for ([^ ]+)$" line)
             (string-match "failed to determine available releases for ([^ ]+)$"
                           line))
         => (lambda (m)
              (let ((name (match:substring m 1)))
                (list name (assoc-ref packages name) #f))))
        (else #f)))
     (string-split out #\newline))))

(define (checked? name)
  (any (match-lambda ((n _ new) (and new (string=? n name)))) refresh-results))

(define custom-results
  (filter-map (match-lambda
                ((name . version)
                 (and (not (checked? name))
                      (and=> (assoc-ref %custom-checks name)
                             (lambda (check)
                               (list name version
                                     (false-if-exception (check version))))))))
              packages))

(define results
  (sort (append (filter (match-lambda ((n _ _) (not (assoc n custom-results))))
                        refresh-results)
                custom-results)
        (lambda (a b) (string<? (car a) (car b)))))

(define (section title rows fmt)
  (unless (null? rows)
    (format #t "~a~%" title)
    (for-each fmt rows)
    (newline)))

(define width
  (apply max 0 (map (compose string-length car) results)))

(section "Updates available:"
         (filter (match-lambda ((_ cur new) (and new (not (string=? cur new)))))
                 results)
         (match-lambda
           ((name cur new)
            (format #t "  ~va  ~a -> ~a~%" width name cur new))))

(section "Could not check:"
         (filter (match-lambda ((_ _ new) (not new))) results)
         (match-lambda
           ((name cur _) (format #t "  ~va  ~a~%" width name cur))))

(let ((current (filter-map (match-lambda
                             ((name cur new)
                              (and new (string=? cur new) name)))
                           results)))
  (unless (null? current)
    (format #t "Up to date: ~a~%" (string-join current ", "))))

(let ((missing (remove (lambda (p) (assoc (car p) results)) packages)))
  (unless (null? missing)
    (format #t "~%Not reported (try -v): ~a~%"
            (string-join (map car missing) ", "))))
