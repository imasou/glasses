#!/usr/bin/env python3
"""Headless integration test for stream + glasses.

Starts Xvfb, the stream compositor and the glasses WM, then drives them with
XTest key/mouse events and checks window geometry, EWMH state and composited
pixels. Needs: Xvfb, xterm, python-xlib, and the stream repository next to
this one (or its path in STREAM_DIR).

    scripts/test-headless.py            # run everything
    scripts/test-headless.py -k scratch # only tests whose name contains "scratch"
"""

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
import time
import traceback

from Xlib import X, Xatom, display
from Xlib.ext import xtest
from Xlib.protocol import event

ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
GLASSES = os.path.join(ROOT, "glasses")
STREAM = os.path.join(os.environ.get("STREAM_DIR") or os.path.join(ROOT, "..", "stream"), "stream")
DISPLAY = ":87"
W, H = 1280, 720
GAP, BW = 8, 2

# Keycodes of the default Xvfb (evdev) keymap.
SUPER, SHIFT, CTRL, ALT = 133, 50, 37, 64
K = {"Return": 36, "j": 44, "k": 45, "h": 43, "l": 46, "m": 58, "t": 28, "f": 41,
     "s": 39, "q": 24, "r": 27, "u": 30, "y": 29, "Tab": 23, "Escape": 9,
     "comma": 59, "period": 60,
     **{str(n): 9 + n for n in range(1, 10)}, "0": 19}

TEST_CONFIG = r"""
(set-appearance! #:border 2 #:focused "#ffffff" #:normal "#444444")
(set-gaps! 8 8)
(set-mfact! 0.55)
(set-tag-count! 10)
(set-focus-follows-mouse! #f)
(define-keys
  ("Super+Return" (spawn "xterm -name new -bg red"))
  ("Super+j" (focus-stack 1))
  ("Super+k" (focus-stack -1))
  ("Super+l" (adjust-mfact! 0.05))
  ("Super+h" (adjust-mfact! -0.05))
  ("Super+m" (set-layout! 'monocle))
  ("Super+t" (set-layout! 'tile))
  ("Super+s" (toggle-floating))
  ("Super+f" (toggle-fullscreen))
  ("Super+q" (kill-client))
  ("Super+Shift+r" (reload-config))
  ("Super+Control+r" (restart))
  ("Super+comma" (focus-monitor -1))
  ("Super+period" (focus-monitor 1))
  ("Super+Shift+comma" (tag-monitor -1))
  ("Super+Shift+period" (tag-monitor 1))
  ("Alt+s" (scratchpad-toggle)))
(for-each (lambda (n)
            (let ((key (number->string (modulo n 10))))
              (bind-key (string-append "Super+" key) (lambda () (view (tag-mask n))))
              (bind-key (string-append "Super+Shift+" key) (lambda () (tag (tag-mask n))))))
          (iota 10 1))
(define-scratchpad! #:instance "scratchpad" #:command "xterm -name scratchpad -geometry 40x10")
(add-rule! #:instance "floater" #:floating #t #:center #t)
"""


class Env:
    def __init__(self, tmp):
        self.tmp = tmp
        self.procs = []
        self.env = dict(os.environ, DISPLAY=DISPLAY, XAUTHORITY="/dev/null")
        self.config = os.path.join(tmp, "config.scm")
        with open(self.config, "w") as f:
            f.write(TEST_CONFIG)
        self.xvfb = self.spawn(["Xvfb", DISPLAY, "-screen", "0", f"{W}x{H}x24"], log="xvfb")
        time.sleep(1.0)
        self.d = display.Display(DISPLAY)
        self.root = self.d.screen().root
        self.stream = self.spawn([STREAM, "-v"], log="stream")
        self.glasses = self.start_glasses()

    def spawn(self, argv, log=None):
        out = open(os.path.join(self.tmp, log + ".log"), "a") if log else subprocess.DEVNULL
        p = subprocess.Popen(argv, env=self.env, stdout=out, stderr=subprocess.STDOUT)
        self.procs.append(p)
        return p

    def start_glasses(self, config=None, default_path=False):
        n = self.log("glasses").count("ready") if os.path.exists(os.path.join(self.tmp, "glasses.log")) else 0
        p = self.spawn([GLASSES] if default_path else [GLASSES, "-c", config or self.config],
                       log="glasses")
        assert wait_for(lambda: self.log("glasses").count("ready") > n), "glasses did not start"
        return p

    def log(self, name):
        with open(os.path.join(self.tmp, name + ".log")) as f:
            return f.read()

    def close(self):
        for p in reversed(self.procs):
            if p.poll() is None:
                p.terminate()
        for p in self.procs:
            try:
                p.wait(timeout=3)
            except subprocess.TimeoutExpired:
                p.kill()

    # --- X helpers -------------------------------------------------------
    def xterm(self, name, bg="red", extra=()):
        self.spawn(["xterm", "-name", name, "-bg", bg, *extra])
        assert wait_for(lambda: self.win(name) is not None), f"{name} never mapped"
        settle()
        return self.win(name)

    def win(self, instance):
        for w in self.root.query_tree().children:
            try:
                cls = w.get_wm_class()
                if cls and cls[0] == instance and w.get_attributes().map_state == X.IsViewable:
                    return w
            except Exception:
                pass
        return None

    def geom(self, instance):
        g = self.win(instance).get_geometry()
        return (g.x, g.y, g.width, g.height, g.border_width)

    def keys(self, *codes):
        for c in codes:
            xtest.fake_input(self.d, X.KeyPress, c)
        for c in reversed(codes):
            xtest.fake_input(self.d, X.KeyRelease, c)
        self.d.sync()
        settle()

    def prop(self, win, name, typ=Xatom.CARDINAL):
        p = win.get_full_property(self.d.intern_atom(name), typ)
        return list(p.value) if p else None

    def pixel(self, x, y):
        img = self.root.get_image(x, y, 1, 1, X.ZPixmap, 0xFFFFFFFF)
        b, g, r = img.data[0], img.data[1], img.data[2]
        return f"{r:02x}{g:02x}{b:02x}"

    def focus_named(self, instance):
        self.client_message(self.win(instance), "_NET_ACTIVE_WINDOW", [2, 0, 0])

    def client_message(self, win, typ, data):
        ev = event.ClientMessage(window=win, client_type=self.d.intern_atom(typ),
                                 data=(32, (data + [0] * 5)[:5]))
        self.root.send_event(ev, event_mask=X.SubstructureRedirectMask | X.SubstructureNotifyMask)
        self.d.sync()
        settle()


def settle(t=0.25):
    time.sleep(t)


def wait_for(pred, timeout=4.0):
    end = time.time() + timeout
    while time.time() < end:
        try:
            if pred():
                return True
        except Exception:
            pass
        time.sleep(0.05)
    return False


def eq(actual, expected, what):
    assert actual == expected, f"{what}: expected {expected}, got {actual}"


# --------------------------------------------------------------------------
# Tests (run in order, sharing one session)
# --------------------------------------------------------------------------

def tile_math(n_stack, mfact=0.55):
    aw, ah = W - 2 * GAP, H - 2 * GAP
    mw = round((aw - GAP) * mfact)
    master = (GAP, GAP, mw - 2 * BW, ah - 2 * BW, BW)
    sx = GAP + mw + GAP
    stack = (sx, GAP, aw - mw - GAP - 2 * BW, ah - 2 * BW, BW) if n_stack == 1 else None
    return master, stack


def test_single_window_fills_area(e):
    e.xterm("a")
    eq(e.geom("a"), (GAP, GAP, W - 2 * GAP - 2 * BW, H - 2 * GAP - 2 * BW, BW), "single window")


def test_new_window_becomes_master(e):
    e.xterm("b", bg="blue")
    master, stack = tile_math(1)
    eq(e.geom("b"), master, "new window is master")
    eq(e.geom("a"), stack, "old window moved to stack")
    eq(e.prop(e.root, "_NET_ACTIVE_WINDOW", Xatom.WINDOW), [e.win("b").id], "new window focused")


def test_client_cannot_resize_tiled_window(e):
    before = e.geom("a")
    e.win("a").configure(width=200, height=100)
    e.d.sync()
    settle()
    eq(e.geom("a"), before, "tiled geometry kept")


def test_mfact_and_monocle(e):
    e.keys(SUPER, K["l"])
    master, _ = tile_math(1, 0.60)
    eq(e.geom("b"), master, "mfact 0.60")
    e.keys(SUPER, K["h"])
    e.keys(SUPER, K["m"])
    full = (GAP, GAP, W - 2 * GAP - 2 * BW, H - 2 * GAP - 2 * BW, BW)
    eq(e.geom("a"), full, "monocle a")
    eq(e.geom("b"), full, "monocle b")
    e.keys(SUPER, K["t"])


def test_tags_hide_and_show(e):
    e.keys(SUPER, K["2"])
    assert e.geom("a")[0] < 0 and e.geom("b")[0] < 0, "windows hidden on tag 2"
    eq(e.prop(e.root, "_NET_CURRENT_DESKTOP"), [1], "current desktop")
    e.keys(SUPER, K["1"])
    master, _ = tile_math(1)
    eq(e.geom("b"), master, "windows back on tag 1")


def test_move_window_to_tag(e):
    e.keys(SUPER, K["k"])                       # focus b (wraps from b → a → b)
    focused = e.prop(e.root, "_NET_ACTIVE_WINDOW", Xatom.WINDOW)[0]
    name = "a" if focused == e.win("a").id else "b"
    other = "b" if name == "a" else "a"
    e.keys(SUPER, SHIFT, K["3"])
    assert e.geom(name)[0] < 0, "moved window hidden"
    eq(e.geom(other)[2], W - 2 * GAP - 2 * BW, "remaining window fills the area")
    e.keys(SUPER, K["3"])
    eq(e.geom(name)[2], W - 2 * GAP - 2 * BW, "window alone on tag 3")
    e.keys(SUPER, SHIFT, K["1"])
    e.keys(SUPER, K["1"])


def test_rules_float_and_center(e):
    e.xterm("floater", extra=["-geometry", "40x10"])
    x, y, w, h, _ = e.geom("floater")
    assert abs((x + w / 2) - W / 2) <= 4 and abs((y + h / 2) - H / 2) <= 4, f"centred: {x},{y} {w}x{h}"
    master, _ = tile_math(1)
    eq(e.geom("b")[2], master[2], "floating window does not take a tile")
    e.keys(SUPER, K["q"])                       # xterm honours WM_DELETE_WINDOW
    assert wait_for(lambda: e.win("floater") is None), "floater closed by Super+q"


def test_fullscreen_via_ewmh_and_unredirect(e):
    win = e.win("a")
    e.client_message(win, "_NET_WM_STATE", [1, e.d.intern_atom("_NET_WM_STATE_FULLSCREEN"), 0, 1])
    eq(e.geom("a"), (0, 0, W, H, 0), "fullscreen geometry")
    assert wait_for(lambda: "unredirected" in e.log("stream")), "stream unredirected the fullscreen window"
    e.client_message(win, "_NET_WM_STATE", [0, e.d.intern_atom("_NET_WM_STATE_FULLSCREEN"), 0, 1])
    assert e.geom("a")[4] == BW, "border restored"
    assert wait_for(lambda: e.log("stream").count("redirected (compositing)") >= 1), "stream composites again"


def test_fullscreen_keeps_other_states(e):
    win = e.win("a")
    full, above = (e.d.intern_atom("_NET_WM_STATE_" + s) for s in ("FULLSCREEN", "ABOVE"))
    win.change_property(e.d.intern_atom("_NET_WM_STATE"), Xatom.ATOM, 32, [above])
    e.client_message(win, "_NET_WM_STATE", [1, full, 0, 1])
    eq(sorted(e.prop(win, "_NET_WM_STATE", Xatom.ATOM)), sorted([above, full]), "fullscreen is added")
    e.client_message(win, "_NET_WM_STATE", [0, full, 0, 1])
    eq(e.prop(win, "_NET_WM_STATE", Xatom.ATOM), [above], "only fullscreen is removed")
    win.delete_property(e.d.intern_atom("_NET_WM_STATE"))
    e.d.sync()


def test_composited_pixels(e):
    # a (red) and b (blue) are tiled: check stream draws them and the gaps.
    settle(0.3)
    ax, ay, aw, ah, _ = e.geom("a")
    bx, by, bw, bh, _ = e.geom("b")
    eq(e.pixel(ax + aw // 2, ay + ah - 10), "ff0000", "red window composited")
    eq(e.pixel(bx + bw // 2, by + bh - 10), "0000ff", "blue window composited")
    eq(e.pixel(2, 2), "202020", "background in the outer gap")
    eq(e.prop(e.root, "_STREAM_WM_TRANSACTION"), [0], "no transaction left open")


def test_mouse_drag_floats_and_moves(e):
    x, y, w, h, _ = e.geom("a")
    xtest.fake_input(e.d, X.MotionNotify, x=x + 50, y=y + 50)
    xtest.fake_input(e.d, X.KeyPress, SUPER)
    xtest.fake_input(e.d, X.ButtonPress, 1)
    e.d.sync(); settle(0.15)
    xtest.fake_input(e.d, X.MotionNotify, x=x + 150, y=y + 120)
    e.d.sync(); settle(0.15)
    xtest.fake_input(e.d, X.ButtonRelease, 1)
    xtest.fake_input(e.d, X.KeyRelease, SUPER)
    e.d.sync(); settle()
    nx, ny, _, _, _ = e.geom("a")
    eq((nx - x, ny - y), (100, 70), "dragged by the pointer delta")
    e.keys(SUPER, K["s"])                       # back to tiled
    eq(e.geom("a")[1], GAP, "tiled again")


def test_dock_struts_shrink_work_area(e):
    dock = e.root.create_window(0, 0, W, 30, 0, e.d.screen().root_depth)
    dock.change_property(e.d.intern_atom("_NET_WM_WINDOW_TYPE"), Xatom.ATOM, 32,
                         [e.d.intern_atom("_NET_WM_WINDOW_TYPE_DOCK")])
    dock.change_property(e.d.intern_atom("_NET_WM_STRUT_PARTIAL"), Xatom.CARDINAL, 32,
                         [0, 0, 30, 0] + [0] * 8)
    dock.map()
    e.d.sync(); settle()
    eq(e.geom("b")[1], 30 + GAP, "tiles start below the dock")
    dock.destroy()
    e.d.sync(); settle()
    eq(e.geom("b")[1], GAP, "work area restored")


def test_scratchpad_toggle(e):
    e.keys(ALT, K["s"])
    assert wait_for(lambda: e.win("scratchpad") is not None), "scratchpad spawned"
    settle()
    assert e.geom("scratchpad")[0] >= 0, "scratchpad visible"
    e.keys(ALT, K["s"])
    assert e.geom("scratchpad")[0] < 0, "scratchpad hidden"
    e.keys(ALT, K["s"])
    assert e.geom("scratchpad")[0] >= 0, "scratchpad shown again"
    e.keys(ALT, K["s"])


def test_reload_config(e):
    with open(e.config, "a") as f:
        f.write('\n(bind-key "Super+y" (lambda () (spawn "xterm -name fromreload")))\n')
    e.keys(SUPER, SHIFT, K["r"])
    assert wait_for(lambda: "configuration reloaded" in e.log("glasses")), "reloaded"
    e.keys(SUPER, K["y"])
    assert wait_for(lambda: e.win("fromreload") is not None), "new binding works after reload"
    e.keys(SUPER, K["q"])
    assert wait_for(lambda: e.win("fromreload") is None)


def full_width(x0=0, width=W):
    return (x0 + GAP, GAP, width - 2 * GAP - 2 * BW, H - 2 * GAP - 2 * BW, BW)


def test_per_tag_layouts(e):
    e.keys(SUPER, K["m"])                       # monocle on tag 1 only
    eq(e.geom("a"), e.geom("b"), "tag 1 monocle")
    e.keys(SUPER, K["4"])
    e.xterm("t4a")
    e.xterm("t4b")
    assert e.geom("t4a")[0] != e.geom("t4b")[0], "tag 4 still tiles"
    e.keys(SUPER, K["1"])
    eq(e.geom("a"), e.geom("b"), "tag 1 kept monocle")
    e.keys(SUPER, K["t"])
    e.keys(SUPER, K["4"])
    for n in ("t4b", "t4a"):
        e.focus_named(n)
        e.keys(SUPER, K["q"])
        assert wait_for(lambda: e.win(n) is None), f"{n} closed"
    e.keys(SUPER, K["1"])


def xrandr(e, *args):
    subprocess.run(["xrandr", *args], env=e.env, check=True, capture_output=True)
    settle(0.4)


def test_monitors_split_layout(e):
    xrandr(e, "--setmonitor", "L", f"{W // 2}/0x{H}/0+0+0", "none")
    xrandr(e, "--setmonitor", "R", f"{W // 2}/0x{H}/0+{W // 2}+0", "none")
    for n in ("a", "b"):
        x, _, w, _, _ = e.geom(n)
        assert x >= 0 and x + w <= W // 2, f"{n} tiled within the left monitor: {e.geom(n)}"


def test_new_window_on_focused_monitor(e):
    e.keys(SUPER, K["period"])
    e.xterm("right")
    eq(e.geom("right"), full_width(W // 2, W // 2), "alone on the right monitor")


def test_fullscreen_fills_its_monitor(e):
    win = e.win("right")
    fs = e.d.intern_atom("_NET_WM_STATE_FULLSCREEN")
    e.client_message(win, "_NET_WM_STATE", [1, fs, 0, 1])
    eq(e.geom("right"), (W // 2, 0, W // 2, H, 0), "fullscreen on the right monitor")
    e.client_message(win, "_NET_WM_STATE", [0, fs, 0, 1])


def test_send_window_to_other_monitor(e):
    e.focus_named("right")
    e.keys(SUPER, SHIFT, K["comma"])
    x, _, w, _, _ = e.geom("right")
    assert x + w <= W // 2, f"moved to the left monitor: {e.geom('right')}"
    e.focus_named("right")
    e.keys(SUPER, K["q"])
    assert wait_for(lambda: e.win("right") is None)


def test_monitors_removed(e):
    xrandr(e, "--delmonitor", "L")
    xrandr(e, "--delmonitor", "R")
    master, _ = tile_math(1)
    eq(e.geom("b")[2] + e.geom("a")[2] > W // 2, True, "windows use the whole screen again")


def glasses_eval(e, expr):
    r = subprocess.run([GLASSES, "-e", expr], env=e.env, capture_output=True, text=True, timeout=5)
    settle(0.2)
    return r.returncode, r.stdout.strip(), r.stderr.strip()


def test_eval_socket(e):
    eq(glasses_eval(e, "(+ 1 2)")[:2], (0, "3"), "eval result")
    eq(glasses_eval(e, "(current-tags)")[:2], (0, "1"), "query state")
    code, _, err = glasses_eval(e, "(no-such-procedure)")
    assert code == 1 and "error" in err and "no-such-procedure" in err, err


def test_eval_spawn_returns_at_once(e):
    start = time.monotonic()
    eq(glasses_eval(e, '(spawn "sleep 4")')[0], 0, "spawn succeeds")
    assert time.monotonic() - start < 2, "waited for the spawned program"


def test_pager_moves_window(e):
    a, b = e.win("a"), e.win("b")
    e.focus_named("b")
    e.client_message(a, "_NET_WM_DESKTOP", [2, 2])
    eq(e.prop(a, "_NET_WM_DESKTOP"), [2], "moved to the third tag")
    assert e.geom("a")[0] < 0, "hidden while tag 1 is viewed"
    eq(e.prop(e.root, "_NET_ACTIVE_WINDOW", Xatom.WINDOW), [b.id], "focus is unchanged")
    e.client_message(a, "_NET_WM_DESKTOP", [99, 2])
    eq(e.prop(a, "_NET_WM_DESKTOP"), [2], "an unknown desktop is ignored")
    e.client_message(a, "_NET_WM_DESKTOP", [0xFFFFFFFF, 2])
    eq(e.prop(a, "_NET_WM_DESKTOP"), [0xFFFFFFFF], "on every tag")
    assert e.geom("a")[0] >= 0, "visible on tag 1"
    e.client_message(a, "_NET_WM_DESKTOP", [0, 2])
    eq(e.prop(a, "_NET_WM_DESKTOP"), [0], "back on the first tag")


def test_tag_names_are_published(e):
    def names():
        value = e.root.get_full_property(e.d.intern_atom("_NET_DESKTOP_NAMES"), X.AnyPropertyType).value
        return (value if isinstance(value, bytes) else value.encode()).decode().rstrip("\0").split("\0")
    glasses_eval(e, "(set-tag-names! '(\"web\" \"dev\"))")
    eq(names(), ["web", "dev"] + [str(n) for n in range(3, 11)], "custom names, then numbers")
    glasses_eval(e, "(set-tag-names! '())")
    eq(names()[0], "1", "numbers again")


def test_hooks(e):
    glasses_eval(e, "(define focus-count 0) (on 'focus (lambda (w) (set! focus-count (+ focus-count 1))))")
    for n in ("a", "b", "a"):
        e.focus_named(n)
    code, out, _ = glasses_eval(e, "focus-count")
    assert code == 0 and int(out) >= 2, f"focus hook ran: {out}"


def test_urgency(e):
    e.focus_named("b")
    a = e.win("a")
    a.change_property(Xatom.WM_HINTS, Xatom.WM_HINTS, 32, [256, 0, 0, 0, 0, 0, 0, 0, 0])
    e.d.sync()
    settle(0.4)
    x, y, w, h, _ = e.geom("a")
    eq(e.pixel(x, y + h // 2), "ff5555", "urgent border")
    glasses_eval(e, "(focus-urgent)")
    eq(e.prop(e.root, "_NET_ACTIVE_WINDOW", Xatom.WINDOW), [a.id], "focus-urgent")
    settle(0.3)
    eq(e.pixel(x, y + h // 2), "ffffff", "focused border, urgency cleared")


def test_bar(e):
    code, _, err = glasses_eval(e, "(set-bar! #:enabled #t)")
    assert code == 0, err
    assert wait_for(lambda: e.win("glasses-bar") is not None), "bar window mapped"
    bx, by, bw, bh, _ = e.geom("glasses-bar")
    eq((bx, by, bw), (0, 0, W), "bar across the top")
    assert 10 < bh < 40, f"bar height {bh}"
    eq(e.geom("a")[1], bh + GAP, "tiles start below the bar")
    settle(0.3)
    eq(e.pixel(1, bh - 2), "005577", "selected tag highlighted")
    e.keys(SUPER, K["3"])
    xtest.fake_input(e.d, X.MotionNotify, x=1, y=bh // 2)
    xtest.fake_input(e.d, X.ButtonPress, 1)
    xtest.fake_input(e.d, X.ButtonRelease, 1)
    e.d.sync()
    settle(0.3)
    eq(e.prop(e.root, "_NET_CURRENT_DESKTOP"), [0], "clicking tag 1 in the bar views it")
    glasses_eval(e, "(toggle-bar)")
    assert wait_for(lambda: e.win("glasses-bar") is None), "bar hidden"
    eq(e.geom("a")[1], GAP, "space returned")


def test_restart_keeps_windows(e):
    before = sorted(e.prop(e.root, "_NET_CLIENT_LIST", Xatom.WINDOW))
    e.keys(SUPER, CTRL, K["r"])
    assert wait_for(lambda: e.log("glasses").count("ready") >= 2), "glasses restarted"
    settle(0.5)
    eq(sorted(e.prop(e.root, "_NET_CLIENT_LIST", Xatom.WINDOW)), before, "same clients after restart")
    master, _ = tile_math(len(before) - 1) if len(before) == 2 else (None, None)
    if master:
        assert e.geom("a")[1] == GAP and e.geom("b")[1] == GAP, "re-tiled after restart"


def test_second_wm_refused(e):
    r = subprocess.run([GLASSES, "-c", e.config], env=e.env, capture_output=True, text=True, timeout=5)
    assert r.returncode != 0 and "another window manager" in r.stderr, r.stderr


def test_broken_config_falls_back(e):
    bad = os.path.join(e.tmp, "bad.scm")
    with open(bad, "w") as f:
        f.write("(this is not valid")
    # Stop the current WM, start one with a broken config.
    e.glasses.terminate()
    e.glasses.wait(timeout=3)
    with open(os.path.join(e.tmp, "glasses.log"), "a") as f:
        f.write("--- restarting with a broken config\n")
    e.glasses = e.start_glasses(bad)
    assert "using the default config" in e.log("glasses"), e.log("glasses")
    # The default config binds Super+m to monocle.
    e.keys(SUPER, K["m"])
    eq(e.geom("a")[2], e.geom("b")[2], "default bindings active")


def test_missing_config_is_generated(e):
    e.glasses.terminate()
    e.glasses.wait(timeout=3)
    with open(os.path.join(ROOT, "scm", "config.scm")) as f:
        default = f.read()
    # Installed files can be read-only (Guix store); the copy must not be.
    data = os.path.join(e.tmp, "data")
    shutil.copytree(os.path.join(ROOT, "scm"), data)
    os.chmod(os.path.join(data, "config.scm"), 0o444)
    e.env.update(XDG_CONFIG_HOME=os.path.join(e.tmp, "xdg"), GLASSES_DATA_DIR=data)
    path = os.path.join(e.tmp, "xdg", "glasses", "config.scm")
    e.glasses = e.start_glasses(default_path=True)
    with open(path) as f:
        eq(f.read(), default, "generated config")
    assert os.stat(path).st_mode & 0o200, "generated config is writable"

    # An existing config is used as it is.
    e.glasses.terminate()
    e.glasses.wait(timeout=3)
    with open(path, "a") as f:
        f.write('(glasses-log "edited config loaded")\n')
    e.glasses = e.start_glasses(default_path=True)
    assert "edited config loaded" in e.log("glasses"), "existing config used"
    with open(path) as f:
        assert "edited config loaded" in f.read(), "existing config kept"

    # Reloading generates it again if it was deleted.
    os.remove(path)
    e.keys(SUPER, SHIFT, K["r"])
    assert wait_for(lambda: os.path.exists(path)), "generated on reload"


def test_no_config_refuses_to_run(e):
    e.glasses.terminate()
    e.glasses.wait(timeout=3)
    blocker = os.path.join(e.tmp, "not-a-directory")
    open(blocker, "w").close()
    r = subprocess.run([GLASSES, "-c", os.path.join(blocker, "config.scm")],
                       env=e.env, capture_output=True, text=True, timeout=5)
    eq(r.returncode, 1, "exit status")
    assert "cannot run without a config" in r.stderr, r.stderr


TESTS = [v for k, v in list(globals().items()) if k.startswith("test_")]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-k", default="", help="only run tests whose name contains this")
    ap.add_argument("--keep", action="store_true", help="keep the temp dir with logs")
    args = ap.parse_args()

    for exe in (GLASSES, STREAM):
        if not os.access(exe, os.X_OK):
            sys.exit(f"build first: {exe} missing")

    tmp = tempfile.mkdtemp(prefix="glasses-test-")
    e = Env(tmp)
    failed = 0
    try:
        for t in TESTS:
            if args.k not in t.__name__:
                continue
            try:
                t(e)
                print(f"PASS {t.__name__}")
            except Exception as ex:
                failed += 1
                print(f"FAIL {t.__name__}: {ex}")
                if not isinstance(ex, AssertionError):
                    traceback.print_exc()
    finally:
        e.close()
    ran = len([t for t in TESTS if args.k in t.__name__])
    if failed or args.keep:
        print(f"\n{ran - failed} passed, {failed} failed  (logs: {tmp})")
    else:
        shutil.rmtree(tmp, ignore_errors=True)
        print(f"\n{ran} passed, 0 failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
