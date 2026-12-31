# glasses core: X11 mechanism. Policy (keys, layouts, rules) lives in Scheme.
#
# SPDX-License-Identifier: GPL-3.0-or-later

import std/[algorithm, math, sequtils, strutils]
import xcb, guile

type
  AtomName* = enum
    WmProtocols = "WM_PROTOCOLS", WmDeleteWindow = "WM_DELETE_WINDOW",
    WmTakeFocus = "WM_TAKE_FOCUS", WmState = "WM_STATE",
    NetSupported = "_NET_SUPPORTED", NetSupportingWmCheck = "_NET_SUPPORTING_WM_CHECK",
    NetWmName = "_NET_WM_NAME", NetWmState = "_NET_WM_STATE",
    NetWmStateFullscreen = "_NET_WM_STATE_FULLSCREEN",
    NetWmStateDemandsAttention = "_NET_WM_STATE_DEMANDS_ATTENTION",
    NetWmWindowType = "_NET_WM_WINDOW_TYPE", NetWmWindowTypeDialog = "_NET_WM_WINDOW_TYPE_DIALOG",
    NetWmWindowTypeUtility = "_NET_WM_WINDOW_TYPE_UTILITY",
    NetWmWindowTypeSplash = "_NET_WM_WINDOW_TYPE_SPLASH",
    NetWmWindowTypeToolbar = "_NET_WM_WINDOW_TYPE_TOOLBAR",
    NetWmWindowTypeDock = "_NET_WM_WINDOW_TYPE_DOCK",
    NetActiveWindow = "_NET_ACTIVE_WINDOW", NetClientList = "_NET_CLIENT_LIST",
    NetCloseWindow = "_NET_CLOSE_WINDOW", NetNumberOfDesktops = "_NET_NUMBER_OF_DESKTOPS",
    NetCurrentDesktop = "_NET_CURRENT_DESKTOP", NetDesktopNames = "_NET_DESKTOP_NAMES",
    NetWmDesktop = "_NET_WM_DESKTOP", NetWmStrut = "_NET_WM_STRUT",
    NetWmStrutPartial = "_NET_WM_STRUT_PARTIAL", Utf8String = "UTF8_STRING",
    StreamTransaction = "_STREAM_WM_TRANSACTION", GlassesTags = "_GLASSES_TAGS"

  SizeHints = object
    minW, minH, maxW, maxH, baseW, baseH, incW, incH: int

  Monitor* = ref object
    num*: int                        # index, left to right
    x*, y*, w*, h*: int
    tagset*, prevTagset: uint32

  Client* = ref object
    win*: Window
    mon*: Monitor
    x, y, w, h, bw: int              # last geometry sent to X (inner size)
    dirty: bool                      # force the next resize() to configure
    fx, fy, fw, fh: int              # remembered floating geometry
    tags*: uint32
    transientFor: Window
    floating*, fullscreen*, urgent*: bool
    neverFocus, canDelete, canTakeFocus, fixed: bool
    hints: SizeHints
    class*, instance*: string

  Dock = object
    win: Window
    # _NET_WM_STRUT_PARTIAL: left, right, top, bottom, then the start/end
    # of each along its edge (left_start_y, left_end_y, ... bottom_end_x).
    strut: array[12, int]

  Drag = object
    active, resize: bool
    c: Client
    px, py, ox, oy, ow, oh: int

  Binding = object
    mods: uint16
    sym: Keysym
    id: int

const
  ScratchTag* = 1'u32 shl 30         # hidden tag used by the scratchpad
  WithdrawnState = 0'u32
  NormalState = 1'u32
  IconicState = 3'u32

var
  conn*: ptr Connection
  screen*: ptr Screen
  root*: Window
  sw*, sh*: int                      # screen size
  clients*: seq[Client]              # tiling order, [0] is master
  focusStack: seq[Client]            # most recently focused first
  sel*: Client
  mons*: seq[Monitor]
  selmon*: Monitor                   # where new windows go and commands act
  # Settings. scm/glasses.scm owns the defaults and applies them on load.
  numTags*: int
  borderWidth*: int
  colFocused*: uint32
  colNormal*: uint32
  colUrgent*: uint32
  focusFollowsMouse*: bool
  attachAsMaster*: bool              # dwm: new windows become master
  mouseMod*: uint16
  running* = true
  restartRequested* = false

  atoms: array[AtomName, Atom]
  checkWin: Window
  keySyms: ptr KeySymbols
  numlockMask: uint16
  bindings: seq[Binding]
  docks: seq[Dock]
  drag: Drag
  enterIgnoreSeq: uint32
  lastStack: seq[Window]
  randrEvent: uint8                  # first RandR event code, 0 if absent

proc log*(msg: string) = stderr.writeLine("glasses: " & msg)

# Bar state shared with bar.nim (which draws it).
var
  barDirty*: bool                    # needs a redraw
  barEnabled*: bool
  barTop*: bool
  barHeight*: int                    # 0 while disabled
  barWindows*: seq[Window]           # stacked above tiled windows
  barEventHook*: proc (ev: ptr GenericEvent): bool   # true if it was a bar event
  statusText*: string                # root WM_NAME (xsetroot -name) or set-status!
  tagNames*: seq[string]

proc runHook*(name: string, args: varargs[SCM]) =
  ## Run the Scheme procedures registered with (on 'name proc).
  # No Nim seq here: Guile's collector cannot see SCM values in Nim's heap.
  discard applyScheme("%glasses-hook", scm_cons(toScm(name), list(args)))

# ---------------------------------------------------------------------------
# Small X helpers
# ---------------------------------------------------------------------------

proc atom*(a: AtomName): Atom = atoms[a]

proc setProp(w: Window, prop, typ: Atom, data: openArray[uint32]) =
  discard xcb_change_property(conn, PROP_MODE_REPLACE, w, prop, typ, 32, uint32(data.len),
                              if data.len > 0: unsafeAddr data[0] else: nil)

proc setStrProp(w: Window, prop, typ: Atom, s: string) =
  discard xcb_change_property(conn, PROP_MODE_REPLACE, w, prop, typ, 8, uint32(s.len), s.cstring)

proc getProp32(w: Window, prop, typ: Atom, maxLen = 32'u32): seq[uint32] =
  withReply(xcb_get_property_reply(conn, xcb_get_property(conn, 0, w, prop, typ, 0, maxLen), nil)):
    if it.format == 32:
      let n = xcb_get_property_value_length(it) div 4
      let p = cast[ptr UncheckedArray[uint32]](xcb_get_property_value(it))
      for i in 0 ..< n: result.add(p[i])

proc getText(w: Window, prop: Atom): string =
  withReply(xcb_get_property_reply(conn, xcb_get_property(conn, 0, w, prop, 0, 0, 1024), nil)):
    let n = xcb_get_property_value_length(it)
    if it.format == 8 and n > 0:
      result = newString(n)
      copyMem(addr result[0], xcb_get_property_value(it), n)

proc configureWin(w: Window, mask: uint16, vals: openArray[uint32]) =
  discard xcb_configure_window(conn, w, mask, unsafeAddr vals[0])

proc sendClientMessage(w: Window, typ: Atom, data: openArray[uint32]) =
  var ev: ClientMessageEvent
  ev.response_type = CLIENT_MESSAGE
  ev.format = 32
  ev.window = w
  ev.`type` = typ
  for i, d in data: ev.data.data32[i] = d
  discard xcb_send_event(conn, 0, w, 0, addr ev)

# ---------------------------------------------------------------------------
# Client lookup & properties
# ---------------------------------------------------------------------------

proc findClient*(w: Window): Client =
  for c in clients:
    if c.win == w: return c

proc isVisible*(c: Client): bool = (c.tags and c.mon.tagset) != 0

proc lowestTag(mask: uint32): int =
  for i in 0 ..< numTags:
    if (mask and (1'u32 shl i)) != 0: return i
  0

proc allTags*(): uint32 = (1'u32 shl numTags) - 1

proc tagName*(i: int): string =
  if i < tagNames.len: tagNames[i] else: $(i + 1)

proc keepInside(c: Client, m: Monitor)
proc updateProtocols(c: Client) =
  let protos = getProp32(c.win, atom(WmProtocols), XA_ATOM)
  c.canDelete = atom(WmDeleteWindow) in protos
  c.canTakeFocus = atom(WmTakeFocus) in protos

proc updateSizeHints(c: Client) =
  # WM_SIZE_HINTS: flags, x, y, w, h, min w/h, max w/h, inc w/h, aspects(4), base w/h, gravity
  let h = getProp32(c.win, XA_WM_NORMAL_HINTS, XA_WM_SIZE_HINTS, 18)
  c.hints = SizeHints()
  if h.len >= 17:
    let flags = h[0]
    if (flags and 16) != 0: (c.hints.minW, c.hints.minH) = (int(h[5]), int(h[6]))
    if (flags and 32) != 0: (c.hints.maxW, c.hints.maxH) = (int(h[7]), int(h[8]))
    if (flags and 64) != 0: (c.hints.incW, c.hints.incH) = (int(h[9]), int(h[10]))
    if (flags and 256) != 0: (c.hints.baseW, c.hints.baseH) = (int(h[15]), int(h[16]))
  c.fixed = c.hints.maxW > 0 and c.hints.maxW == c.hints.minW and
            c.hints.maxH > 0 and c.hints.maxH == c.hints.minH

const UrgencyHint = 256'u32

proc borderColor(c: Client, focused: bool): uint32 =
  if focused: colFocused elif c.urgent: colUrgent else: colNormal

proc setBorder(c: Client, color: uint32)

proc setUrgent(c: Client, on: bool) =
  if c.urgent == on: return
  c.urgent = on
  barDirty = true
  if on: runHook("urgent", toScm(c.win))

proc updateWmHints(c: Client, focused: bool) =
  var h = getProp32(c.win, XA_WM_HINTS, XA_WM_HINTS, 9)
  c.neverFocus = h.len >= 2 and (h[0] and 1) != 0 and h[1] == 0
  if h.len > 0 and (h[0] and UrgencyHint) != 0:
    if focused:                       # already looking at it: clear the hint
      h[0] = h[0] and not UrgencyHint
      discard xcb_change_property(conn, PROP_MODE_REPLACE, c.win, XA_WM_HINTS, XA_WM_HINTS, 32,
                                  uint32(h.len), addr h[0])
    else:
      setUrgent(c, true)
      setBorder(c, colUrgent)

proc applySizeHints(c: Client, w, h: var int) =
  ## Honour min/max/increment hints (used for floating windows).
  w -= c.hints.baseW
  h -= c.hints.baseH
  if c.hints.incW > 0: w -= w mod c.hints.incW
  if c.hints.incH > 0: h -= h mod c.hints.incH
  w = max(w + c.hints.baseW, c.hints.minW)
  h = max(h + c.hints.baseH, c.hints.minH)
  if c.hints.maxW > 0: w = min(w, c.hints.maxW)
  if c.hints.maxH > 0: h = min(h, c.hints.maxH)
  w = max(w, 1)
  h = max(h, 1)

proc readClass(w: Window): (string, string) =
  let parts = getText(w, XA_WM_CLASS).split('\0')
  if parts.len > 0: result[0] = parts[0]
  if parts.len > 1: result[1] = parts[1]

proc title(w: Window): string =
  result = getText(w, atom(NetWmName))
  if result.len == 0: result = getText(w, XA_WM_NAME)

proc setWmState(w: Window, state: uint32) =
  setProp(w, atom(WmState), atom(WmState), [state, XCB_NONE])

# ---------------------------------------------------------------------------
# EWMH bookkeeping
# ---------------------------------------------------------------------------

proc updateClientList() =
  var wins: seq[uint32]
  for c in clients: wins.add(c.win)
  setProp(root, atom(NetClientList), XA_WINDOW, wins)

const AllDesktops = 0xffffffff'u32    # EWMH: the window is on every desktop

proc publishDesktop(c: Client) =
  ## _NET_WM_DESKTOP holds one number, so a window with several tags
  ## reports the lowest one.
  let desktop = if (c.tags and allTags()) == allTags(): AllDesktops else: uint32(lowestTag(c.tags))
  setProp(c.win, atom(NetWmDesktop), XA_CARDINAL, [desktop])
  setProp(c.win, atom(GlassesTags), XA_CARDINAL, [c.tags])   # all tags, for restart

proc updateDesktops*() =
  setProp(root, atom(NetNumberOfDesktops), XA_CARDINAL, [uint32(numTags)])
  setProp(root, atom(NetCurrentDesktop), XA_CARDINAL, [uint32(lowestTag(selmon.tagset))])
  var names = ""
  for i in 0 ..< numTags: names.add(tagName(i) & "\0")
  setStrProp(root, atom(NetDesktopNames), atom(Utf8String), names)
  for c in clients: publishDesktop(c)

# ---------------------------------------------------------------------------
# stream transaction protocol: stream holds its output while this is 1, so
# a whole re-layout reaches the screen as one frame.
# ---------------------------------------------------------------------------

proc setTransaction(open: bool) =
  setProp(root, atom(StreamTransaction), XA_CARDINAL, [uint32(ord(open))])

# ---------------------------------------------------------------------------
# Geometry
# ---------------------------------------------------------------------------

proc clampPos(v: int): int = clamp(v, int(int16.low), int(int16.high))

proc resize(c: Client, x, y, w, h, bw: int) =
  ## Configure only what changed; every ConfigureNotify costs a repaint.
  # X positions are 16-bit, and clients may ask for sizes that are not.
  let (x, y) = (clampPos(x), clampPos(y))
  let (w, h, bw) = (clamp(w, 1, int(int16.high)), clamp(h, 1, int(int16.high)), max(bw, 0))
  if not c.dirty and (x, y, w, h, bw) == (c.x, c.y, c.w, c.h, c.bw): return
  c.dirty = false
  (c.x, c.y, c.w, c.h, c.bw) = (x, y, w, h, bw)
  configureWin(c.win, CONFIG_X or CONFIG_Y or CONFIG_WIDTH or CONFIG_HEIGHT or CONFIG_BORDER_WIDTH,
               [cast[uint32](int32(c.x)), cast[uint32](int32(c.y)), uint32(c.w), uint32(c.h), uint32(c.bw)])

proc hide(c: Client) =
  # Off-screen instead of unmapped: unmapping would look like a withdraw.
  resize(c, -2 * (c.w + 2 * c.bw) - sw, c.y, c.w, c.h, c.bw)

proc sendConfigureNotify(c: Client) =
  ## ICCCM 4.1.5: tell a client its real geometry when we refuse its request.
  var ev: ConfigureNotifyEvent
  ev.response_type = CONFIGURE_NOTIFY
  ev.event = c.win
  ev.window = c.win
  ev.x = int16(c.x)
  ev.y = int16(c.y)
  ev.width = uint16(c.w)
  ev.height = uint16(c.h)
  ev.border_width = uint16(c.bw)
  discard xcb_send_event(conn, 0, c.win, EVENT_MASK_STRUCTURE_NOTIFY, addr ev)

proc workArea(m: Monitor): (int, int, int, int) =
  ## The monitor minus the struts of docks on the screen edges it touches.
  proc overlaps(a0, a1, b0, b1: int): bool = a0 < b1 and b0 < a1
  var (x0, y0, x1, y1) = (m.x, m.y, m.x + m.w, m.y + m.h)
  for d in docks:
    let s = d.strut
    if s[0] > 0 and overlaps(m.y, m.y + m.h, s[4], s[5] + 1): x0 = max(x0, s[0])
    if s[1] > 0 and overlaps(m.y, m.y + m.h, s[6], s[7] + 1): x1 = min(x1, sw - s[1])
    if s[2] > 0 and overlaps(m.x, m.x + m.w, s[8], s[9] + 1): y0 = max(y0, s[2])
    if s[3] > 0 and overlaps(m.x, m.x + m.w, s[10], s[11] + 1): y1 = min(y1, sh - s[3])
  if barEnabled:
    if barTop: y0 = max(y0, m.y + barHeight)
    else: y1 = min(y1, m.y + m.h - barHeight)
  (x0, y0, max(1, x1 - x0), max(1, y1 - y0))

proc monitorAt*(x, y: int): Monitor =
  for m in mons:
    if x >= m.x and x < m.x + m.w and y >= m.y and y < m.y + m.h: return m
  selmon

proc setBorder(c: Client, color: uint32) =
  var v = color or 0xff000000'u32     # opaque on windows with an alpha channel
  discard xcb_change_window_attributes(conn, c.win, CW_BORDER_PIXEL, addr v)

# ---------------------------------------------------------------------------
# Stacking & focus
# ---------------------------------------------------------------------------

proc coversParent(c: Client): bool =
  ## A dialog of a fullscreen window (directly or through other dialogs).
  var p = findClient(c.transientFor)
  for _ in 1 .. 8:                    # a client can make its hints loop
    if p == nil: return false
    if p.fullscreen and p.isVisible: return true
    p = findClient(p.transientFor)

proc restack() =
  ## Bottom → top: tiled, docks, floating (selected last), fullscreen, and
  ## the dialogs of fullscreen windows. Tiled windows are ordered by focus
  ## history, so monocle shows the one focused last.
  var order, above: seq[Window]
  for i in countdown(focusStack.high, 0):
    let c = focusStack[i]
    if c.isVisible and not c.floating and not c.fullscreen and not c.coversParent: order.add(c.win)
  for d in docks: order.add(d.win)
  for b in barWindows: order.add(b)
  var floating: seq[Client]
  for c in clients:
    if c.isVisible and not c.fullscreen and c != sel: floating.add(c)
  if sel != nil and sel.isVisible and not sel.fullscreen: floating.add(sel)
  for c in floating:
    if c.coversParent: above.add(c.win)
    elif c.floating: order.add(c.win)
  for c in clients:
    if c.isVisible and c.fullscreen: order.add(c.win)
  order.add(above)
  if order == lastStack: return
  lastStack = order
  for i in 1 ..< order.len:
    configureWin(order[i], CONFIG_SIBLING or CONFIG_STACK_MODE, [order[i - 1], STACK_MODE_ABOVE])

proc ignoreEnterEvents() =
  ## EnterNotify caused by our own moves must not steal focus.
  # Events caused by our moves carry an earlier request number than this
  # no-op; the second one gives the user's next pointer motion a later one.
  enterIgnoreSeq = uint32(xcb_no_operation(conn).sequence)
  discard xcb_no_operation(conn)

proc grabButtons(c: Client, focused: bool) =
  discard xcb_ungrab_button(conn, XCB_GRAB_ANY, c.win, MOD_ANY)
  if not focused:   # click-to-focus: catch the click, then replay it to the client
    discard xcb_grab_button(conn, 0, c.win, uint16(EVENT_MASK_BUTTON_PRESS), GRAB_MODE_SYNC,
                            GRAB_MODE_ASYNC, XCB_NONE, XCB_NONE, XCB_GRAB_ANY, MOD_ANY)

proc focus*(target: Client, raiseIt = true) =
  var c = target
  if c == nil or not c.isVisible:
    c = nil
    for f in focusStack:
      if f.isVisible and f.mon == selmon: c = f; break
  let changed = sel != c
  if sel != nil and sel != c:
    setBorder(sel, borderColor(sel, false))
    grabButtons(sel, false)
  if c != nil:
    selmon = c.mon
    if c.urgent:
      setUrgent(c, false)
      updateWmHints(c, true)          # clear the hint on the window too
    let i = focusStack.find(c)
    if i > 0:
      focusStack.delete(i)
      focusStack.insert(c, 0)
    setBorder(c, colFocused)
    grabButtons(c, true)
    if not c.neverFocus:
      discard xcb_set_input_focus(conn, INPUT_FOCUS_POINTER_ROOT, c.win, XCB_CURRENT_TIME)
    if c.canTakeFocus:
      sendClientMessage(c.win, atom(WmProtocols), [atom(WmTakeFocus), XCB_CURRENT_TIME])
    setProp(root, atom(NetActiveWindow), XA_WINDOW, [c.win])
  else:
    discard xcb_set_input_focus(conn, INPUT_FOCUS_POINTER_ROOT, root, XCB_CURRENT_TIME)
    discard xcb_delete_property(conn, root, atom(NetActiveWindow))
  sel = c
  if raiseIt: restack()      # not on hover: it must not reorder windows
  if changed:
    barDirty = true
    runHook("focus", if c == nil: SCM_BOOL_F else: toScm(c.win))

# ---------------------------------------------------------------------------
# Layout
# ---------------------------------------------------------------------------

proc arrangeMonitor(m: Monitor) =
  var tiled: seq[Client]
  for c in clients:
    if c.mon == m and c.isVisible and not c.floating and not c.fullscreen: tiled.add(c)

  let (ax, ay, aw, ah) = workArea(m)
  var rects: seq[array[4, int]]
  if tiled.len > 0:
    # The layout is chosen in Scheme: (n x y w h monitor tags) -> ((x y w h) ...)
    for r in callScheme("%glasses-arrange", toScm(tiled.len), toScm(ax), toScm(ay), toScm(aw), toScm(ah),
                        toScm(m.num), toScm(m.tagset)):
      var rect: array[4, int]
      var i = 0
      for v in r:
        if i < 4: rect[i] = toInt(v)
        inc i
      rects.add(rect)

  for i, c in tiled:
    # Fallback (layout error or too few rects): monocle.
    let r = if i < rects.len: rects[i] else: [ax, ay, aw, ah]
    resize(c, r[0], r[1], r[2] - 2 * borderWidth, r[3] - 2 * borderWidth, borderWidth)

  for c in clients:
    if c.mon != m or not c.isVisible: continue
    if c.fullscreen: resize(c, m.x, m.y, m.w, m.h, 0)
    elif c.floating: resize(c, c.fx, c.fy, c.fw, c.fh, borderWidth)

proc endDrag() =
  if drag.active:
    drag.active = false
    discard xcb_ungrab_pointer(conn, XCB_CURRENT_TIME)

proc arrange*() =
  # A dragged window that is no longer shown must not follow the pointer.
  if drag.active and not drag.c.isVisible: endDrag()
  setTransaction(true)
  for c in clients:
    if not c.isVisible: hide(c)
  for m in mons: arrangeMonitor(m)
  restack()
  setTransaction(false)
  ignoreEnterEvents()
  barDirty = true

# ---------------------------------------------------------------------------
# Docks (bars): mapped but not managed; their struts shrink the work area.
# ---------------------------------------------------------------------------

proc readStrut(w: Window): array[12, int] =
  var s = getProp32(w, atom(NetWmStrutPartial), XA_CARDINAL, 12)
  if s.len < 12:                          # plain _NET_WM_STRUT: whole edges
    s = getProp32(w, atom(NetWmStrut), XA_CARDINAL, 4)
    for i in 4 ..< 12: result[i] = if i mod 2 == 0: 0 else: high(int32)
  for i in 0 ..< min(12, s.len): result[i] = int(s[i])

proc dockIndex(w: Window): int =
  for i, d in docks:
    if d.win == w: return i
  -1

proc manageDock(w: Window) =
  if dockIndex(w) < 0:
    docks.add(Dock(win: w, strut: readStrut(w)))
  var mask = EVENT_MASK_STRUCTURE_NOTIFY or EVENT_MASK_PROPERTY_CHANGE
  discard xcb_change_window_attributes(conn, w, CW_EVENT_MASK, addr mask)
  discard xcb_map_window(conn, w)
  lastStack = @[]
  arrange()

# ---------------------------------------------------------------------------
# Manage / unmanage
# ---------------------------------------------------------------------------

proc setFullscreen*(c: Client, on: bool) =
  if on == c.fullscreen: return
  c.fullscreen = on
  # Only touch our own entry: the client may have set other states.
  var states = getProp32(c.win, atom(NetWmState), XA_ATOM)
  states.keepItIf(it != atom(NetWmStateFullscreen))
  if on: states.add(atom(NetWmStateFullscreen))
  setProp(c.win, atom(NetWmState), XA_ATOM, states)
  arrange()

proc keepInside(c: Client, m: Monitor) =
  ## Move a floating position onto monitor `m`.
  c.fx = clamp(c.fx, m.x, max(m.x, m.x + m.w - c.fw))
  c.fy = clamp(c.fy, m.y, max(m.y, m.y + m.h - c.fh))

proc manage*(w: Window, restarted = false) =
  if findClient(w) != nil or dockIndex(w) >= 0 or w == checkWin: return

  var gx, gy, gw, gh, gb = 0
  var ok = false
  withReply(xcb_get_geometry_reply(conn, xcb_get_geometry(conn, w), nil)):
    (gx, gy, gw, gh, gb) = (int(it.x), int(it.y), int(it.width), int(it.height), int(it.border_width))
    ok = true
  if not ok: return                       # window vanished

  let types = getProp32(w, atom(NetWmWindowType), XA_ATOM)
  if atom(NetWmWindowTypeDock) in types:
    manageDock(w)
    return

  let c = Client(win: w, x: gx, y: gy, w: gw, h: gh, bw: gb, dirty: true,
                 fx: gx, fy: gy, fw: gw, fh: gh)
  (c.instance, c.class) = readClass(w)
  updateProtocols(c)
  updateSizeHints(c)
  updateWmHints(c, false)

  let trans = getProp32(w, XA_WM_TRANSIENT_FOR, XA_WINDOW, 1)
  let parent = if trans.len > 0: findClient(trans[0]) else: nil
  if trans.len > 0: c.transientFor = trans[0]
  c.mon = if parent != nil: parent.mon else: selmon
  c.tags = if parent != nil: parent.tags else: c.mon.tagset and not ScratchTag
  if c.tags == 0: c.tags = c.mon.tagset
  c.floating = parent != nil or c.fixed or
    atom(NetWmWindowTypeDialog) in types or atom(NetWmWindowTypeUtility) in types or
    atom(NetWmWindowTypeSplash) in types or atom(NetWmWindowTypeToolbar) in types

  # Scheme rules: -> (floating tags center) or #f
  var center = false
  let rule = callScheme("%glasses-match-rules", toScm(c.class), toScm(c.instance), toScm(title(w)))
  if scm_is_pair(rule):
    # (floating tags center)
    if scm_is_true(scm_car(rule)): c.floating = true
    let t = uint32(toInt(scm_car(scm_cdr(rule))))
    if t != 0: c.tags = t
    center = scm_is_true(scm_car(scm_cdr(scm_cdr(rule))))

  if restarted:                       # keep the tags it had before the restart
    let saved = getProp32(w, atom(GlassesTags), XA_CARDINAL, 1)
    if saved.len > 0 and (saved[0] and (allTags() or ScratchTag)) != 0:
      c.tags = saved[0] and (allTags() or ScratchTag)

  if c.floating:
    let m = c.mon
    if center or (c.fx == 0 and c.fy == 0) or monitorAt(c.fx, c.fy) != m:
      let (px, py, pw, ph) = if parent != nil: (parent.x, parent.y, parent.w, parent.h)
                             else: (m.x, m.y, m.w, m.h)
      c.fx = px + (pw - c.fw) div 2
      c.fy = py + (ph - c.fh) div 2
    keepInside(c, m)

  c.fullscreen = atom(NetWmStateFullscreen) in getProp32(w, atom(NetWmState), XA_ATOM)

  var mask = EVENT_MASK_ENTER_WINDOW or EVENT_MASK_FOCUS_CHANGE or
             EVENT_MASK_PROPERTY_CHANGE or EVENT_MASK_STRUCTURE_NOTIFY
  discard xcb_change_window_attributes(conn, w, CW_EVENT_MASK, addr mask)
  setBorder(c, colNormal)

  if attachAsMaster: clients.insert(c, 0) else: clients.add(c)
  focusStack.insert(c, 0)
  updateClientList()
  setWmState(w, NormalState)
  publishDesktop(c)
  grabButtons(c, false)

  arrange()
  discard xcb_map_window(conn, w)
  if c.isVisible: focus(c)
  restack()
  runHook("manage", toScm(w))

proc unmanage*(c: Client, destroyed: bool) =
  clients.delete(clients.find(c))
  let i = focusStack.find(c)
  if i >= 0: focusStack.delete(i)
  if drag.c == c: endDrag()
  if not destroyed:
    discard xcb_ungrab_button(conn, XCB_GRAB_ANY, c.win, MOD_ANY)
    setWmState(c.win, WithdrawnState)
  updateClientList()
  if sel == c:
    sel = nil
    focus(nil)
  arrange()
  runHook("unmanage", toScm(c.win))

proc scanExisting*(restarted: bool) =
  var wins: seq[Window]
  withReply(xcb_query_tree_reply(conn, xcb_query_tree(conn, root), nil)):
    let kids = xcb_query_tree_children(it)
    for i in 0 ..< int(xcb_query_tree_children_length(it)): wins.add(kids[i])
  var normal, transient: seq[Window]
  for w in wins:
    var manageIt = false
    withReply(xcb_get_window_attributes_reply(conn, xcb_get_window_attributes(conn, w), nil)):
      let st = getProp32(w, atom(WmState), atom(WmState), 2)
      manageIt = it.override_redirect == 0 and
                 (it.map_state == MAP_STATE_VIEWABLE or (st.len > 0 and st[0] == IconicState))
    if manageIt:
      if getProp32(w, XA_WM_TRANSIENT_FOR, XA_WINDOW, 1).len > 0: transient.add(w)
      else: normal.add(w)
  for w in normal & transient: manage(w, restarted)

# ---------------------------------------------------------------------------
# Commands (called from Scheme)
# ---------------------------------------------------------------------------

proc visibleClients(): seq[Client] =
  for c in clients:
    if c.isVisible and c.mon == selmon: result.add(c)

proc focusStackDir*(dir: int) =
  let vis = visibleClients()
  if sel == nil or vis.len < 2: return
  let i = vis.find(sel)
  focus(vis[floorMod(i + dir, vis.len)])
  restack()

proc zoom*() =
  ## Swap the selected tiled client with the master (or the next one).
  if sel == nil or sel.floating: return
  var tiled: seq[Client]
  for c in clients:
    if c.mon == sel.mon and c.isVisible and not c.floating and not c.fullscreen: tiled.add(c)
  if tiled.len < 2: return
  let target = if sel == tiled[0]: tiled[1] else: sel
  clients.delete(clients.find(target))
  clients.insert(target, 0)
  focus(target)
  arrange()

proc killClient*() =
  if sel == nil: return
  if sel.canDelete:
    sendClientMessage(sel.win, atom(WmProtocols), [atom(WmDeleteWindow), XCB_CURRENT_TIME])
  else:
    discard xcb_kill_client(conn, sel.win)

proc view*(mask: uint32) =
  let m = mask and (allTags() or ScratchTag)
  if m == 0 or m == selmon.tagset: return
  selmon.prevTagset = selmon.tagset
  selmon.tagset = m
  focus(nil)
  arrange()
  updateDesktops()
  runHook("tags", toScm(selmon.num), toScm(selmon.tagset))

proc viewPrevious*() = view(selmon.prevTagset)

proc toggleView*(mask: uint32) =
  let m = selmon.tagset xor (mask and (allTags() or ScratchTag))
  if m != 0:
    selmon.prevTagset = selmon.tagset
    selmon.tagset = m
    focus(nil)
    arrange()
    updateDesktops()
    runHook("tags", toScm(selmon.num), toScm(selmon.tagset))

proc setTags(c: Client, mask: uint32) =
  let m = mask and (allTags() or ScratchTag)
  if c == nil or m == 0: return
  c.tags = m
  publishDesktop(c)
  focus(nil)
  arrange()

proc fitTags*() =
  ## Move windows and views off tags that no longer exist.
  let valid = allTags() or ScratchTag
  let last = 1'u32 shl (numTags - 1)
  proc fit(t: uint32): uint32 =
    if (t and valid) != 0: t and valid else: last
  for m in mons:
    (m.tagset, m.prevTagset) = (fit(m.tagset), fit(m.prevTagset))
  for c in clients: c.tags = fit(c.tags)
  updateDesktops()
  focus(nil)
  arrange()

proc tagClient*(mask: uint32) = setTags(sel, mask)

proc toggleTag*(mask: uint32) =
  if sel != nil: setTags(sel, sel.tags xor (mask and (allTags() or ScratchTag)))

proc toggleFloating*() =
  if sel == nil or sel.fullscreen: return
  sel.floating = not sel.floating or sel.fixed
  if sel.floating:   # start from where it is now
    (sel.fx, sel.fy, sel.fw, sel.fh) = (sel.x, sel.y, sel.w, sel.h)
  arrange()

proc toggleFullscreen*() =
  if sel != nil: setFullscreen(sel, not sel.fullscreen)

proc findClientBy*(class, instance: string): Client =
  for c in clients:
    if (class.len > 0 and c.class == class) or (instance.len > 0 and c.instance == instance):
      return c

proc focusClient*(c: Client) =
  if c == nil: return
  selmon = c.mon
  if not c.isVisible: view(c.tags)
  focus(c)
  restack()

proc focusUrgent*() =
  for c in focusStack:
    if c.urgent:
      focusClient(c)
      return

proc urgentTags*(m: Monitor): uint32 =
  for c in clients:
    if c.mon == m and c.urgent: result = result or c.tags

proc occupiedTags*(m: Monitor): uint32 =
  for c in clients:
    if c.mon == m: result = result or c.tags

proc windowInfo*(w: Window): (string, string, string) =
  let c = findClient(w)
  if c != nil: (c.class, c.instance, title(w)) else: ("", "", "")

proc relativeMonitor(dir: int): Monitor = mons[floorMod(selmon.num + dir, mons.len)]

proc sendToMonitor*(c: Client, m: Monitor, keepPosition = false, keepTags = false) =
  ## Move a client to another monitor; it takes that monitor's current tags.
  if c == nil or m == nil or c.mon == m: return
  let old = c.mon
  c.mon = m
  if not keepTags:
    c.tags = m.tagset and not ScratchTag
    if c.tags == 0: c.tags = m.tagset
  if c.floating and not keepPosition:   # same relative spot on the new monitor
    (c.fx, c.fy) = (m.x + c.fx - old.x, m.y + c.fy - old.y)
    keepInside(c, m)
  publishDesktop(c)

proc focusMonitor*(dir: int) =
  if mons.len < 2: return
  selmon = relativeMonitor(dir)
  focus(nil)
  restack()
  updateDesktops()

proc tagMonitor*(dir: int) =
  ## Send the focused window to the next/previous monitor.
  if sel == nil or mons.len < 2: return
  sendToMonitor(sel, relativeMonitor(dir))
  focus(nil)
  arrange()

proc clientToSelectedMonitor*(c: Client) =
  ## Used by the scratchpad: follow the user, keep the (hidden) tags.
  if c != nil and c.mon != selmon:
    sendToMonitor(c, selmon, keepTags = true)
    arrange()

proc applyAppearance*() =
  for c in clients:
    setBorder(c, borderColor(c, c == sel))
    c.dirty = true                    # re-configure with the new border
  arrange()

# ---------------------------------------------------------------------------
# Keys & buttons
# ---------------------------------------------------------------------------

proc updateNumlockMask() =
  numlockMask = 0
  let numlockCodes = xcb_key_symbols_get_keycode(keySyms, 0xff7f'u32)   # XK_Num_Lock
  if numlockCodes == nil: return
  withReply(xcb_get_modifier_mapping_reply(conn, xcb_get_modifier_mapping(conn), nil)):
    let per = int(it.keycodes_per_modifier)
    let codes = xcb_get_modifier_mapping_keycodes(it)
    for m in 0 ..< 8:
      for k in 0 ..< per:
        let code = codes[m * per + k]
        var j = 0
        while numlockCodes[j] != 0:
          if numlockCodes[j] == code: numlockMask = uint16(1 shl m)
          inc j
  c_free(numlockCodes)

proc lockVariants(): array[4, uint16] = [0'u16, MOD_LOCK, numlockMask, numlockMask or MOD_LOCK]

proc cleanMask(state: uint16): uint16 =
  state and not (numlockMask or MOD_LOCK) and
    (MOD_SHIFT or MOD_CONTROL or MOD_1 or MOD_2 or MOD_3 or MOD_4 or MOD_5)

proc grabKeys*() =
  discard xcb_ungrab_key(conn, XCB_GRAB_ANY, root, MOD_ANY)
  for b in bindings:
    let codes = xcb_key_symbols_get_keycode(keySyms, b.sym)
    if codes == nil: continue
    var i = 0
    while codes[i] != 0:
      # A symbol that needs Shift to be typed is also grabbed with Shift.
      let shifted = xcb_key_symbols_get_keysym(keySyms, codes[i], 0) != b.sym and
                    xcb_key_symbols_get_keysym(keySyms, codes[i], 1) == b.sym
      for extra in lockVariants():
        discard xcb_grab_key(conn, 1, root, b.mods or extra, codes[i], GRAB_MODE_ASYNC, GRAB_MODE_ASYNC)
        if shifted:
          discard xcb_grab_key(conn, 1, root, b.mods or extra or MOD_SHIFT, codes[i],
                               GRAB_MODE_ASYNC, GRAB_MODE_ASYNC)
      inc i
    c_free(codes)

proc grabMouse*() =
  discard xcb_ungrab_button(conn, XCB_GRAB_ANY, root, MOD_ANY)
  for button in [1'u8, 3'u8]:
    for extra in lockVariants():
      discard xcb_grab_button(conn, 0, root,
                              uint16(EVENT_MASK_BUTTON_PRESS or EVENT_MASK_BUTTON_RELEASE),
                              GRAB_MODE_ASYNC, GRAB_MODE_ASYNC, XCB_NONE, XCB_NONE,
                              button, mouseMod or extra)

proc addBinding*(mods: uint16, keyName: string, id: int): bool =
  let sym = xkb_keysym_from_name(keyName.cstring, 0)
  if sym == XCB_NO_SYMBOL:
    log("unknown key name: " & keyName)
    return false
  bindings.add(Binding(mods: mods, sym: sym, id: id))
  true

proc clearBindings*() = bindings.setLen(0)

# ---------------------------------------------------------------------------
# Monitors (RandR 1.5; the whole screen if unavailable)
# ---------------------------------------------------------------------------

proc updateMonitors*(): bool {.discardable.} =
  ## Re-read the monitor layout; true if it changed.
  var rects: seq[(int, int, int, int)]
  if randrEvent != 0:
    withReply(xcb_randr_get_monitors_reply(conn, xcb_randr_get_monitors(conn, root, 1), nil)):
      var iter = xcb_randr_get_monitors_monitors_iterator(it)
      while iter.rem > 0:
        let r = (int(iter.data.x), int(iter.data.y), int(iter.data.width), int(iter.data.height))
        if r[2] > 0 and r[3] > 0 and r notin rects: rects.add(r)   # mirrored outputs once
        xcb_randr_monitor_info_next(addr iter)
  # A monitor containing others is an umbrella (e.g. an ultrawide split
  # with --setmonitor while its output's own monitor remains): drop it.
  proc contains(a, b: (int, int, int, int)): bool =
    a != b and b[0] >= a[0] and b[1] >= a[1] and b[0] + b[2] <= a[0] + a[2] and b[1] + b[3] <= a[1] + a[3]
  var kept: seq[(int, int, int, int)]
  for r in rects:
    var umbrella = false
    for o in rects:
      if contains(r, o): umbrella = true
    if not umbrella: kept.add(r)
  rects = kept
  if rects.len == 0: rects.add((0, 0, sw, sh))
  rects.sort(proc (a, b: (int, int, int, int)): int = cmp((a[0], a[1]), (b[0], b[1])))

  var before: seq[(int, int, int, int)]
  for m in mons: before.add((m.x, m.y, m.w, m.h))
  if before == rects: return false
  result = true
  log("monitors: " & $rects)

  # Keep Monitor objects (and their tags) by position in the list.
  for i, r in rects:
    if i >= mons.len: mons.add(Monitor(tagset: 1, prevTagset: 1))
    mons[i].num = i
    (mons[i].x, mons[i].y, mons[i].w, mons[i].h) = r
  if mons.len > rects.len:
    let gone = mons[rects.len .. ^1]
    mons.setLen(rects.len)
    for c in clients:
      if c.mon in gone: c.mon = mons[0]
    if selmon in gone: selmon = nil
  if selmon == nil: selmon = mons[0]
  # A floating window whose middle is no longer on its monitor moves back.
  for c in clients:
    if c.floating and not (c.fx + c.fw div 2 >= c.mon.x and c.fx + c.fw div 2 < c.mon.x + c.mon.w and
                           c.fy + c.fh div 2 >= c.mon.y and c.fy + c.fh div 2 < c.mon.y + c.mon.h):
      keepInside(c, c.mon)
  lastStack = @[]

proc initRandr() =
  let ext = xcb_get_extension_data(conn, addr xcb_randr_id)
  if ext == nil or ext.present == 0: return
  withReply(xcb_randr_query_version_reply(conn, xcb_randr_query_version(conn, 1, 5), nil)):
    if it.major_version > 1'u32 or it.minor_version >= 5'u32:
      randrEvent = ext.first_event
      discard xcb_randr_select_input(conn, root, RANDR_NOTIFY_MASK_SCREEN_CHANGE or
                                     RANDR_NOTIFY_MASK_CRTC_CHANGE or RANDR_NOTIFY_MASK_OUTPUT_CHANGE)

# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

proc setup*(): bool =
  var screenNum: cint
  conn = xcb_connect(nil, addr screenNum)
  if xcb_connection_has_error(conn) != 0:
    log("cannot open X display")
    return false
  let scr = xcb_aux_get_screen(conn, screenNum)
  screen = scr
  root = scr.root
  sw = int(scr.width_in_pixels)
  sh = int(scr.height_in_pixels)

  # Only one client may select SubstructureRedirect: that's how we know
  # whether another WM is running.
  # Pointer motion over the bare root selects the monitor under it.
  var mask = EVENT_MASK_SUBSTRUCTURE_REDIRECT or EVENT_MASK_SUBSTRUCTURE_NOTIFY or
             EVENT_MASK_STRUCTURE_NOTIFY or EVENT_MASK_PROPERTY_CHANGE or EVENT_MASK_POINTER_MOTION
  let err = xcb_request_check(conn, xcb_change_window_attributes_checked(conn, root, CW_EVENT_MASK, addr mask))
  if err != nil:
    c_free(err)
    log("another window manager is already running")
    return false

  # Without a root cursor X shows its black "X" over the desktop and over
  # windows that don't set their own cursor.
  var ctx: ptr CursorContext
  if xcb_cursor_context_new(conn, scr, addr ctx) >= 0:
    var cursor = xcb_cursor_load_cursor(ctx, "left_ptr")
    discard xcb_change_window_attributes(conn, root, CW_CURSOR, addr cursor)
    xcb_cursor_context_free(ctx)

  var cookies: array[AtomName, InternAtomCookie]
  for a in AtomName:
    cookies[a] = xcb_intern_atom(conn, 0, uint16(len($a)), cstring($a))
  for a in AtomName:
    withReply(xcb_intern_atom_reply(conn, cookies[a], nil)):
      atoms[a] = it.atom

  initRandr()
  updateMonitors()
  statusText = getText(root, XA_WM_NAME)

  keySyms = xcb_key_symbols_alloc(conn)
  updateNumlockMask()

  # EWMH: a child window proves a compliant WM is alive.
  checkWin = xcb_generate_id(conn)
  discard xcb_create_window(conn, 0, checkWin, root, -1, -1, 1, 1, 0, WINDOW_CLASS_INPUT_ONLY, 0, 0, nil)
  setProp(checkWin, atom(NetSupportingWmCheck), XA_WINDOW, [checkWin])
  setStrProp(checkWin, atom(NetWmName), atom(Utf8String), "glasses")
  setProp(root, atom(NetSupportingWmCheck), XA_WINDOW, [checkWin])
  var supported: seq[uint32]
  for a in NetSupported .. NetWmStrutPartial: supported.add(atoms[a])
  setProp(root, atom(NetSupported), XA_ATOM, supported)
  discard xcb_delete_property(conn, root, atom(NetClientList))
  updateDesktops()
  setTransaction(false)
  true

proc cleanup*() =
  ## Leave every window visible and the server tidy (also before restart).
  for m in mons: m.tagset = allTags() or ScratchTag
  for c in clients:
    c.fullscreen = false
    c.floating = true                 # keep windows where they are
    (c.fx, c.fy, c.fw, c.fh) = (max(c.x, 0), max(c.y, 0), c.w, c.h)
  arrange()
  discard xcb_ungrab_key(conn, XCB_GRAB_ANY, root, MOD_ANY)
  discard xcb_ungrab_button(conn, XCB_GRAB_ANY, root, MOD_ANY)
  discard xcb_set_input_focus(conn, INPUT_FOCUS_POINTER_ROOT, root, XCB_CURRENT_TIME)
  discard xcb_delete_property(conn, root, atom(NetActiveWindow))
  discard xcb_delete_property(conn, root, atom(StreamTransaction))
  discard xcb_destroy_window(conn, checkWin)
  discard xcb_flush(conn)
  xcb_key_symbols_free(keySyms)
  xcb_disconnect(conn)

# ---------------------------------------------------------------------------
# Events
# ---------------------------------------------------------------------------

proc onMapRequest(e: ptr MapRequestEvent) =
  var override = false
  withReply(xcb_get_window_attributes_reply(conn, xcb_get_window_attributes(conn, e.window), nil)):
    override = it.override_redirect != 0
  if not override: manage(e.window)

proc onConfigureRequest(e: ptr ConfigureRequestEvent) =
  let c = findClient(e.window)
  if c == nil:
    # Not ours (yet): grant the request as asked.
    var vals: seq[uint32]
    let m = e.value_mask
    if (m and CONFIG_X) != 0: vals.add(cast[uint32](int32(e.x)))
    if (m and CONFIG_Y) != 0: vals.add(cast[uint32](int32(e.y)))
    if (m and CONFIG_WIDTH) != 0: vals.add(uint32(e.width))
    if (m and CONFIG_HEIGHT) != 0: vals.add(uint32(e.height))
    if (m and CONFIG_BORDER_WIDTH) != 0: vals.add(uint32(e.border_width))
    if (m and CONFIG_SIBLING) != 0: vals.add(e.sibling)
    if (m and CONFIG_STACK_MODE) != 0: vals.add(uint32(e.stack_mode))
    if vals.len > 0: configureWin(e.window, m, vals)
  elif c.floating and not c.fullscreen and c.isVisible:
    if (e.value_mask and CONFIG_X) != 0: c.fx = int(e.x)
    if (e.value_mask and CONFIG_Y) != 0: c.fy = int(e.y)
    if (e.value_mask and CONFIG_WIDTH) != 0: c.fw = int(e.width)
    if (e.value_mask and CONFIG_HEIGHT) != 0: c.fh = int(e.height)
    applySizeHints(c, c.fw, c.fh)
    resize(c, c.fx, c.fy, c.fw, c.fh, borderWidth)
    sendConfigureNotify(c)
  else:
    sendConfigureNotify(c)           # tiled: the layout decides

proc onUnmapNotify(e: ptr UnmapNotifyEvent) =
  let i = dockIndex(e.window)
  if i >= 0:
    docks.delete(i)
    lastStack = @[]
    arrange()
    return
  let c = findClient(e.window)
  if c != nil: unmanage(c, destroyed = false)

proc onDestroyNotify(e: ptr DestroyNotifyEvent) =
  let i = dockIndex(e.window)
  if i >= 0:
    docks.delete(i)
    arrange()
    return
  let c = findClient(e.window)
  if c != nil: unmanage(c, destroyed = true)

proc onPropertyNotify(e: ptr PropertyNotifyEvent) =
  if e.window == root:
    if e.atom == XA_WM_NAME:            # dwm convention: xsetroot -name "status"
      statusText = getText(root, XA_WM_NAME)
      barDirty = true
    return
  let i = dockIndex(e.window)
  if i >= 0:
    if e.atom == atom(NetWmStrutPartial) or e.atom == atom(NetWmStrut):
      docks[i].strut = readStrut(e.window)
      arrange()
    return
  let c = findClient(e.window)
  if c == nil: return
  if e.atom == XA_WM_NORMAL_HINTS: updateSizeHints(c)
  elif e.atom == XA_WM_HINTS: updateWmHints(c, c == sel)
  elif e.atom == XA_WM_NAME or e.atom == atom(NetWmName):
    if c == sel: barDirty = true
    runHook("title", toScm(c.win))
  elif e.atom == atom(WmProtocols): updateProtocols(c)

proc onClientMessage(e: ptr ClientMessageEvent) =
  let d = e.data.data32
  if e.`type` == atom(NetCurrentDesktop):
    if int(d[0]) < numTags: view(1'u32 shl d[0])
    return
  let c = findClient(e.window)
  if c == nil: return
  if e.`type` == atom(NetWmState):
    if d[1] == atom(NetWmStateFullscreen) or d[2] == atom(NetWmStateFullscreen):
      # 0 = remove, 1 = add, 2 = toggle
      setFullscreen(c, d[0] == 1 or (d[0] == 2 and not c.fullscreen))
    if (d[1] == atom(NetWmStateDemandsAttention) or d[2] == atom(NetWmStateDemandsAttention)) and c != sel:
      let on = d[0] == 1 or (d[0] == 2 and not c.urgent)
      setUrgent(c, on)
      setBorder(c, borderColor(c, false))
  elif e.`type` == atom(NetWmDesktop):   # a pager moves the window
    if d[0] == AllDesktops: setTags(c, allTags())
    elif d[0] < uint32(numTags): setTags(c, 1'u32 shl d[0])
  elif e.`type` == atom(NetActiveWindow):
    focusClient(c)
  elif e.`type` == atom(NetCloseWindow):
    let prev = sel
    sel = c
    killClient()
    sel = prev

proc onEnterNotify(e: ptr EnterNotifyEvent, sequence: uint32) =
  if not focusFollowsMouse or drag.active: return
  if e.mode != NOTIFY_MODE_NORMAL or e.detail == NOTIFY_DETAIL_INFERIOR: return
  if cast[int32](sequence - enterIgnoreSeq) <= 0: return   # caused by our own arrange
  let c = findClient(e.event)
  if c != nil and c != sel: focus(c, raiseIt = false)

proc onFocusIn(e: ptr FocusInEvent) =
  # Some clients grab focus on their own; give it back to the selection.
  if sel != nil and e.event != sel.win:
    discard xcb_set_input_focus(conn, INPUT_FOCUS_POINTER_ROOT, sel.win, XCB_CURRENT_TIME)

proc onKeyPress(e: ptr KeyPressEvent) =
  let sym = xcb_key_symbols_get_keysym(keySyms, e.detail, 0)
  let mods = cleanMask(e.state)
  for b in bindings:
    if b.sym == sym and b.mods == mods:
      discard callScheme("%glasses-run-binding", toScm(b.id))
      return
  # Otherwise match the shifted symbol ("Super+question"): Shift was needed
  # to type it, so the binding may name it or not.
  if (mods and MOD_SHIFT) == 0: return
  let shifted = xcb_key_symbols_get_keysym(keySyms, e.detail, 1)
  if shifted == sym or shifted == XCB_NO_SYMBOL: return
  for b in bindings:
    if b.sym == shifted and (b.mods or MOD_SHIFT) == mods:
      discard callScheme("%glasses-run-binding", toScm(b.id))
      return

proc onButtonPress(e: ptr ButtonPressEvent) =
  if e.event == root:
    # Mod+drag: button 1 moves, button 3 resizes. The window becomes floating.
    let c = findClient(e.child)
    if c == nil or c.fullscreen: return
    focus(c)
    if not c.floating:
      c.floating = true
      (c.fx, c.fy, c.fw, c.fh) = (c.x, c.y, c.w, c.h)
      arrange()
    restack()
    let grab = xcb_grab_pointer_reply(conn, xcb_grab_pointer(conn, 0, root,
      uint16(EVENT_MASK_BUTTON_RELEASE or EVENT_MASK_POINTER_MOTION),
      GRAB_MODE_ASYNC, GRAB_MODE_ASYNC, XCB_NONE, XCB_NONE, XCB_CURRENT_TIME), nil)
    if grab == nil: return
    let ok = grab.status == GRAB_STATUS_SUCCESS
    c_free(grab)
    if ok:
      drag = Drag(active: true, resize: e.detail == 3, c: c, px: int(e.root_x), py: int(e.root_y),
                  ox: c.fx, oy: c.fy, ow: c.fw, oh: c.fh)
  else:
    # Click-to-focus on an unfocused client, then let the click through.
    let c = findClient(e.event)
    if c != nil:
      focus(c)
      restack()
    discard xcb_allow_events(conn, ALLOW_REPLAY_POINTER, e.time)

proc onMotionNotify(e: ptr MotionNotifyEvent) =
  if not drag.active:
    # Pointer over the bare root (no window under it): follow it to its monitor.
    if focusFollowsMouse:
      let m = monitorAt(int(e.root_x), int(e.root_y))
      if m != selmon:
        selmon = m
        focus(nil)
        updateDesktops()
    return
  let c = drag.c
  let dx = int(e.root_x) - drag.px
  let dy = int(e.root_y) - drag.py
  if drag.resize:
    var w = drag.ow + dx
    var h = drag.oh + dy
    applySizeHints(c, w, h)
    (c.fw, c.fh) = (w, h)
  else:
    (c.fx, c.fy) = (drag.ox + dx, drag.oy + dy)
  resize(c, c.fx, c.fy, c.fw, c.fh, borderWidth)

proc onButtonRelease(e: ptr ButtonPressEvent) =
  if drag.active:
    drag.active = false
    discard xcb_ungrab_pointer(conn, e.time)
    # Dropped on another monitor: it belongs there now.
    let c = drag.c
    let m = monitorAt(c.fx + c.fw div 2, c.fy + c.fh div 2)
    if m != c.mon:
      sendToMonitor(c, m, keepPosition = true)
      selmon = m
      arrange()
    ignoreEnterEvents()

proc onConfigureNotify(e: ptr ConfigureNotifyEvent) =
  # Monitor changes (also --setmonitor) arrive as a root ConfigureNotify.
  if e.window == root:
    (sw, sh) = (int(e.width), int(e.height))
    if updateMonitors(): arrange()

proc onMappingNotify(e: ptr MappingNotifyEvent) =
  discard xcb_refresh_keyboard_mapping(keySyms, e)
  if e.request == MAPPING_KEYBOARD:
    updateNumlockMask()
    grabKeys()

proc handleEvent*(ev: ptr GenericEvent) =
  let typ = ev.response_type and 0x7f
  if (typ == EXPOSE or typ == BUTTON_PRESS) and barEventHook != nil and barEventHook(ev): return
  case typ
  of 0:
    let e = cast[ptr GenericError](ev)
    # BadWindow races (window gone before we got to it) are expected.
    if e.error_code != 3:
      log("X error " & $e.error_code & " (request " & $e.major_code & "." & $e.minor_code &
          ", resource 0x" & toHex(e.resource_id) & ")")
  of MAP_REQUEST: onMapRequest(cast[ptr MapRequestEvent](ev))
  of CONFIGURE_REQUEST: onConfigureRequest(cast[ptr ConfigureRequestEvent](ev))
  of CONFIGURE_NOTIFY: onConfigureNotify(cast[ptr ConfigureNotifyEvent](ev))
  of UNMAP_NOTIFY: onUnmapNotify(cast[ptr UnmapNotifyEvent](ev))
  of DESTROY_NOTIFY: onDestroyNotify(cast[ptr DestroyNotifyEvent](ev))
  of PROPERTY_NOTIFY: onPropertyNotify(cast[ptr PropertyNotifyEvent](ev))
  of CLIENT_MESSAGE: onClientMessage(cast[ptr ClientMessageEvent](ev))
  of ENTER_NOTIFY: onEnterNotify(cast[ptr EnterNotifyEvent](ev), ev.full_sequence)
  of FOCUS_IN: onFocusIn(cast[ptr FocusInEvent](ev))
  of KEY_PRESS: onKeyPress(cast[ptr KeyPressEvent](ev))
  of BUTTON_PRESS: onButtonPress(cast[ptr ButtonPressEvent](ev))
  of BUTTON_RELEASE: onButtonRelease(cast[ptr ButtonPressEvent](ev))
  of MOTION_NOTIFY: onMotionNotify(cast[ptr MotionNotifyEvent](ev))
  of MAPPING_NOTIFY: onMappingNotify(cast[ptr MappingNotifyEvent](ev))
  else:
    if randrEvent != 0 and (typ == randrEvent + RANDR_SCREEN_CHANGE_NOTIFY or typ == randrEvent + RANDR_NOTIFY):
      if updateMonitors(): arrange()
