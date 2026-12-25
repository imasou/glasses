;;; glasses default configuration.
;;;
;;; glasses copies this file to ~/.config/glasses/config.scm on first start.
;;; Edit that copy and apply it with Super+Shift+r.
;;; This is plain Guile Scheme: any procedure can be bound to a key.

(define terminal "wezterm")
(define launcher "dmenu_run")

(set-appearance! #:border 2 #:focused "#ffffff" #:normal "#444444" #:urgent "#ff5555")
(set-bar! #:enabled #t #:position 'top #:font "monospace 10"
          #:background "#222222" #:foreground "#bbbbbb"
          #:selected-background "#005577" #:selected-foreground "#eeeeee")
(set-tag-names! '("1" "2" "3" "4" "5" "6" "7" "8" "9" "0"))
(set-gaps! 8 8)              ; inner, outer (pixels)
(set-mfact! 0.55)            ; master area share (each tag remembers its own)
(set-layout! 'tile)          ; default layout for every tag
(set-tag-count! 10)          ; tags 1-9 and 0
(set-focus-follows-mouse! #t)
(set-attach-as-master! #t)   ; dwm: new windows become master
(set-mouse-modifier! "Super") ; Super+drag: button 1 moves, button 3 resizes

(define-keys
  ("Super+Return"        (spawn terminal))
  ("Super+p"             (spawn launcher))
  ("Super+j"             (focus-stack 1))
  ("Super+k"             (focus-stack -1))
  ("Super+h"             (adjust-mfact! -0.05))
  ("Super+l"             (adjust-mfact! 0.05))
  ("Super+i"             (adjust-nmaster! 1))
  ("Super+d"             (adjust-nmaster! -1))
  ("Super+Shift+Return"  (zoom))
  ("Super+q"             (kill-client))
  ("Super+s"             (toggle-floating))
  ("Super+f"             (toggle-fullscreen))
  ("Super+t"             (set-layout! 'tile))
  ("Super+m"             (set-layout! 'monocle))
  ("Super+u"             (set-layout! 'bstack))
  ("Super+b"             (toggle-bar))
  ("Super+Shift+u"       (focus-urgent))
  ("Super+space"         (cycle-layout!))
  ("Super+comma"         (focus-monitor -1))
  ("Super+period"        (focus-monitor 1))
  ("Super+Shift+comma"   (tag-monitor -1))
  ("Super+Shift+period"  (tag-monitor 1))
  ("Super+Tab"           (view-next))
  ("Super+Shift+Tab"     (view-prev))
  ("Super+grave"         (view-previous))
  ("Super+a"             (view-all))
  ("Alt+s"               (scratchpad-toggle))
  ("Super+Shift+r"       (reload-config))
  ("Super+Control+r"     (restart))
  ("Super+Escape"        (quit)))

;; Super+N view tag N, Super+Shift+N move window to tag N,
;; Super+Control+N add tag N to the view, Super+Control+Shift+N toggle tag on window.
(for-each
 (lambda (n)
   (let ((key (number->string (modulo n 10)))
         (mask (tag-mask n)))
     (bind-key (string-append "Super+" key) (lambda () (view mask)))
     (bind-key (string-append "Super+Shift+" key) (lambda () (tag mask)))
     (bind-key (string-append "Super+Control+" key) (lambda () (toggle-view mask)))
     (bind-key (string-append "Super+Control+Shift+" key) (lambda () (toggle-tag mask)))))
 (iota 10 1))

(define-scratchpad! #:instance "scratchpad"
                    #:command (string-append terminal " start --class scratchpad"))

(add-rule! #:class "mpv" #:floating #t #:center #t)
(add-rule! #:class "Pavucontrol" #:floating #t)

;; Hooks, e.g. log every focus change:
;; (on 'focus (lambda (win) (when win (glasses-log (format #f "focus ~a" (window-info win))))))

;; Programs to start with glasses (not on reload/restart):
;; (autostart "dunst")
