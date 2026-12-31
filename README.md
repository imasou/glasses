# glasses

**glasses** is a keyboard-driven, dwm-like tiling window manager for X11 /
[Xlibre](https://github.com/X11Libre/xserver), built for the
[stream](../../../stream) compositor. It follows the
[River](https://isaacfreund.com/blog/river-window-management/) split: stream
renders, glasses decides.

glasses is written in **Nim** (mechanism) and **GNU Guile** (policy):

| Part | Language | Owns |
|------|----------|------|
| core (`src/`) | Nim | X11 event loop, ICCCM/EWMH, focus, tags, stacking, struts, mouse move/resize, stream transactions |
| runtime (`scm/glasses.scm`) | Guile | key bindings, layouts, rules, scratchpad, appearance, config reload |
| your config (`~/.config/glasses/config.scm`) | Guile | everything you want to change |

Guile is embedded in the same process (libguile): no IPC, no per-keypress
round trip. Scheme errors are caught and reported; a broken config falls back
to the default one, so you always keep working key bindings.

> **Status:** early development. The test suite covers tiling, tags, monitors
> and the bar under Xvfb; real multi-monitor hardware is untested
> (see [Roadmap](#roadmap)).

## Features

- dwm-style tags (bitmasks): view, tag, toggle-view, toggle-tag
- Layouts written in Scheme: `tile`, `monocle`, `bstack`, or define your own
- Per-tag layouts: each monitor+tag remembers its layout, mfact and nmaster
- Multi-monitor (RandR 1.5): each monitor has its own tags; focus or send
  windows across monitors; hotplug and `xrandr --setmonitor` splits
- Built-in bar per monitor: tags (occupied/urgent), layout, title, status
  (`xsetroot -name` or `set-status!`); click to switch tags
- Urgency hints: red border, shown in the bar, `focus-urgent`
- Scheme hooks on focus, manage, unmanage, title, urgent and tag changes
- `glasses -e '(expr)'`: script or inspect the running WM from a shell
- Master count/factor, inner/outer gaps, borders
- Rules by class/instance/title (floating, tags, centred)
- Scratchpad terminal on a hidden tag
- Floating windows, Super+drag to move (button 1) / resize (button 3)
- Fullscreen (`_NET_WM_STATE_FULLSCREEN`), dialogs/transients float
- Docks/bars (`_NET_WM_WINDOW_TYPE_DOCK`) reserve space via struts
- Focus follows mouse (optional) and click-to-focus
- Graceful close (`WM_DELETE_WINDOW`), `WM_TAKE_FOCUS`, size hints
- EWMH desktops/client list/active window, so external bars work
- Live config reload, in-place restart that keeps your windows
- stream integration: each re-layout is wrapped in `_STREAM_WM_TRANSACTION`,
  so stream shows it as a single frame

## Build & run

See [INSTALL.md](INSTALL.md) for dependencies.

```sh
make
./glasses              # uses ~/.config/glasses/config.scm
./glasses -c my.scm
```

Session script:

```sh
stream &
exec glasses
```

With stream cloned next to this repository, `scripts/run-baremetal.sh` builds
both and starts a logged test session from a text console.

## Default key bindings (`scm/config.scm`)

| Keys | Action |
|------|--------|
| `Super+Return` | terminal (WezTerm) |
| `Super+p` | launcher (dmenu_run) |
| `Super+j` / `Super+k` | focus next / previous |
| `Super+h` / `Super+l` | shrink / grow master area |
| `Super+i` / `Super+d` | more / fewer masters |
| `Super+Shift+Return` | swap focused window with master |
| `Super+q` | close window |
| `Super+s` | toggle floating |
| `Super+f` | toggle fullscreen |
| `Super+t` / `m` / `u` | tile / monocle / bottom-stack layout |
| `Super+b` | show/hide the bar |
| `Super+comma` / `period` | focus previous / next monitor |
| `Super+Shift+comma` / `period` | send window to previous / next monitor |
| `Super+Shift+u` | jump to the urgent window |
| `Super+space` | next layout |
| `Super+1…0` | view tag 1…10 |
| `Super+Shift+1…0` | move window to tag |
| `Super+Control+1…0` | add/remove tag from view |
| `Super+Control+Shift+1…0` | add/remove tag on window |
| `Super+Tab` / `Super+Shift+Tab` | next / previous tag |
| `Super+grave` | previously viewed tags |
| `Super+a` | view all tags |
| `Alt+s` | scratchpad |
| `Super+drag` | move (left button) / resize (right button) |
| `Super+Shift+r` | reload config |
| `Super+Control+r` | restart glasses (windows and their tags are kept) |
| `Super+Escape` | quit |

## Configuration

glasses always runs from a config file: `~/.config/glasses/config.scm`
(`$XDG_CONFIG_HOME` is respected), or the file given with `-c`. If the file
does not exist, glasses generates it from the default config; an existing file
is never overwritten. If it cannot be generated, glasses reports why and exits.
Edit the file and press `Super+Shift+r` to apply it. It is plain Guile:

```scheme
(define-keys
  ("Super+Return" (spawn "alacritty"))
  ("Super+w"      (spawn "firefox")))

(add-rule! #:class "mpv" #:floating #t #:center #t)

;; A custom layout: (n x y w h) -> list of (x y w h); "|||" in the bar.
(define-layout! 'columns
  (lambda (n x y w h)
    (map (lambda (i) (list (+ x (* i (quotient w n))) y (quotient w n) h))
         (iota n)))
  "|||")

;; Bar look and tag names.
(set-bar! #:font "JetBrains Mono 11" #:selected-background "#5e81ac")
(set-tag-names! '("web" "dev" "3" "4" "5" "6" "7" "chat" "music" "0"))

;; React to events.
(on 'urgent (lambda (win) (spawn "notify-send 'glasses' 'a window wants attention'")))
```

From a shell (or a status script):

Reloading starts again from the built-in defaults, so a setting removed from
the file is forgotten. A binding may name a shifted symbol directly
(`Super+question`).

`glasses -e` talks to the running glasses over a socket in
`$XDG_RUNTIME_DIR`, which login managers set; without it there is no socket.

```sh
glasses -e '(view (tag-mask 3))'
glasses -e '(window-info (focused-window))'   # => ("org.wezfurlong.wezterm" "org.wezfurlong.wezterm" "zsh")
glasses -e '(set-status! "hello")'
```

Every layout setting is per monitor and tag; while the config file loads,
`set-layout!`, `set-mfact!` and friends set the defaults for all tags.
`(set-per-tag-layouts! #f)` makes them global instead.

Primitives provided by the core: `spawn`, `focus-stack`, `zoom`,
`kill-client`, `view`, `toggle-view`, `tag`, `toggle-tag`, `view-previous`,
`toggle-floating`, `toggle-fullscreen`, `arrange!`, `quit`, `restart`,
`current-tags`, `tag-count`, `set-tag-count!`, `screen-size`,
`monitor-count`, `current-monitor`, `monitor-geometry`, `focus-monitor`,
`tag-monitor`, `focus-urgent`, `focused-window`, `window-info`,
`set-focus-follows-mouse!`, `set-attach-as-master!`, `find-client`,
`focus-window`, `focused-class`, `toggle-bar`, `set-status!`,
`set-tag-names!`, `glasses-log`. The runtime adds `bind-key`, `define-keys`,
`set-layout!`, `cycle-layout!`, `define-layout!`, `set-per-tag-layouts!`,
`set-mfact!`, `adjust-mfact!`, `adjust-nmaster!`, `set-gaps!`, `add-rule!`,
`define-scratchpad!`, `scratchpad-toggle`, `set-appearance!`, `set-bar!`,
`set-mouse-modifier!`, `on`, `autostart`, `reload-config` and tag helpers
(`tag-mask`, `all-tags`, `view-all`, `view-next`, `view-prev`).

## Layout of the source

| File | Purpose |
|------|---------|
| `src/glasses.nim` | entry point, config lookup, event loop, restart |
| `src/wm.nim` | clients, monitors, focus, tags, layout application, events |
| `src/bar.nim` | the bar (cairo/pango) |
| `src/ipc.nim` | command socket for `glasses -e` |
| `src/api.nim` | Scheme primitives, process spawning |
| `src/guile.nim` | libguile bindings and the error-safe call bridge |
| `src/xcb.nim` | XCB bindings (types imported from the C headers) |
| `scm/glasses.scm` | runtime library |
| `scm/config.scm` | default config |
| `scripts/test-headless.py` | integration tests for glasses and stream (`make check`) |
| `scripts/run-baremetal.sh` | test session on a real X server |

## Roadmap

Milestones are in priority order. Each one is complete when its exit criteria
are met on real hardware, not only in the headless test suite.

| # | Milestone | Status |
|---|-----------|--------|
| 1 | Hardware and application validation | In progress |
| 2 | Status information and scripting | Planned |
| 3 | More window management features | Planned |
| 4 | More layouts | Planned |
| 5 | Guix package and service | In progress |

### 1. Hardware and application validation

- [x] Single-monitor sessions on Xlibre with browsers and a Steam game
- [ ] Fullscreen games that ask to bypass the compositor
- [ ] Several physical monitors, including hotplug
- [ ] Bar rendering on HiDPI displays and with different fonts
- [ ] Java applications and programs with many dialogs

**Exit criteria:** each case is tested and its limitations documented.

### 2. Status information and scripting

The bar shows any text it is given, but nothing provides it by default.

- [ ] Timers in Scheme, so a config can refresh the status itself
- [ ] Example status for date, volume and battery
- [ ] List of all windows with their tags, geometry and state
- [ ] Event stream for external bars and scripts

**Exit criteria:** a useful status line works from the config file alone, and
an external bar can follow glasses without polling.

### 3. More window management features

- [ ] Sticky windows (visible on every tag)
- [ ] Always-on-top windows (`_NET_WM_STATE_ABOVE`)
- [ ] Moves and resizes started by the application (`_NET_WM_MOVERESIZE`)
- [ ] Rules for monitor, size and position
- [ ] Key modes and several named scratchpads
- [ ] Orderly shutdown that asks windows to close first
- [ ] Resize handshake (`_NET_WM_SYNC_REQUEST`)
- [ ] Window swallowing (a program replaces the terminal that started it)

**Exit criteria:** each feature is documented and covered by the test suite.

### 4. More layouts

- [ ] Dwindle
- [ ] Pass window ids and the focused index to layouts
- [ ] Scrolling and tabbed layouts

**Exit criteria:** each layout is documented and covered by the test suite.

### 5. Guix package and service

- [x] Package in a Guix channel
- [ ] Tagged releases
- [ ] Guix Home service that starts the session

**Exit criteria:** a session can be declared in one Scheme file.

## License

GPLv3+. See [LICENSE](LICENSE).
