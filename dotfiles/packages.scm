;; ~/.dots/dotfiles/packages.scm
(define-module (dotfiles packages)
  #:use-module (gnu packages)
  #:use-module (guix gexp)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:export (%home-packages %jdk %eww))

(define %jdk (specification->package "openjdk@21"))

;; saayix's prismlauncher pulls in its own gamemode, which builds against
;; systemd (forcing a local systemd build). Swap in Guix's elogind-based
;; gamemode, which has substitutes; Prism only needs its client header.
;; Its wrapper also points QT_PLUGIN_PATH at qtwayland's lib/qt5/plugins,
;; but qtwayland is Qt6, so the Wayland platform plugin is never found and
;; Qt falls back to xcb. Retarget it to lib/qt6/plugins, and add qtsvg's
;; plugins: Prism's icon themes are SVG and render blank without them.
;; Finally, default "Use system GLFW" on, pointed at saayix's Wayland-only
;; GLFW build, so the game window is native Wayland too. These are only
;; defaults: prismlauncher.cfg / per-instance overrides still win.
(define %prismlauncher
  (let ((base ((package-input-rewriting
                `((,(@ (saayix packages games) gamemode)
                   . ,(@ (gnu packages linux) gamemode))))
               (specification->package "prismlauncher")))
        (qtsvg (@ (gnu packages qt) qtsvg))
        (glfw (@ (saayix packages minecraft) glfw-wayland-minecraft)))
    (package/inherit base
      (arguments
       (substitute-keyword-arguments (package-arguments base)
         ((#:phases phases)
          #~(modify-phases #$phases
              (add-after 'unpack 'default-wayland-glfw
                (lambda _
                  (substitute* "launcher/Application.cpp"
                    (("registerSetting\\(\"UseNativeGLFW\", false\\)")
                     "registerSetting(\"UseNativeGLFW\", true)")
                    (("registerSetting\\(\"CustomGLFWPath\", \"\"\\)")
                     (string-append "registerSetting(\"CustomGLFWPath\", \""
                                    #$glfw "/lib/libglfw.so\")")))))
              (add-after 'patch-paths 'fix-qt-plugin-path
                (lambda* (#:key outputs #:allow-other-keys)
                  (substitute* (string-append (assoc-ref outputs "out")
                                              "/bin/prismlauncher")
                    (("/lib/qt5/plugins")
                     (string-append "/lib/qt6/plugins:"
                                    #$qtsvg "/lib/qt6/plugins")))))))))
      (inputs (modify-inputs (package-inputs base)
                (append qtsvg glfw))))))

;; Chromium's VA-API video decode path corrupts YouTube playback on this
;; RX 6900 XT / Mesa 26.0.2: a vertical seam down the middle (tile-column
;; boundary), one half off in hue or showing stale blocks.  Mesa itself
;; decodes bit-exactly (ffmpeg -hwaccel vaapi framemd5 == software, VP9 and
;; 2-column AV1), and VPP colour conversion is clean, so the bug is in
;; Chromium's own decoder delegate.  AMD_DEBUG=nodcc and disabling only
;; AcceleratedVideoDecodeLinuxZeroCopyGL don't help; only turning off hardware
;; decode does.  This build has no per-codec VA-API toggle, so fall back to
;; software (dav1d/libvpx) for everything.  Baked into the wrapper so the
;; .desktop entries, which exec bin/brave-origin, pick it up too.
(define %brave-origin
  (let ((base (specification->package "brave-origin-bin")))
    (package/inherit base
      (arguments
       (substitute-keyword-arguments (package-arguments base)
         ((#:phases phases)
          #~(modify-phases #$phases
              (add-after 'install-wrapper 'disable-video-decode-accel
                (lambda _
                  (substitute* (string-append #$output "/bin/brave-origin")
                    (("\"\\$@\"")
                     "--disable-accelerated-video-decode \"$@\"")))))))))))

;; niri keeps a layer surface in the overview backdrop (unscaled, behind the
;; workspaces, like the wallpaper) only if it sits on the background layer
;; *and* has exclusive zone -1.  eww can pick the layer but never sets -1:
;; ':exclusive false' leaves the default 0.  Make background-stacked windows
;; ignore exclusive zones, as a wallpaper would; bottom/top/overlay windows
;; (the sway session's overlay) are untouched.
(define %eww
  (let ((base (specification->package "eww")))
    (package/inherit base
      (arguments
       (substitute-keyword-arguments (package-arguments base)
         ((#:phases phases)
          #~(modify-phases #$phases
              (add-after 'unpack 'background-ignores-exclusive-zones
                (lambda _
                  (substitute* "crates/eww/src/display_backend.rs"
                    (("window\\.auto_exclusive_zone_enable\\(\\);" all)
                     (string-append
                      all "\n            } else if matches!(window_init.stacking, "
                      "WindowStacking::Background) {\n"
                      "                window.set_exclusive_zone(-1);"))))))))))))

(define %home-packages
  (append
    (list (list %jdk "jdk")
          %prismlauncher
          %brave-origin
          %eww
          (@ (ejyager00 packages agents) codex)
          ;; By variable: saayix has an older ghostty, and Guix the 2.9 shell
          ;; keychain; a spec would silently switch if either overtook ours.
          (@ (ejyager00 packages terminals) ghostty)
          (@ (ejyager00 packages security) keychain))
    (specifications->packages
      (list
        ;; Browsers (brave-origin-bin: see %brave-origin above)
        "epiphany"
        "icecat"

        ;; Editors & language tooling
        "fresh-editor"
        "micro"
        "guile-lsp-server"
        "claude-code"
        "ccburn"           ; usage-limit TUI (ejyager00 channel)

        ;; Coding agents (codex: see top of %home-packages)
        "antigravity-cli"  ; agy (ejyager00 channel)
        "muse-code"        ; ejyager00 channel
        "herdr"            ; agent multiplexer (ejyager00 channel)
        "t3code"           ; t3 web GUI server (ejyager00 channel)

        ;; Version control
        "git"
        "tig"
        "gh"
        "forgejo-cli"

        ;; Build & language toolchains
        "make"
        "node"
        ;; Apache's own distribution, from saayix.  Guix's `maven' (still as
        ;; of 3.9.16) dies on JDK 17+: its bundled cglib/guice trip module
        ;; encapsulation ("java.base does not opens java.lang").
        "maven-bin"
        "glibc"
        "python"
        "rust"
        "rust:cargo"
        "rust:tools"
        "rust:rust-src"
        ;; gcc-toolchain + pinned linux-libre-headers: needed as a `cc` for
        ;; building cargo-installed tools (e.g. zstd-sys wants linux/limits.h,
        ;; missing from glibc's own headers). Pin matches glibc's propagated
        ;; version to avoid a profile conflict.
        "gcc-toolchain"
        "linux-libre-headers@6.12.17"
        "zig"
        "just"
        "opentofu"         ; tofu (ejyager00 channel)
        "sqlite"

        ;; CLI utilities
        "bat"
        "ripgrep"
        "jq"
        "curl"
        "socat"
        "rsync"
        "ncurses"
        "btop"
        "radeontop"
        "tree"

        ;; Documents & notes
        "glow"
        "pandoc"
        "w3m"
        "nb"
        "gnote"            ; rich-text notes GUI
        "anki"
        "direnv"
        "zathura"
        "zathura-pdf-poppler"
        "pdfarranger"

        ;; Security & secrets
        "gnupg"
        "pinentry-qt"
        "password-store"
        "openssl"

        ;; Wayland desktop (sway + niri)
        "porter"           ; greeter + locker (ejyager00 channel)
        "wmenu"
        "kanshi"
        "swaynotificationcenter"
        "lxqt-policykit"
        "libnotify"        ; notify-send, for scripts outside sway (powermenu)
        "udiskie"
        "i3status-rust"

        ;; niri session (niri itself is in sys-config.scm so its .desktop
        ;; lands in the system profile, where porter looks for sessions)
        "noctalia-shell"
        "xwayland-satellite"   ; X11 clients; niri spawns it on demand

        ;; XDG desktop portals
        "xdg-desktop-portal"
        "xdg-desktop-portal-wlr"
        "xdg-desktop-portal-gtk"
        "xdg-desktop-portal-gnome"   ; niri: ScreenCast/Screenshot

        ;; Screenshots & clipboard
        "grim"
        "slurp"
        "wl-clipboard"
        "clipman"

        ;; Media & system services
        "ffmpeg"
        "playerctl"
        "wireplumber"
        "dbus"

        ;; Images
        "imagemagick"

        ;; Icon themes
        "hicolor-icon-theme"
        "adwaita-icon-theme"
        "breeze-icons"

        ;; Fonts
        "font-dejavu"
        "font-google-noto"
        "font-google-noto-emoji"
        "font-google-noto-sans-cjk"
        "font-liberation"
        "font-fira-code"
      
        ;; Messaging
        "telegram-desktop"

        ;; Flatpak
        "flatpak"

        ;; Games (prismlauncher: see %prismlauncher above)
        "hoi4-game-tracker" ; HOI4 run tracker (ejyager00 channel)

        ;; Desktop widgets (eww: see %eww above)
        "fastfetch"))))
