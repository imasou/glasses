;;; Guix package for glasses.
;;;
;;; This directory is also a Guix channel (see .guix-channel), so the package
;;; is built from the same commit as the channel.  From a checkout:
;;;   guix build -f guix.scm
;;;
;;; SPDX-License-Identifier: GPL-3.0-or-later

(define-module (glasses-package)
  #:use-module (gnu packages gtk)
  #:use-module (gnu packages guile)
  #:use-module (gnu packages nim)
  #:use-module (gnu packages pkg-config)
  #:use-module (gnu packages xdisorg)
  #:use-module (gnu packages xorg)
  #:use-module (guix build-system gnu)
  #:use-module (guix gexp)
  #:use-module (guix git-download)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (guix packages)
  #:use-module (guix utils))

(define vcs-file?
  ;; Only files tracked by git; everything when this is not a git checkout.
  (or (git-predicate (string-append (current-source-directory) "/../.."))
      (const #t)))

(define-public glasses
  (package
    (name "glasses")
    (version "0.2.0")
    (source (local-file "../.." "glasses-checkout"
                        #:recursive? #t
                        #:select? vcs-file?))
    (build-system gnu-build-system)
    (arguments
     (list
      #:tests? #f                       ;'make check' needs the stream sources
      #:make-flags #~(list (string-append "PREFIX=" #$output))
      #:phases #~(modify-phases %standard-phases
                   (delete 'configure))))
    (native-inputs (list nim pkg-config))
    (inputs (list cairo
                  guile-3.0
                  libxcb
                  libxkbcommon
                  pango
                  xcb-util
                  xcb-util-cursor
                  xcb-util-keysyms))
    (home-page "https://github.com/imasou/glasses")
    (synopsis "Tiling window manager for X11 configured in Guile Scheme")
    (description
     "glasses is a dwm-like tiling window manager for X11.  Key bindings,
layouts, window rules and hooks are written in Guile Scheme, and the
configuration can be reloaded while it runs.  It has a built-in bar, supports
several monitors, and works together with the stream compositor to show each
layout change as a single frame.")
    (license license:gpl3+)))

glasses
