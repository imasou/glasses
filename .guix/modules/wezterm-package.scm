;;; Guix package for WezTerm, the default terminal of glasses.
;;;
;;; Guix has no package for WezTerm.  This one installs the official release
;;; binaries for x86_64 instead of building from source.
;;;
;;; SPDX-License-Identifier: GPL-3.0-or-later

(define-module (wezterm-package)
  #:use-module (gnu packages base)
  #:use-module (gnu packages bootstrap)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages elf)
  #:use-module (gnu packages fontutils)
  #:use-module (gnu packages freedesktop)
  #:use-module (gnu packages gcc)
  #:use-module (gnu packages gl)
  #:use-module (gnu packages tls)
  #:use-module (gnu packages xdisorg)
  #:use-module (gnu packages xorg)
  #:use-module (guix build-system copy)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (guix packages))

(define-public wezterm
  (package
    (name "wezterm")
    (version "20240203-110809-5046fc22")
    (source (origin
              (method url-fetch)
              (uri (string-append
                    "https://github.com/wezterm/wezterm/releases/download/"
                    version "/wezterm-" version ".Ubuntu22.04.tar.xz"))
              (sha256
               (base32
                "0p2z72wyxm5n8jpwavazqp9skwmqwqrdkcf45j2hn828wrnv8b0l"))))
    (build-system copy-build-system)
    (arguments
     (list
      #:install-plan #~'(("usr/" "./"))
      #:phases
      #~(modify-phases %standard-phases
          (add-after 'install 'patch-binaries
            (lambda* (#:key inputs #:allow-other-keys)
              (let ((interpreter
                     (search-input-file inputs #$(glibc-dynamic-linker)))
                    ;; libEGL is loaded at run time, so it is not listed in
                    ;; the binaries.
                    (rpath
                     (string-join
                      (map (lambda (lib)
                             (dirname (search-input-file
                                       inputs (string-append "lib/" lib))))
                           '("libc.so.6" "libgcc_s.so.1" "libEGL.so.1"
                             "libX11.so.6" "libX11-xcb.so.1" "libxcb.so.1"
                             "libxcb-image.so.0" "libxcb-util.so.1"
                             "libxkbcommon.so.0" "libxkbcommon-x11.so.0"
                             "libfontconfig.so.1" "libwayland-client.so.0"
                             "libssl.so.3" "libz.so.1"))
                      ":")))
                (for-each
                 (lambda (program)
                   (invoke "patchelf" "--set-interpreter" interpreter
                           "--set-rpath" rpath
                           (string-append #$output "/bin/" program)))
                 '("strip-ansi-escapes" "wezterm" "wezterm-gui"
                   "wezterm-mux-server"))))))))
    (native-inputs (list patchelf))
    (inputs (list fontconfig
                  `(,gcc "lib")
                  glibc
                  libx11
                  libxcb
                  libxkbcommon
                  mesa
                  openssl
                  wayland
                  xcb-util
                  xcb-util-image
                  zlib))
    (supported-systems '("x86_64-linux"))
    (home-page "https://wezterm.org/")
    (synopsis "GPU-accelerated terminal emulator and multiplexer")
    (description
     "WezTerm is a terminal emulator with tabs, panes, ligatures, colour emoji
and inline images.  It draws with the GPU and is configured in Lua.")
    (license license:expat)))

wezterm
