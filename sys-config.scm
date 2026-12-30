;; ~/.dots/sys-config.scm

;; Put this file's own directory on the load path so the (roundabits ...)
;; modules alongside it are importable without passing -L to every guix
;; command.
(add-to-load-path (dirname (current-filename)))

(use-modules
  (gnu)
  (nongnu packages linux)
  (nongnu system linux-initrd)
  (guix packages)
  (guix download)
  (guix gexp)
  (gnu packages networking)
  (gnu packages shells)
  (dotfiles porter)
  (roundabits services cups-queue)
  (roundabits services ipp-usb)
  (roundabits services porter)
  (roundabits services tailscale))

(use-service-modules cups desktop networking sound ssh xorg)

(define %greeter-outputs
  ;; Same layout as dotfiles/kanshi/config (Dell left, Acer right); the
  ;; greeter's sway runs no kanshi.  Identified by EDID, like kanshi.
  (string-append
    "output \"Dell Inc. DELL SE2219H 650T043\" mode 1920x1080@60Hz position 0,0\n"
    "output \"Acer Technologies KB272 E 34030B5623W01\" mode 1920x1080@60Hz position 1920,0\n"))

(operating-system
  (locale "en_US.utf8")
  (timezone "America/Indiana/Indianapolis")
  (keyboard-layout (keyboard-layout "us"))
  (host-name "roundabits")

  (kernel linux)
  (kernel-arguments
    (append
      ;; Disable GFXOFF (clear bit 0x8000 from default 0xfff7bfff) to work
      ;; around recurring Navi 21 SDMA 5.2 / GFX ring timeouts.
      '("sysrq_always_enabled=1" "loglevel=8" "ignore_loglevel"
        "amdgpu.ppfeaturemask=0xfff73fff")
      %default-kernel-arguments))
  (initrd microcode-initrd)
  (firmware (list linux-firmware))

  ;; The list of user accounts ('root' is implicit).
  (users
    (cons*
      (user-account
        (name "eric")
        (comment "Eric Yager")
        (group "users")
        (home-directory "/home/eric")
        (supplementary-groups '("wheel" "netdev" "audio" "video" "lp" "lpadmin"))
        (shell (file-append zsh "/bin/zsh")))
      %base-user-accounts))

  ;; Packages installed system-wide.  Users can also install packages
  ;; under their own account: use 'guix search KEYWORD' to search
  ;; for packages and 'guix install PACKAGE' to install a package.
  (packages
    (append
      (list (specification->package "sway")
            ;; Second session in porter (niri.desktop -> wayland-sessions).
            (specification->package "niri")
            ;; cups-service-type runs cupsd but extends no profile, so the
            ;; client tools (lpstat, lpadmin, lpinfo, lp) come from here.
            (specification->package "cups"))
      %base-packages))

  ;; Below is the list of system services.  To search for available
  ;; services, run 'guix system search KEYWORD' in a terminal.
  (services
    (append
      (list
        (service openssh-service-type)
        (service cups-service-type
                 (cups-configuration
                   (web-interface? #t)))
        (service ipp-usb-service-type)
        ;; Chromium/Brave lists only permanent CUPS destinations, not the
        ;; temporary queues CUPS auto-creates for discovered DNS-SD printers,
        ;; so the Brother needs a real queue to show up in its print dialog.
        ;; The loopback URI is ipp-usb's; port 60000 is persisted per device
        ;; serial under /var/ipp-usb/dev, so it is stable across replugs.
        (service cups-queues-service-type
                 (cups-queues-configuration
                   (queues
                     (list
                       (cups-queue
                         (name "Brother-MFC-J1010DW")
                         (device-uri "ipp://localhost:60000/ipp/print")
                         (description "Brother MFC-J1010DW (USB, driverless)")
                         (location "roundabits")
                         (default? #t))))))
        (service
          greetd-service-type
          (greetd-configuration
            (terminals
              (list
                (greetd-terminal-configuration
                  (terminal-vt "7")
                  (terminal-switch #t)
                  (default-session-command
                    (porter-greetd-session
                      %porter-config
                      #:sway-configuration %greeter-outputs)))))))
        ;; PAM service for porter lock, and the greeter's directories.
        (service porter-service-type)
            (udev-rules-service
              'steam-devices
              (specification->package "steam-devices-udev-rules"))
        (service tailscale-service-type)
        ;; bluetoothd; provides org.bluez for noctalia's bluetooth toggle.
        (service bluetooth-service-type)
        ;; Arm Wake-on-LAN (magic packet) on the onboard RTL8125 each boot;
        ;; r8169 keeps it across a clean shutdown but not across boots.
        ;; Also needs ErP disabled + Wake on LAN enabled in the BIOS.
        (udev-rules-service
          'wake-on-lan
          (file->udev-rule
            "90-wake-on-lan.rules"
            (mixed-text-file
              "90-wake-on-lan.rules"
              "ACTION==\"add\", SUBSYSTEM==\"net\", NAME==\"enp5s0\", "
              "RUN+=\"" ethtool "/sbin/ethtool -s %k wol g\"\n"))))
      (modify-services
        %desktop-services
        (delete gdm-service-type)
        (delete pulseaudio-service-type)
        (guix-service-type
          config
          =>
          (guix-configuration
            (inherit config)
            (substitute-urls
              (cons*
                "https://substitutes.nonguix.org"
                %default-substitute-urls))
            (authorized-keys
              (cons*
                (origin
                  (method url-fetch)
                  (uri "https://substitutes.nonguix.org/signing-key.pub")
                  (file-name "nonguix.pub")
                  (sha256
                    (base32
                      "0j66nq1bxvbxf5n8q2py14sjbkn57my0mjwq7k1qm9ddghca7177")))
                %default-authorized-guix-keys)))))))
                
  (bootloader
    (bootloader-configuration
      (bootloader grub-efi-bootloader)
      (targets (list "/boot/efi"))
      (keyboard-layout keyboard-layout)))

  ;; The list of file systems that get "mounted".  The unique
  ;; file system identifiers there ("UUIDs") can be obtained
  ;; by running 'blkid' in a terminal.
  (file-systems
    (cons*
      (file-system
        (mount-point "/home")
        (device (uuid "7ba1bacc-8ea6-4822-ad1d-1d4a5166b096" 'ext4))
        (type "ext4"))
      (file-system
        (mount-point "/")
        (device (uuid "fc9b45b7-b004-46af-a062-3eae624c3e1b" 'ext4))
        (type "ext4"))
      (file-system
        (mount-point "/boot/efi")
        (device (uuid "1155-7188" 'fat32))
        (type "vfat"))
      (file-system
        (device (uuid "b76942b3-7e55-4750-b153-e2c203104b62" 'ext4))
        (mount-point "/mnt/ssd1")
        (type "ext4"))
      %base-file-systems)))
