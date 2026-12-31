# Scheme primitives: the vocabulary config.scm uses to drive the WM.
# Friendlier wrappers (bind-key, layouts, rules…) live in scm/glasses.scm.
#
# SPDX-License-Identifier: GPL-3.0-or-later

import std/posix
import xcb, guile, wm, bar

var POSIX_SPAWN_SETSID {.importc, header: "<spawn.h>".}: cint
var environ {.importc, header: "<unistd.h>".}: cstringArray

proc spawnShell*(cmd: string) =
  ## Run `cmd` via /bin/sh in its own session. SIGCHLD is ignored, so the
  ## kernel reaps children; the X connection is close-on-exec.
  var attr: Tposix_spawnattr
  var actions: Tposix_spawn_file_actions
  discard posix_spawn_file_actions_init(actions)
  discard posix_spawnattr_init(attr)
  # Nim ignores SIGPIPE and glasses ignores SIGCHLD; programs must not.
  var defaults: Sigset
  discard sigemptyset(defaults)
  for s in [SIGPIPE, SIGCHLD]: discard sigaddset(defaults, s)
  discard posix_spawnattr_setsigdefault(attr, defaults)
  discard posix_spawnattr_setflags(attr, POSIX_SPAWN_SETSID or POSIX_SPAWN_SETSIGDEF)
  var argv = allocCStringArray(["sh", "-c", cmd])
  var pid: Pid
  if posix_spawn(pid, "/bin/sh", actions, attr, argv, environ) != 0:
    log("failed to spawn: " & cmd)
  deallocCStringArray(argv)
  discard posix_spawnattr_destroy(attr)
  discard posix_spawn_file_actions_destroy(actions)

# Every primitive returns SCM_UNSPECIFIED unless it has a useful value, and
# finishes by flushing so effects are immediate.

template prim(body: untyped): SCM =
  body
  discard xcb_flush(conn)
  SCM_UNSPECIFIED

proc pSpawn(cmd: SCM): SCM {.cdecl.} = prim: spawnShell(toStr(cmd))
proc pFocusStack(dir: SCM): SCM {.cdecl.} = prim: focusStackDir(toInt(dir, 1))
proc pZoom(): SCM {.cdecl.} = prim: zoom()
proc pKillClient(): SCM {.cdecl.} = prim: killClient()
proc pView(mask: SCM): SCM {.cdecl.} = prim: view(toU32(mask))
proc pViewPrevious(): SCM {.cdecl.} = prim: viewPrevious()
proc pToggleView(mask: SCM): SCM {.cdecl.} = prim: toggleView(toU32(mask))
proc pTag(mask: SCM): SCM {.cdecl.} = prim: tagClient(toU32(mask))
proc pToggleTag(mask: SCM): SCM {.cdecl.} = prim: toggleTag(toU32(mask))
proc pToggleFloating(): SCM {.cdecl.} = prim: toggleFloating()
proc pToggleFullscreen(): SCM {.cdecl.} = prim: toggleFullscreen()
proc pArrange(): SCM {.cdecl.} = prim: arrange()
proc pQuit(): SCM {.cdecl.} = prim: running = false

proc pRestart(): SCM {.cdecl.} = prim:
  restartRequested = true
  running = false

proc pCurrentTags(): SCM {.cdecl.} = toScm(selmon.tagset)
proc pMonitorCount(): SCM {.cdecl.} = toScm(mons.len)
proc pCurrentMonitor(): SCM {.cdecl.} = toScm(selmon.num)
proc pMonitorGeometry(): SCM {.cdecl.} =
  list([toScm(selmon.x), toScm(selmon.y), toScm(selmon.w), toScm(selmon.h)])
proc pFocusMonitor(dir: SCM): SCM {.cdecl.} = prim: focusMonitor(toInt(dir, 1))
proc pTagMonitor(dir: SCM): SCM {.cdecl.} = prim: tagMonitor(toInt(dir, 1))
proc pClientToSelmon(win: SCM): SCM {.cdecl.} = prim: clientToSelectedMonitor(findClient(toU32(win)))
proc pTagCount(): SCM {.cdecl.} = toScm(numTags)
proc pScreenSize(): SCM {.cdecl.} = scm_cons(toScm(sw), toScm(sh))

proc pSetTagCount(n: SCM): SCM {.cdecl.} = prim:
  numTags = clamp(toInt(n, numTags), 1, 29)
  updateDesktops()

proc pFitTags(): SCM {.cdecl.} = prim: fitTags()

proc pSetAppearance(bw, focused, normal, urgent: SCM): SCM {.cdecl.} = prim:
  borderWidth = max(0, toInt(bw, borderWidth))
  colFocused = toU32(focused, colFocused)
  colNormal = toU32(normal, colNormal)
  colUrgent = toU32(urgent, colUrgent)
  applyAppearance()

proc pSetFocusFollowsMouse(on: SCM): SCM {.cdecl.} = prim: focusFollowsMouse = scm_is_true(on)
proc pSetAttachAsMaster(on: SCM): SCM {.cdecl.} = prim: attachAsMaster = scm_is_true(on)

proc pSetMouseModifier(mods: SCM): SCM {.cdecl.} = prim:
  mouseMod = uint16(toInt(mods, int(mouseMod)))
  grabMouse()

proc pGrabKey(mods, key, id: SCM): SCM {.cdecl.} =
  toScm(addBinding(uint16(toInt(mods)), toStr(key), toInt(id)))

proc pClearKeys(): SCM {.cdecl.} = prim: clearBindings()
proc pRegrabKeys(): SCM {.cdecl.} = prim: grabKeys()

proc pFindClient(class, instance: SCM): SCM {.cdecl.} =
  let c = findClientBy(toStr(class), toStr(instance))
  if c == nil: SCM_BOOL_F else: toScm(c.win)

proc pFocusWindow(win: SCM): SCM {.cdecl.} = prim: focusClient(findClient(toU32(win)))

proc pFocusedClass(): SCM {.cdecl.} =
  if sel == nil: SCM_BOOL_F else: toScm(sel.class)

proc pFocusUrgent(): SCM {.cdecl.} = prim: focusUrgent()
proc pFocusedWindow(): SCM {.cdecl.} =
  if sel == nil: SCM_BOOL_F else: toScm(sel.win)
proc pWindowInfo(win: SCM): SCM {.cdecl.} =
  ## (class instance title) of a managed window, or #f.
  let w = toU32(win)
  if findClient(w) == nil: return SCM_BOOL_F
  let (cls, inst, ttl) = windowInfo(w)
  list([toScm(cls), toScm(inst), toScm(ttl)])

proc pSetBar(enabled, top, font, bg, fg, selBg, selFg, urgentBg: SCM): SCM {.cdecl.} = prim:
  barEnabled = scm_is_true(enabled)
  barTop = scm_is_true(top)
  fontName = toStr(font, fontName)
  colBg = toU32(bg, colBg)
  colFg = toU32(fg, colFg)
  colSelBg = toU32(selBg, colSelBg)
  colSelFg = toU32(selFg, colSelFg)
  colUrgentBg = toU32(urgentBg, colUrgentBg)
  updateBars()

proc pToggleBar(): SCM {.cdecl.} = prim:
  barEnabled = not barEnabled
  updateBars()

proc pSetStatus(text: SCM): SCM {.cdecl.} = prim:
  statusText = toStr(text)
  barDirty = true

proc pSetTagNames(names: SCM): SCM {.cdecl.} = prim:
  tagNames.setLen(0)
  for n in names: tagNames.add(toStr(n))
  updateDesktops()                    # external bars read _NET_DESKTOP_NAMES
  barDirty = true

proc pLog(msg: SCM): SCM {.cdecl.} = prim: log(toStr(msg))

proc registerPrimitives*() =
  defineGsubr("spawn", 1, 0, pSpawn)
  defineGsubr("focus-stack", 1, 0, pFocusStack)
  defineGsubr("zoom", 0, 0, pZoom)
  defineGsubr("kill-client", 0, 0, pKillClient)
  defineGsubr("view", 1, 0, pView)
  defineGsubr("view-previous", 0, 0, pViewPrevious)
  defineGsubr("toggle-view", 1, 0, pToggleView)
  defineGsubr("tag", 1, 0, pTag)
  defineGsubr("toggle-tag", 1, 0, pToggleTag)
  defineGsubr("toggle-floating", 0, 0, pToggleFloating)
  defineGsubr("toggle-fullscreen", 0, 0, pToggleFullscreen)
  defineGsubr("arrange!", 0, 0, pArrange)
  defineGsubr("quit", 0, 0, pQuit)
  defineGsubr("restart", 0, 0, pRestart)
  defineGsubr("current-tags", 0, 0, pCurrentTags)
  defineGsubr("tag-count", 0, 0, pTagCount)
  defineGsubr("screen-size", 0, 0, pScreenSize)
  defineGsubr("monitor-count", 0, 0, pMonitorCount)
  defineGsubr("current-monitor", 0, 0, pCurrentMonitor)
  defineGsubr("monitor-geometry", 0, 0, pMonitorGeometry)
  defineGsubr("focus-monitor", 1, 0, pFocusMonitor)
  defineGsubr("tag-monitor", 1, 0, pTagMonitor)
  defineGsubr("%client-to-current-monitor", 1, 0, pClientToSelmon)
  defineGsubr("%set-tag-count!", 1, 0, pSetTagCount)
  defineGsubr("%fit-tags", 0, 0, pFitTags)
  defineGsubr("%set-appearance!", 4, 0, pSetAppearance)
  defineGsubr("focus-urgent", 0, 0, pFocusUrgent)
  defineGsubr("focused-window", 0, 0, pFocusedWindow)
  defineGsubr("window-info", 1, 0, pWindowInfo)
  defineGsubr("set-focus-follows-mouse!", 1, 0, pSetFocusFollowsMouse)
  defineGsubr("set-attach-as-master!", 1, 0, pSetAttachAsMaster)
  defineGsubr("%set-mouse-modifier!", 1, 0, pSetMouseModifier)
  defineGsubr("%grab-key", 3, 0, pGrabKey)
  defineGsubr("%clear-keys", 0, 0, pClearKeys)
  defineGsubr("%regrab-keys", 0, 0, pRegrabKeys)
  defineGsubr("find-client", 2, 0, pFindClient)
  defineGsubr("focus-window", 1, 0, pFocusWindow)
  defineGsubr("focused-class", 0, 0, pFocusedClass)
  defineGsubr("glasses-log", 1, 0, pLog)
  defineGsubr("%set-bar!", 8, 0, pSetBar)
  defineGsubr("toggle-bar", 0, 0, pToggleBar)
  defineGsubr("set-status!", 1, 0, pSetStatus)
  defineGsubr("set-tag-names!", 1, 0, pSetTagNames)
