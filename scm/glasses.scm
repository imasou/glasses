;;; glasses.scm — runtime library, loaded once before the user's config.
;;;
;;; The Nim core provides X11 mechanism as primitives (spawn, view, tag,
;;; focus-stack, …). This file builds the policy vocabulary on top: key
;;; bindings, layouts, rules, scratchpad, appearance, autostart, reload.
;;;
;;; SPDX-License-Identifier: GPL-3.0-or-later

(use-modules (srfi srfi-1) (ice-9 match) (ice-9 eval-string)
             (ice-9 binary-ports))

;;; ------------------------------------------------------------------
;;; Keys
;;; ------------------------------------------------------------------

(define modifier-masks
  '(("Shift" . 1) ("Lock" . 2) ("Control" . 4) ("Ctrl" . 4)
    ("Mod1" . 8) ("Alt" . 8) ("Mod2" . 16) ("Mod3" . 32)
    ("Mod4" . 64) ("Super" . 64) ("Mod5" . 128)))

(define (modifier-mask names)
  (fold (lambda (name acc)
          (let ((m (assoc name modifier-masks)))
            (unless m (error "unknown modifier:" name))
            (logior acc (cdr m))))
        0 names))

;; "Super+Shift+Return" -> (65 . "Return")
(define (parse-key-spec spec)
  (let ((parts (string-split spec #\+)))
    (cons (modifier-mask (drop-right parts 1)) (last parts))))

(define %bindings (make-hash-table))
(define %next-binding 0)

(define (bind-key spec thunk)
  "Run THUNK when the key combination SPEC (e.g. \"Super+Return\") is pressed."
  (let ((key (parse-key-spec spec))
        (id %next-binding))
    (set! %next-binding (+ id 1))
    (if (%grab-key (car key) (cdr key) id)
        (hashv-set! %bindings id thunk)
        (glasses-log (string-append "ignoring binding with unknown key: " spec)))))

;; (define-keys ("Super+Return" (spawn "wezterm")) ...)
(define-syntax define-keys
  (syntax-rules ()
    ((_ (spec body ...) ...)
     (begin (bind-key spec (lambda () body ...)) ...))))

(define (%glasses-run-binding id)
  (let ((thunk (hashv-ref %bindings id)))
    (when thunk (thunk))))

;;; ------------------------------------------------------------------
;;; Tags (dwm-style bitmasks; tag 1 is bit 0)
;;; ------------------------------------------------------------------

(define (tag-mask n) (ash 1 (- n 1)))
(define (all-tags) (- (ash 1 (tag-count)) 1))
(define (view-all) (view (all-tags)))
(define (tag-visible? mask) (not (zero? (logand (current-tags) mask))))

(define (current-tag-index)
  (let loop ((i 0))
    (cond ((>= i (tag-count)) 0)
          ((tag-visible? (ash 1 i)) i)
          (else (loop (+ i 1))))))

(define (view-relative delta)
  (let ((n (tag-count)))
    (view (ash 1 (modulo (+ (current-tag-index) delta) n)))))
(define (view-next) (view-relative 1))
(define (view-prev) (view-relative -1))

;;; ------------------------------------------------------------------
;;; Layouts: (proc n x y w h) -> list of (x y w h), one per tiled client,
;;; outer geometry (borders included). Area already excludes outer gaps.
;;; ------------------------------------------------------------------

(define mfact #f)                 ; set for each monitor+tag before a layout runs
(define nmaster #f)
(define gap-inner #f)
(define gap-outer #f)

(define (split-column count x y w h gap)
  "COUNT rectangles stacked vertically in X Y W H, GAP pixels apart."
  (let ((each (quotient (- h (* gap (- count 1))) count)))
    (map (lambda (i)
           (let ((top (+ y (* i (+ each gap)))))
             (list x top w (if (= i (- count 1)) (- (+ y h) top) each))))
         (iota count))))

(define (split-row count x y w h gap)
  (map (match-lambda ((y* x* h* w*) (list x* y* w* h*)))
       (split-column count y x h w gap)))

(define (tile n x y w h)
  "dwm's tile: masters on the left, the rest stacked on the right."
  (let* ((m (min n nmaster)) (s (- n m)))
    (if (or (zero? m) (zero? s))
        (split-column n x y w h gap-inner)
        (let ((mw (inexact->exact (round (* (- w gap-inner) mfact)))))
          (append (split-column m x y mw h gap-inner)
                  (split-column s (+ x mw gap-inner) y (- w mw gap-inner) h gap-inner))))))

(define (bstack n x y w h)
  "Masters on top, the rest side by side below."
  (let* ((m (min n nmaster)) (s (- n m)))
    (if (or (zero? m) (zero? s))
        (split-row n x y w h gap-inner)
        (let ((mh (inexact->exact (round (* (- h gap-inner) mfact)))))
          (append (split-row m x y w mh gap-inner)
                  (split-row s x (+ y mh gap-inner) w (- h mh gap-inner) gap-inner))))))

(define (monocle n x y w h)
  "Every client fills the area; the focused one is on top."
  (map (lambda (_) (list x y w h)) (iota n)))

(define %layouts '())             ; filled by %glasses-reset!
(define %layout-symbols '())
(define current-layout #f)

(define* (define-layout! name proc #:optional (symbol #f))
  "Add layout NAME; SYMBOL is shown in the bar (default: the name)."
  (set! %layouts (assq-set! %layouts name proc))
  (when symbol (set! %layout-symbols (assq-set! %layout-symbols name symbol))))

(define (%glasses-layout-symbol mon tags)
  (let ((name (vector-ref (%state mon tags) 0)))
    (or (assq-ref %layout-symbols name) (symbol->string name))))

;; Layout, mfact and nmaster are remembered per monitor and tag (dwm's
;; "pertag"). While the config loads they set the defaults instead.
(define per-tag-layouts #f)
(define (set-per-tag-layouts! on) (set! per-tag-layouts on) (arrange!))

(define %defaults #f)                            ; #(layout mfact nmaster)
(define %tag-state (make-hash-table))
(define %loading-config #f)

(define (lowest-tag tags)
  (let loop ((i 0))
    (if (or (> i 30) (logbit? i tags)) i (loop (+ i 1)))))

(define (%state mon tags)
  (let ((key (if per-tag-layouts (cons mon (lowest-tag tags)) 'global)))
    (or (hash-ref %tag-state key)
        (let ((v (vector-copy %defaults)))
          (hash-set! %tag-state key v)
          v))))

(define (%current-state)
  (if %loading-config %defaults (%state (current-monitor) (current-tags))))

(define (%update! index value)
  (vector-set! (%current-state) index value)
  (unless %loading-config (arrange!)))

(define (set-layout! name)
  (if (assq name %layouts)
      (%update! 0 name)
      (glasses-log (string-append "unknown layout: " (symbol->string name)))))

(define (cycle-layout!)
  (let* ((names (map car %layouts))
         (now (vector-ref (%current-state) 0))
         (rest (cdr (or (memq now names) names))))
    (set-layout! (if (null? rest) (car names) (car rest)))))

(define (set-mfact! v) (%update! 1 (max 0.05 (min 0.95 v))))
(define (adjust-mfact! d) (set-mfact! (+ (vector-ref (%current-state) 1) d)))
(define (adjust-nmaster! d) (%update! 2 (max 0 (+ (vector-ref (%current-state) 2) d))))
(define (set-gaps! inner outer) (set! gap-inner inner) (set! gap-outer outer) (arrange!))

;; Called by the core once per monitor. Layouts read the globals
;; `mfact', `nmaster' and `current-layout', set here for this monitor+tag.
(define* (%glasses-arrange n x y w h #:optional (mon 0) (tags 1))
  (let ((st (%state mon tags)))
    (set! current-layout (vector-ref st 0))
    (set! mfact (vector-ref st 1))
    (set! nmaster (vector-ref st 2)))
  (let ((layout (or (assq-ref %layouts current-layout) tile))
        (g gap-outer))
    (layout n (+ x g) (+ y g) (- w (* 2 g)) (- h (* 2 g)))))

;;; ------------------------------------------------------------------
;;; Rules: matched against new windows. A rule with no criteria matches
;;; nothing. Later rules override earlier ones.
;;; ------------------------------------------------------------------

(define %rules '())

(define* (add-rule! #:key class instance title floating (tags 0) center)
  (set! %rules (append %rules (list (list class instance title floating tags center)))))

(define (%glasses-match-rules class instance title)
  (let loop ((rules %rules) (floating #f) (tags 0) (center #f) (matched #f))
    (match rules
      (() (and matched (list floating tags center)))
      (((rc ri rt rf rtags rcenter) . rest)
       (if (and (or rc ri rt)
                (or (not rc) (string=? rc class))
                (or (not ri) (string=? ri instance))
                (or (not rt) (string-contains title rt)))
           (loop rest (or floating rf) (if (zero? rtags) tags rtags) (or center rcenter) #t)
           (loop rest floating tags center matched))))))

;;; ------------------------------------------------------------------
;;; Scratchpad: a floating terminal on a hidden tag, toggled into view.
;;; ------------------------------------------------------------------

(define scratchpad-tag (ash 1 30))
(define %default-scratch-command "wezterm start --class scratchpad")
(define %scratch-instance #f)
(define %scratch-command #f)

(define* (define-scratchpad! #:key (instance "scratchpad") (command %default-scratch-command))
  (set! %scratch-instance instance)
  (set! %scratch-command command)
  (add-rule! #:instance instance #:tags scratchpad-tag #:floating #t #:center #t))

(define (scratchpad-toggle)
  (let ((win (find-client "" %scratch-instance)))
    (when win (%client-to-current-monitor win))     ; follow the user
    (cond ((not win)
           (unless (tag-visible? scratchpad-tag) (toggle-view scratchpad-tag))
           (spawn %scratch-command))
          (else
           (toggle-view scratchpad-tag)
           (when (tag-visible? scratchpad-tag) (focus-window win))))))

;;; ------------------------------------------------------------------
;;; Appearance, mouse, autostart
;;; ------------------------------------------------------------------

(define (color->int c)
  (if (string? c) (string->number (string-trim c #\#) 16) c))

(define* (set-appearance! #:key (border 2) (focused "#ffffff") (normal "#444444") (urgent "#ff5555"))
  (%set-appearance! border (color->int focused) (color->int normal) (color->int urgent)))

;;; ------------------------------------------------------------------
;;; Bar (one per monitor): tags, layout, title, status. Status is the
;;; root window name (`xsetroot -name`, as in dwm) or (set-status! "...").
;;; ------------------------------------------------------------------

(define* (set-bar! #:key (enabled #t) (position 'top) (font "monospace 10")
                   (background "#222222") (foreground "#bbbbbb")
                   (selected-background "#005577") (selected-foreground "#eeeeee")
                   (urgent "#ff5555"))
  (%set-bar! enabled (eq? position 'top) font (color->int background) (color->int foreground)
             (color->int selected-background) (color->int selected-foreground) (color->int urgent)))

;;; ------------------------------------------------------------------
;;; Hooks: (on 'focus (lambda (win) ...)). Events and their arguments:
;;;   focus (win or #f), manage (win), unmanage (win), title (win),
;;;   urgent (win), tags (monitor tags)
;;; ------------------------------------------------------------------

(define %hooks (make-hash-table))

(define (on event proc)
  "Call PROC when EVENT happens (see the list above)."
  (hashq-set! %hooks event (append (hashq-ref %hooks event '()) (list proc))))

(define (%glasses-hook name . args)
  ;; One broken hook must not stop the others.
  (for-each (lambda (proc) (%glasses-apply proc args))
            (hashq-ref %hooks (string->symbol name) '())))

(define (set-mouse-modifier! name)
  (%set-mouse-modifier! (modifier-mask (string-split name #\+))))

(define %autostart '())
(define (autostart cmd)
  "Spawn CMD once when glasses starts (not on reload or restart)."
  (set! %autostart (append %autostart (list cmd))))
(define (%glasses-run-autostart) (for-each spawn %autostart))

(define (set-tag-count! n)
  "Use N tags.  Windows on a tag that no longer exists move to the last one."
  (%set-tag-count! n)
  (unless %loading-config (%fit-tags)))   ; while loading, when it is done

;;; ------------------------------------------------------------------
;;; Config loading
;;; ------------------------------------------------------------------

(define %config-path #f)
(define %default-config #f)

(define (%make-directories dir)
  (unless (file-exists? dir)
    (%make-directories (dirname dir))
    (mkdir dir)))

;; Write a copy of DEFAULT to PATH; #t on success, #f (reported) on error.
;; The copy is a new, writable file even if DEFAULT is read-only (as in the
;; Guix store), and nothing that is already at PATH is replaced.
(define (%generate-config path default)
  (catch 'system-error
    (lambda ()
      (let ((contents (call-with-input-file default get-bytevector-all #:binary #t)))
        (%make-directories (dirname path))
        (let ((port (open path (logior O_WRONLY O_CREAT O_EXCL))))
          (catch #t
            (lambda () (put-bytevector port contents) (close-port port))
            (lambda (key . args)
              (delete-file path)                  ; no half-written config
              (apply throw key args)))))
      (glasses-log (string-append "no config found; generated " path))
      #t)
    (lambda args
      (glasses-log (string-append "cannot generate " path ": "
                                  (strerror (system-error-errno args))))
      #f)))

;; Every default is set here, so that a reload forgets removed settings.
(define (%glasses-reset!)
  (%clear-keys)
  (set! gap-inner 8)
  (set! gap-outer 8)
  (set! per-tag-layouts #t)
  (set! %layouts `((tile . ,tile) (monocle . ,monocle) (bstack . ,bstack)))
  (set! %layout-symbols (list (cons 'tile "[]=") (cons 'monocle "[M]") (cons 'bstack "TTT")))
  (set! %defaults (vector 'tile 0.55 1))
  (set! %scratch-instance "scratchpad")
  (set! %scratch-command %default-scratch-command)
  (set! %hooks (make-hash-table))
  (set! %tag-state (make-hash-table))
  (set! %bindings (make-hash-table))
  (set! %next-binding 0)
  (set! %rules '())
  (set! %autostart '())
  (%set-tag-count! 9)
  (set-tag-names! '())
  (set-appearance!)
  (set-bar! #:enabled #f)
  (set-focus-follows-mouse! #t)
  (set-attach-as-master! #t)
  (set-mouse-modifier! "Super"))

;; Load the user's config, generating it first if there is none. If it is
;; broken, load the default one so there are always working key bindings.
;; Return #f, with the settings unchanged, if there is no config and it
;; cannot be generated.
(define (%glasses-load-config path default)
  (set! %config-path path)
  (set! %default-config default)
  (and (or (file-exists? path) (%generate-config path default))
       (begin
         (set! %loading-config #t)                ; layout settings = defaults
         (%glasses-reset!)
         (unless (%glasses-load path)
           (glasses-log (string-append "error in " path "; using the default config"))
           (%glasses-reset!)
           (%glasses-load default))
         (set! %loading-config #f)
         (set! %tag-state (make-hash-table))      ; drop any made while loading
         (%regrab-keys)
         (%fit-tags)
         #t)))

;; `glasses -e EXPR`: evaluate in this module; the printed values, or
;; "error: ..." (the client then exits non-zero).
(define (%glasses-eval-string str)
  (catch #t
    (lambda ()
      (call-with-values (lambda () (eval-string str #:module (current-module)))
        (lambda vals
          (string-join (map object->string (filter (negate unspecified?) vals)) "\n"))))
    (lambda (key . args)
      (call-with-output-string
        (lambda (port)
          (display "error: " port)
          (print-exception port #f key args))))))

(define (reload-config)
  (when (%glasses-load-config %config-path %default-config)
    (glasses-log "configuration reloaded")))
