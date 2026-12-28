;; ~/.dots/home-config.scm
(eval-when (expand load eval)
  (add-to-load-path (dirname (current-filename))))

(use-modules
  (gnu home)
  (gnu home services)
  (gnu home services desktop)
  (gnu home services gnupg)
  (gnu home services shells)
  (gnu home services shepherd)
  (gnu home services sound)
  (gnu home services ssh)
  (gnu packages)
  (gnu packages gnupg)
  (gnu services)
  (gnu services shepherd)
  (gnu system shadow)
  (guix gexp)
  (ejyager00 home template)
  (ejyager00 packages porter)
  (dotfiles packages)
  (dotfiles porter))

;;; Resolve binaries to absolute store paths so autostart never depends on
;;; PATH ordering between the system and home profiles.
(define
  (bin spec name)
  (file-append (specification->package spec) "/bin/" name))

(define %sway-autostart
  (substituted-file
   "sway-guix-autostart"
   (local-file "dotfiles/sway/guix-autostart.in")
   `(("dbus-update-activation-environment"
      . ,(bin "dbus" "dbus-update-activation-environment"))
     ("lxqt-policykit-agent" . ,(bin "lxqt-policykit" "lxqt-policykit-agent"))
     ("swaync"               . ,(bin "swaynotificationcenter" "swaync"))
     ("kanshi"               . ,(bin "kanshi" "kanshi"))
     ("wl-paste"             . ,(bin "wl-clipboard" "wl-paste"))
     ("clipman"              . ,(bin "clipman" "clipman"))
     ("udiskie"              . ,(bin "udiskie" "udiskie"))
     ("eww"                  . ,(file-append %eww "/bin/eww"))
     ("swayidle"             . ,(bin "swayidle" "swayidle"))
     ("porter"               . ,(file-append porter "/bin/porter")))))

(define %niri-config
  ;; Validated at build time: a config niri rejects fails `guix home build`
  ;; instead of dropping the niri session to its built-in defaults.
  (let ((raw (substituted-file
              "niri-config-unvalidated.kdl"
              (local-file "dotfiles/niri/config.kdl.in")
              `(("dbus-update-activation-environment"
                 . ,(bin "dbus" "dbus-update-activation-environment"))
                ("noctalia"             . ,(bin "noctalia-shell" "noctalia"))
                ("lxqt-policykit-agent" . ,(bin "lxqt-policykit" "lxqt-policykit-agent"))
                ("udiskie"              . ,(bin "udiskie" "udiskie"))
                ("wl-paste"             . ,(bin "wl-clipboard" "wl-paste"))
                ("clipman"              . ,(bin "clipman" "clipman"))
                ("eww"                  . ,(file-append %eww "/bin/eww"))
                ("niri"                 . ,(bin "niri" "niri"))
                ("grep"                 . ,(bin "grep" "grep"))
                ("swayidle"             . ,(bin "swayidle" "swayidle"))
                ("porter"               . ,(file-append porter "/bin/porter"))
                ("xwayland-satellite"
                 . ,(bin "xwayland-satellite" "xwayland-satellite"))))))
    (computed-file
     "niri-config.kdl"
     #~(begin
         (setenv "HOME" "/tmp")
         (unless (zero? (system* #$(bin "niri" "niri") "validate" "-c" #$raw))
           (error "niri validate rejected the generated config"))
         (copy-file #$raw #$output)))))

(define %eww-yuck
  (substituted-file
   "eww-yuck"
   (local-file "dotfiles/eww/eww.yuck.in")
   `(("fastfetch" . ,(bin "fastfetch" "fastfetch"))
     ("python3"   . ,(bin "python" "python3"))
     ("ansi2pango" . ,(local-file "dotfiles/eww/ansi2pango.py")))))

;;; nonguix's anki is an FHS-container wrapper whose output has no share/, so
;;; no launcher sees it.  The real entry lives in the (unexported) anki-client
;;; inside the container; reuse its icon, but Exec must be the host wrapper.
(define %anki-desktop
  (mixed-text-file
   "anki.desktop"
   "[Desktop Entry]\n"
   "Type=Application\n"
   "Name=Anki\n"
   "GenericName=Flashcards\n"
   "Comment=An intelligent spaced-repetition memory training program\n"
   "Exec=" (bin "anki" "anki") " %f\n"
   "Icon=" (file-append (@@ (nongnu packages productivity) anki-client)
                        "/share/pixmaps/anki.png") "\n"
   "Categories=Education;Languages;Qt;\n"
   "MimeType=application/x-apkg;application/x-anki;application/x-ankiaddon;\n"
   "Terminal=false\n"
   "SingleMainWindow=true\n"
   "StartupWMClass=anki\n"))

(home-environment
  (packages %home-packages)

  (services
    (append
      (list
        (service home-dbus-service-type)
        (service home-pipewire-service-type)
        (service
          home-zsh-service-type
          (home-zsh-configuration
            (zprofile (list (local-file "dotfiles/zsh/zprofile")))
            (zshrc
              (list
                (local-file "dotfiles/zsh/zshrc")
                (local-file "dotfiles/zsh/aliases.zsh")))))
        (service
          home-files-service-type
          `((".guile" ,%default-dotguile)
             (".Xdefaults" ,%default-xdefaults)
             (".local/bin/powermenu"
               ,(local-file "dotfiles/powermenu.sh" #:recursive? #t))
             (".local/bin/gsfmt"
               ,(local-file "dotfiles/gsfmt" #:recursive? #t))
             (".local/bin/channel-updates"
               ,(local-file "dotfiles/channel-updates.scm" #:recursive? #t))
             (".local/bin/package-updates"
               ,(local-file "dotfiles/package-updates.scm" #:recursive? #t))
             (".local/bin/gnote2md"
               ,(local-file "dotfiles/gnote2md.scm" #:recursive? #t))
             (".cups/lpoptions" ,(local-file "dotfiles/cups/lpoptions"))
             (".local/bin/steam-flatpak"
               ,(program-file "steam-flatpak"
                 #~(execl "/bin/sh" "sh" "-c"
                          "exec flatpak run com.valvesoftware.Steam \"$@\"")))))
        (service
          home-xdg-configuration-files-service-type
          `(("gdb/gdbinit" ,%default-gdbinit)
             ("nano/nanorc" ,%default-nanorc)
             ("guix/channels.scm" ,(local-file "channels.scm"))
             ("sway/config" ,(local-file "dotfiles/sway/config"))
             ("sway/guix-autostart" ,%sway-autostart)
             ("niri/config.kdl" ,%niri-config)
             ("noctalia/config.toml" ,(local-file "dotfiles/noctalia/config.toml"))
             ("eww/eww.yuck" ,%eww-yuck)
             ("eww/eww.scss" ,(local-file "dotfiles/eww/eww.scss"))
             ("porter/porter.ini" ,%porter-config)
             ("fresh/config.json" ,(local-file "dotfiles/fresh/config.json"))
             ("git/config" ,(local-file "dotfiles/git/config"))
             ("mimeapps.list" ,(local-file "dotfiles/mimeapps.list"))
             ("kanshi/config" ,(local-file "dotfiles/kanshi/config"))
             ("i3status-rust/config.toml"
               ,(local-file "dotfiles/i3status-rust/config.toml"))
             ("xdg-desktop-portal/sway-portals.conf"
               ,(local-file "dotfiles/xdg-desktop-portal/sway-portals.conf"))
             ("xdg-desktop-portal/niri-portals.conf"
               ,(local-file "dotfiles/xdg-desktop-portal/niri-portals.conf"))
             ("xdg-desktop-portal-wlr/config"
               ,(local-file "dotfiles/xdg-desktop-portal/wlr-config"))
             ("gtk-3.0/settings.ini"
               ,(local-file "dotfiles/gtk/3.0-settings.ini"))
             ("gtk-4.0/settings.ini"
               ,(local-file "dotfiles/gtk/4.0-settings.ini"))))
        (service
          home-xdg-data-files-service-type
          `(("applications/anki.desktop" ,%anki-desktop)
             ;; Noctalia's built-in "local" plugin source.
             ("noctalia/plugins/t3-server"
               ,(local-file "dotfiles/noctalia/plugins/t3-server"
                            #:recursive? #t))))
        (simple-service
          'my-env
          home-environment-variables-service-type
          `(("EDITOR" . "fresh")
             ("BROWSER" . "brave-origin")
             ("NB_BROWSER" . "w3m")
             ("PATH" . "$PATH:$HOME/.local/bin:$HOME/.cargo/bin")
             ("XDG_SESSION_TYPE" . "wayland")
             ("TMPDIR" . "/tmp")
             ("JAVA_HOME" . ,#~(ungexp %jdk "jdk"))
             ("SSH_AUTH_SOCK" . "$XDG_RUNTIME_DIR/ssh-agent.sock")
             ("QT_QPA_PLATFORM" . "wayland;xcb")
             ("QT_WAYLAND_DISABLE_WINDOWDECORATION" . "1")
             ("MOZ_ENABLE_WAYLAND" . "1")
             ("SDL_VIDEODRIVER" . "wayland")
             ("_JAVA_AWT_WM_NONREPARENTING" . "1")
             ("GTK_THEME" . "Adwaita:dark")
             ("XCURSOR_THEME" . "Adwaita")
             ("XCURSOR_SIZE" . "24")
             ("XDG_DATA_DIRS" . "$HOME/.local/share/flatpak/exports/share:/var/lib/flatpak/exports/share:$XDG_DATA_DIRS")
             ;; flatpak writes its own binary path into exported .desktop
             ;; Exec= lines at deploy time; the default is a /gnu/store path
             ;; that gets GC'd.  Point it at the stable profile symlink.
             ("FLATPAK_BINARY" . "$HOME/.guix-home/profile/bin/flatpak")))
        (service
          home-openssh-service-type
          (home-openssh-configuration
            (hosts
              (list
                (openssh-host
                  (name "asahihome")
                  (user "eric")
                  (identity-file "~/.ssh/id_ed25519")
                  (control-master 'auto)
                  (control-file-name "~/.ssh/cm-%C")
                  (control-persist "10m"))
                ;;; Forgejo's built-in SSH server.  It is published straight
                ;;; on the tailnet address, not through Caddy -- Caddy only
                ;;; fronts HTTPS (git.ericbits.win -> forgejo:3000).  Port
                ;;; 2222 matches SSH_PORT in Forgejo's app.ini, so the name
                ;;; here lets the short git@host:owner/repo form work.
                (openssh-host
                  (name "git.ericbits.win")
                  (user "git")
                  (port 2222)
                  (identity-file "~/.ssh/id_ed25519"))))))
        (simple-service
          'ssh-agent
          home-shepherd-service-type
          (list
            (shepherd-service
              (provision '(ssh-agent))
              (documentation "Run ssh-agent on a fixed socket path.")
              (modules '((shepherd support)))   ;for '%user-runtime-dir'
              (start
                #~(lambda args
                    (let ((socket (string-append %user-runtime-dir
                                                 "/ssh-agent.sock")))
                      ;;; ssh-agent refuses to bind over an existing file, so
                      ;;; clear the socket a previous generation left behind.
                      (false-if-exception (delete-file socket))
                      (apply (make-forkexec-constructor
                               (list #$(bin "openssh" "ssh-agent")
                                     "-D" "-a" socket))
                             args))))
              (stop #~(make-kill-destructor))
              (respawn? #t))))
        ;;; T3 Code web server, toggled from noctalia's bar (the t3-server
        ;;; plugin).  The port is pinned because `tailscale serve' proxies to
        ;;; it.  Agents run as children and find their CLIs on Shepherd's PATH.
        (simple-service
          't3
          home-shepherd-service-type
          (list
            (shepherd-service
              (provision '(t3))
              (documentation "Run the T3 Code server on 127.0.0.1:3773.")
              (modules '((shepherd support)))   ;for '%user-log-dir'
              (auto-start? #f)
              (respawn? #f)
              (start
                #~(make-forkexec-constructor
                    (list #$(bin "t3code" "t3") "serve"
                          "--host" "127.0.0.1" "--port" "3773")
                    #:directory (getenv "HOME")
                    #:log-file (string-append %user-log-dir "/t3.log")))
              (stop #~(make-kill-destructor)))))
        ;;; Fontconfig invalidates its cache by directory mtime, which is
        ;;; constant for store-backed profile dirs.  Guix Home reruns fc-cache
        ;;; on font changes, but only for its own fontconfig's cache format;
        ;;; caches written by a bundled fontconfig (Brave/Chromium, flatpaks)
        ;;; keep naming fonts that are gone.  Brave then can't load its UI font
        ;;; and draws menu/bookmark/tab text too high.  Drop every version's
        ;;; cache; each fontconfig rebuilds its own on demand.
        (simple-service
          'purge-fontconfig-caches
          home-activation-service-type
          #~(let ((dir (string-append
                         (or (getenv "XDG_CACHE_HOME")
                             (string-append (getenv "HOME") "/.cache"))
                         "/fontconfig")))
              (for-each
                (lambda (file)
                  (false-if-exception
                    (delete-file (string-append dir "/" file))))
                (or ((@ (ice-9 ftw) scandir) dir
                     (lambda (file) (string-contains file ".cache-")))
                    '()))))
        ;;; ssh-support? must stay #f.
        (service
          home-gpg-agent-service-type
          (home-gpg-agent-configuration
            (pinentry-program (file-append pinentry-qt "/bin/pinentry-qt"))
            (ssh-support? #f)
            (default-cache-ttl 28800)
            (max-cache-ttl 86400))))
      %base-home-services)))