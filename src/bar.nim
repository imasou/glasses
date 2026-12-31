# Built-in dwm-style bar, one per monitor:
#
#   [tags] [layout] [focused window title ........] [status]
#
# Drawn with cairo + pango into a pixmap, then copied to the window (no
# flicker). Redrawn only when something it shows changed (`barDirty`).
# Status text comes from the root window name (`xsetroot -name`, as in dwm)
# or `(set-status! "...")`.
#
# SPDX-License-Identifier: GPL-3.0-or-later

import xcb, guile, wm

# --------------------------------------------------------------- bindings

const
  cairoh = "<cairo/cairo-xcb.h>"
  pangoh = "<pango/pangocairo.h>"
  PANGO_SCALE = 1024
  PANGO_ELLIPSIZE_END = 3.cint

type
  CairoSurface {.importc: "cairo_surface_t", header: cairoh, incompleteStruct.} = object
  Cairo {.importc: "cairo_t", header: cairoh, incompleteStruct.} = object
  PangoLayout {.importc: "PangoLayout", header: pangoh, incompleteStruct.} = object
  PangoFontDescription {.importc: "PangoFontDescription", header: pangoh, incompleteStruct.} = object

{.push importc, header: cairoh.}
proc cairo_xcb_surface_create(c: ptr Connection, drawable: uint32, visual: ptr VisualType,
                              width, height: cint): ptr CairoSurface
proc cairo_surface_destroy(s: ptr CairoSurface)
proc cairo_surface_flush(s: ptr CairoSurface)
proc cairo_create(s: ptr CairoSurface): ptr Cairo
proc cairo_destroy(cr: ptr Cairo)
proc cairo_set_source_rgb(cr: ptr Cairo, r, g, b: cdouble)
proc cairo_rectangle(cr: ptr Cairo, x, y, w, h: cdouble)
proc cairo_fill(cr: ptr Cairo)
proc cairo_move_to(cr: ptr Cairo, x, y: cdouble)
{.pop.}
{.push importc, header: pangoh.}
proc pango_cairo_create_layout(cr: ptr Cairo): ptr PangoLayout
proc pango_cairo_show_layout(cr: ptr Cairo, layout: ptr PangoLayout)
proc pango_layout_set_text(layout: ptr PangoLayout, text: cstring, len: cint)
proc pango_layout_set_font_description(layout: ptr PangoLayout, desc: ptr PangoFontDescription)
proc pango_layout_get_pixel_size(layout: ptr PangoLayout, w, h: ptr cint)
proc pango_layout_set_width(layout: ptr PangoLayout, width: cint)
proc pango_layout_set_ellipsize(layout: ptr PangoLayout, mode: cint)
proc pango_font_description_from_string(s: cstring): ptr PangoFontDescription
proc pango_font_description_free(d: ptr PangoFontDescription)
proc g_object_unref(o: pointer) {.header: "<glib-object.h>".}
{.pop.}

# ----------------------------------------------------------------- state

type
  Bar = object
    win, pixmap: Window
    x, y, w: int
    tagEnds: seq[int]                 # right edge of each tag label
    layoutEnd: int

var
  bars: seq[Bar]                      # one per monitor, same order as `mons`
  gc: uint32
  font: ptr PangoFontDescription
  fontName*: string                   # set, with the colours, by set-bar!
  colBg*, colFg*, colSelBg*, colSelFg*, colUrgentBg*: uint32
  padding = 6

proc rgb(cr: ptr Cairo, c: uint32) =
  cairo_set_source_rgb(cr, float((c shr 16) and 0xff) / 255, float((c shr 8) and 0xff) / 255,
                       float(c and 0xff) / 255)

proc textSize(cr: ptr Cairo, s: string): (int, int) =
  let layout = pango_cairo_create_layout(cr)
  pango_layout_set_font_description(layout, font)
  pango_layout_set_text(layout, s.cstring, cint(s.len))
  var w, h: cint
  pango_layout_get_pixel_size(layout, addr w, addr h)
  g_object_unref(layout)
  (int(w), int(h))

proc measureHeight(): int =
  ## Bar height from the font: text height plus a little padding.
  let pm = xcb_generate_id(conn)
  discard xcb_create_pixmap(conn, screen.root_depth, pm, root, 1, 1)
  let surf = cairo_xcb_surface_create(conn, pm, xcb_aux_find_visual_by_id(screen, screen.root_visual), 1, 1)
  let cr = cairo_create(surf)
  result = textSize(cr, "Ag")[1] + 6
  cairo_destroy(cr)
  cairo_surface_destroy(surf)
  discard xcb_free_pixmap(conn, pm)

# --------------------------------------------------------- create/destroy

proc destroyBar(b: Bar) =
  discard xcb_destroy_window(conn, b.win)
  discard xcb_free_pixmap(conn, b.pixmap)

proc createBar(m: Monitor): Bar =
  result = Bar(win: xcb_generate_id(conn), pixmap: xcb_generate_id(conn),
               x: m.x, y: (if barTop: m.y else: m.y + m.h - barHeight), w: m.w)
  # Values in bit order: back pixel, override redirect, event mask.
  var vals = [colBg, 1'u32, EVENT_MASK_EXPOSURE or EVENT_MASK_BUTTON_PRESS]
  discard xcb_create_window(conn, screen.root_depth, result.win, root, int16(result.x), int16(result.y),
                            uint16(result.w), uint16(barHeight), 0, WINDOW_CLASS_INPUT_OUTPUT,
                            screen.root_visual, CW_BACK_PIXEL or CW_OVERRIDE_REDIRECT or CW_EVENT_MASK,
                            addr vals[0])
  let cls = "glasses-bar\0glasses-bar\0"
  discard xcb_change_property(conn, PROP_MODE_REPLACE, result.win, XA_WM_CLASS, XA_STRING, 8,
                              uint32(cls.len), cls.cstring)
  discard xcb_create_pixmap(conn, screen.root_depth, result.pixmap, result.win, uint16(result.w),
                            uint16(barHeight))
  discard xcb_map_window(conn, result.win)

proc updateBars*() =
  ## (Re)create bars to match the monitors and settings.
  for b in bars: destroyBar(b)
  bars.setLen(0)
  barWindows.setLen(0)
  if font != nil: pango_font_description_free(font)
  font = pango_font_description_from_string(fontName.cstring)
  if gc == 0:
    gc = xcb_generate_id(conn)
    var noExposures = 0'u32
    discard xcb_create_gc(conn, gc, root, 1'u32 shl 16, addr noExposures)   # GC_GRAPHICS_EXPOSURES
  barHeight = if barEnabled: measureHeight() else: 0
  if barEnabled:
    for m in mons:
      bars.add(createBar(m))
      barWindows.add(bars[^1].win)
  barDirty = true
  arrange()

# ------------------------------------------------------------------- draw

proc monitorTitle(m: Monitor): string =
  if sel != nil and sel.mon == m:
    let (_, _, t) = windowInfo(sel.win)
    return t

proc drawBar(i: int) =
  let m = mons[i]
  var b = bars[i]
  let h = barHeight
  let surf = cairo_xcb_surface_create(conn, b.pixmap, xcb_aux_find_visual_by_id(screen, screen.root_visual),
                                      cint(b.w), cint(h))
  let cr = cairo_create(surf)
  let layout = pango_cairo_create_layout(cr)
  pango_layout_set_font_description(layout, font)

  proc text(x, w: int, s: string, fg, bg: uint32, ellipsize = false) =
    rgb(cr, bg)
    cairo_rectangle(cr, float(x), 0, float(w), float(h))
    cairo_fill(cr)
    pango_layout_set_width(layout, if ellipsize: cint((w - 2 * padding) * PANGO_SCALE) else: -1)
    pango_layout_set_ellipsize(layout, if ellipsize: PANGO_ELLIPSIZE_END else: 0)
    pango_layout_set_text(layout, s.cstring, cint(s.len))
    var tw, th: cint
    pango_layout_get_pixel_size(layout, addr tw, addr th)
    rgb(cr, fg)
    cairo_move_to(cr, float(x + padding), float((h - int(th)) div 2))
    pango_cairo_show_layout(cr, layout)

  proc width(s: string): int =
    pango_layout_set_width(layout, -1)
    pango_layout_set_text(layout, s.cstring, cint(s.len))
    var tw, th: cint
    pango_layout_get_pixel_size(layout, addr tw, addr th)
    int(tw) + 2 * padding

  # Tags: selected = highlighted, urgent = red, occupied = small square.
  let occupied = occupiedTags(m)
  let urgent = urgentTags(m)
  var x = 0
  b.tagEnds.setLen(0)
  for t in 0 ..< numTags:
    let name = tagName(t)
    let bit = 1'u32 shl t
    let w = width(name)
    let (fg, bg) = if (urgent and bit) != 0: (colSelFg, colUrgentBg)
                   elif (m.tagset and bit) != 0: (colSelFg, colSelBg)
                   else: (colFg, colBg)
    text(x, w, name, fg, bg)
    if (occupied and bit) != 0:
      rgb(cr, fg)
      cairo_rectangle(cr, float(x + 2), 2, 4, 4)
      cairo_fill(cr)
    x += w
    b.tagEnds.add(x)

  let symbol = toStr(callScheme("%glasses-layout-symbol", toScm(m.num), toScm(m.tagset)), "?")
  let lw = width(symbol)
  text(x, lw, symbol, colFg, colBg)
  x += lw
  b.layoutEnd = x

  # Status on the selected monitor (as dwm), title in between.
  let status = if m == selmon: statusText else: ""
  let sw = if status.len > 0: min(width(status), b.w div 2) else: 0
  let title = monitorTitle(m)
  let focusedHere = m == selmon and title.len > 0
  text(x, max(0, b.w - x - sw), title, (if focusedHere: colSelFg else: colFg),
       (if focusedHere: colSelBg else: colBg), ellipsize = true)
  if sw > 0: text(b.w - sw, sw, status, colFg, colBg, ellipsize = true)

  g_object_unref(layout)
  cairo_destroy(cr)
  cairo_surface_flush(surf)
  cairo_surface_destroy(surf)
  discard xcb_copy_area(conn, b.pixmap, b.win, gc, 0, 0, 0, 0, uint16(b.w), uint16(h))
  bars[i] = b

proc drawBars*(): bool =
  ## Redraw if needed; true if it did.
  if not barDirty: return false
  barDirty = false
  if bars.len != mons.len and barEnabled:
    updateBars()                      # monitors changed
  for i in 0 ..< min(bars.len, mons.len):
    let m = mons[i]
    let y = if barTop: m.y else: m.y + m.h - barHeight
    if (bars[i].x, bars[i].y, bars[i].w) != (m.x, y, m.w):
      updateBars()
      break
  for i in 0 ..< min(bars.len, mons.len): drawBar(i)
  true

# ----------------------------------------------------------------- events

proc onBarEvent(ev: ptr GenericEvent): bool =
  let typ = ev.response_type and 0x7f
  if typ == EXPOSE:
    let e = cast[ptr ExposeEvent](ev)
    for b in bars:
      if b.win == e.window:
        if e.count == 0: barDirty = true
        return true
  elif typ == BUTTON_PRESS:
    let e = cast[ptr ButtonPressEvent](ev)
    for i, b in bars:
      if b.win != e.event: continue
      selmon = mons[i]
      let x = int(e.event_x)
      for t, endX in b.tagEnds:
        if x < endX:
          let mask = 1'u32 shl t
          case e.detail
          of 1: view(mask)            # left: view the tag
          of 3: toggleView(mask)      # right: add/remove it from the view
          else: discard
          return true
      if x < b.layoutEnd and e.detail == 1:
        discard callScheme("cycle-layout!")
      barDirty = true
      return true
  false

proc initBar*() = barEventHook = onBarEvent
