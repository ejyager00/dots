#!/usr/bin/env -S guile --no-auto-compile -s
!#
;;; Convert Gnote notes to Markdown.
;;; Usage: gnote2md                      list notes
;;;        gnote2md NOTE...              print to stdout
;;;        gnote2md -o DIR [-f] NOTE...  write DIR/<title>.md (-f: overwrite)
;;; NOTE is a .note file, or a case-insensitive part of a note's title.
;;; Notes are read from $XDG_DATA_HOME/gnote/ and never modified.

(use-modules (ice-9 ftw)
             (ice-9 match)
             (ice-9 regex)
             (srfi srfi-1)
             (sxml simple))

(setlocale LC_ALL "")
(set-port-encoding! (current-output-port) "UTF-8")

(define note-dir
  (string-append (or (getenv "XDG_DATA_HOME")
                     (string-append (getenv "HOME") "/.local/share"))
                 "/gnote"))

(define (die fmt . args)
  (apply format (current-error-port) (string-append "gnote2md: " fmt "~%") args)
  (exit 1))

;;; Reading

(define (local-name sym)
  "Strip the namespace: http://.../tomboy/size:huge -> huge."
  (let ((s (symbol->string sym)))
    (string->symbol (substring s (1+ (or (string-rindex s #\:) -1))))))

(define (find-element name node)
  (match node
    (((? symbol? tag) . children)
     (if (eq? (local-name tag) name)
         node
         (any (lambda (c) (find-element name c)) children)))
    (_ #f)))

(define (text-of node)
  (match node
    ((? string? s) s)
    (('@ . _) "")
    (((? symbol?) . children) (string-concatenate (map text-of children)))
    (_ "")))

(define (read-note file)
  "Return (title . note-content) for FILE."
  (let* ((doc (call-with-input-file file xml->sxml #:encoding "UTF-8"))
         (title (find-element 'title doc))
         (content (find-element 'note-content doc)))
    (unless (and title content) (die "~a: not a Gnote note" file))
    (cons (string-trim-both (text-of title)) content)))

;;; Content tree -> lines.  A line is (bullet? depth run ...); a run is
;;; (styles . string).  Styles can span newlines, so they are kept per run.

(define (content->lines content)
  (define lines '())
  (define bullet? #f)
  (define line-depth 0)
  (define runs '())
  (define (flush! depth)
    (set! lines (cons (cons* bullet? line-depth (reverse runs)) lines))
    (set! bullet? #f)
    (set! line-depth depth)
    (set! runs '()))
  (define (flush-pending! depth)
    (if (or bullet? (pair? runs))
        (flush! depth)
        (set! line-depth depth)))
  (define (push! styles s)
    (unless (string-null? s) (set! runs (cons (cons styles s) runs))))
  (define (walk node styles depth)
    (match node
      ((? string? s)
       (match (string-split s #\newline)
         ((first . rest)
          (push! styles first)
          (for-each (lambda (s) (flush! depth) (push! styles s)) rest))))
      (('@ . _) #t)
      (((? symbol? tag) . children)
       (define (walk-children styles depth)
         (for-each (lambda (c) (walk c styles depth)) children))
       (case (local-name tag)
         ((list)
          (walk-children styles (1+ depth))
          (flush-pending! depth))
         ((list-item)
          (flush-pending! depth)
          (set! bullet? #t)
          (walk-children styles depth))
         ((note-content) (walk-children styles depth))
         (else => (lambda (style)
                    (walk-children (lset-adjoin eq? styles style) depth)))))
      (_ #t)))
  (walk content '() 0)
  (flush! 0)
  (reverse lines))

;;; Lines -> Markdown

(define (blank? s) (string-null? (string-trim-both s)))

(define (merge-runs runs)
  "Join adjacent runs with equal styles; whitespace carries no style."
  (fold-right
   (lambda (run acc)
     (let ((run (if (blank? (cdr run)) (cons '() (cdr run)) run)))
       (match acc
         (((styles . s) . rest)
          (if (lset= eq? styles (car run))
              (cons (cons styles (string-append (cdr run) s)) rest)
              (cons run acc)))
         (() (list run)))))
   '() runs))

(define (escape s)
  (regexp-substitute/global #f "[]\\`*_~<[]" s
                            'pre (lambda (m) (string-append "\\" (match:substring m)))
                            'post))

(define (render-run run)
  (match run
    ((styles . s)
     (let* ((core (string-trim-both s))
            (lead (substring s 0 (or (string-skip s char-set:whitespace) 0)))
            (trail (substring s (1+ (or (string-skip-right s char-set:whitespace)
                                        (1- (string-length s))))))
            (has? (lambda (style) (memq style styles)))
            (wrap (lambda (style open close s)
                    (if (has? style) (string-append open s close) s))))
       (if (blank? s)
           s
           (string-append
            lead
            (wrap 'bold "**" "**"
             (wrap 'italic "*" "*"
              (wrap 'strikethrough "~~" "~~"
               (wrap 'underline "<u>" "</u>"
                (wrap 'highlight "<mark>" "</mark>"
                 (cond ((has? 'internal) (string-append "[[" core "]]"))
                       ((and (has? 'url) (string-contains core "://"))
                        (string-append "<" core ">"))
                       ((has? 'monospace) (string-append "`" core "`"))
                       (else (escape core))))))))
            trail))))))

(define (render-runs runs)
  (string-trim-both (string-concatenate (map render-run (merge-runs runs)))))

(define heading-styles '(bold large huge))

(define (heading? runs)
  "True if every visible run is bold or enlarged, i.e. the line is a heading."
  (every (match-lambda
           ((styles . s)
            (or (blank? s) (pair? (lset-intersection eq? styles heading-styles)))))
         runs))

(define (render-line line)
  "Return (kind . markdown)."
  (match line
    ((bullet? depth . runs)
     (let ((s (render-runs runs))
           (indent (lambda (n) (make-string (* 2 (max 0 n)) #\space))))
       (cond
        ((string-null? s) '(blank . ""))
        (bullet? (cons 'bullet (string-append (indent (1- depth)) "- " s)))
        ((> depth 0) (cons 'continuation (string-append (indent depth) s)))
        ;; Hand-typed "1. " and "- " lines are already Markdown lists.
        ((string-match "^([0-9]+[.)]|[-+]) " s) (cons 'typed-list s))
        ((heading? runs)
         (cons 'heading
               (string-append
                "## " (render-runs
                       (map (match-lambda
                              ((styles . s)
                               (cons (lset-difference eq? styles heading-styles) s)))
                            runs)))))
        ((string-match "^(#|>|=|--)" s) (cons 'text (string-append "\\" s)))
        (else (cons 'text s)))))))

(define (join-lines lines)
  "Join rendered LINES, separating blocks and preserving Gnote's line breaks."
  (let loop ((lines lines) (prev 'blank) (acc '()))
    (match lines
      (() (string-concatenate (reverse (cons "\n" acc))))
      ;; Blank lines inside a list would only make it loose; the separator
      ;; below re-adds one wherever the kind of block changes.
      (((kind . s) . rest)
       (if (eq? kind 'blank)
           (loop rest (if (eq? prev 'bullet) prev 'blank) acc)
           (loop rest kind
                 (cons* s
                        (cond
                         ((null? acc) "")
                         ((and (eq? kind prev) (memq kind '(bullet typed-list)))
                          "\n")
                         ((and (eq? prev 'continuation) (eq? kind 'bullet)) "\n")
                         ((or (eq? kind 'continuation)
                              (and (eq? kind 'text) (eq? prev 'text)))
                          "  \n")            ;hard line break
                         (else "\n\n"))
                        acc)))))))

(define (note->markdown note)
  (match note
    ((title . content)
     (let* ((lines (content->lines content))
            ;; Gnote repeats the title as the first line of the body.
            (body (match lines
                    (((_ _ . runs) . rest)
                     (if (string=? title (string-trim-both
                                          (string-concatenate (map cdr runs))))
                         rest
                         lines)))))
       (join-lines (cons (cons 'heading (string-append "# " (escape title)))
                         (map render-line body)))))))

;;; Command line

(define (all-notes)
  (map (lambda (f) (read-note (string-append note-dir "/" f)))
       (or (scandir note-dir (lambda (f) (string-suffix? ".note" f))) '())))

(define (find-note arg)
  (if (and (string-suffix? ".note" arg) (file-exists? arg))
      (read-note arg)
      (let* ((notes (all-notes))
             (exact (filter (lambda (n) (string-ci=? arg (car n))) notes))
             (found (if (pair? exact)
                        exact
                        (filter (lambda (n) (string-contains-ci (car n) arg))
                                notes))))
        (match found
          ((note) note)
          (() (die "no note matches '~a'" arg))
          (_ (die "'~a' is ambiguous: ~a" arg
                  (string-join (map car found) ", ")))))))

(define (write-note note dir force?)
  (let ((file (string-append
               dir "/" (string-map (lambda (c) (if (char=? c #\/) #\- c))
                                   (car note))
               ".md")))
    (when (and (file-exists? file) (not force?))
      (die "~a exists (use -f to overwrite)" file))
    (let ((markdown (note->markdown note)))
      (call-with-output-file file
        (lambda (port) (display markdown port))
        #:encoding "UTF-8"))
    (format #t "~a~%" file)))

(define (usage)
  (display "Usage: gnote2md [-o DIR [-f]] [NOTE...]
NOTE is a .note file or part of a title; with no NOTE, list notes.
"))

(let loop ((args (cdr (command-line))) (dir #f) (force? #f) (names '()))
  (match args
    (((or "-h" "--help") . _) (usage))
    (("-o" d . rest) (loop rest d force? names))
    (("-f" . rest) (loop rest dir #t names))
    (((? (lambda (a) (string-prefix? "-" a)) a) . _)
     (die "unknown or incomplete option '~a'" a))
    ((name . rest) (loop rest dir force? (cons name names)))
    (()
     (when (and dir (not (file-exists? dir))) (die "no such directory: ~a" dir))
     (if (null? names)
         (for-each (lambda (n) (format #t "~a~%" (car n))) (all-notes))
         (for-each (lambda (note)
                     (if dir
                         (write-note note dir force?)
                         (display (note->markdown note))))
                   (map find-note (reverse names)))))))
