# glasses — a dwm-like window manager for the stream compositor.
#
# Nim owns the X11 mechanism; embedded Guile owns policy (scm/glasses.scm
# plus the user's config.scm). One process, one thread. External scripts
# talk to it through `glasses -e EXPR` (see ipc.nim).
#
# SPDX-License-Identifier: GPL-3.0-or-later

import std/[os, posix]
import xcb, guile, wm, api, ipc, bar

const Version = "0.2.0"

proc onSignal(sig: cint) {.noconv.} = running = false

proc dataDir(): string =
  ## Where glasses.scm lives: $GLASSES_DATA_DIR, next to the binary (source
  ## tree), or the installed share directory.
  let exeDir = getAppDir()
  for d in [getEnv("GLASSES_DATA_DIR"), exeDir / "scm", exeDir / ".." / "share" / "glasses"]:
    if d.len > 0 and fileExists(d / "glasses.scm"): return d
  ""

proc userConfig(override: string): string =
  if override.len > 0: return override
  var base = getEnv("XDG_CONFIG_HOME")
  if not base.isAbsolute: base = getHomeDir() / ".config"  # unset, empty or invalid
  base / "glasses" / "config.scm"

proc usage() =
  stderr.writeLine """usage: glasses [-c config.scm] [-e EXPR] [-v] [-h]
  -c FILE   use FILE instead of $XDG_CONFIG_HOME/glasses/config.scm
            (generated from the default config if it does not exist)
  -e EXPR   evaluate Scheme EXPR in the running glasses and print the result
  -v        print version"""

proc main() =
  var configOverride = ""
  var i = 1
  while i <= paramCount():
    case paramStr(i)
    of "-c":
      inc i
      if i > paramCount(): usage(); quit(2)
      configOverride = paramStr(i)
    of "-e", "--eval":
      inc i
      if i > paramCount(): usage(); quit(2)
      quit(sendRequest(paramStr(i)))
    of "-v", "--version": echo "glasses ", Version; quit(0)
    of "-h", "--help": usage(); quit(0)
    else: usage(); quit(2)
    inc i

  let data = dataDir()
  if data.len == 0:
    log("cannot find glasses.scm (set GLASSES_DATA_DIR)")
    quit(1)
  if not setup(): quit(1)
  initBar()

  # Children are reaped by the kernel; signals stop the loop cleanly.
  signal(SIGCHLD, SIG_IGN)
  var sa: Sigaction
  sa.sa_handler = onSignal
  discard sigemptyset(sa.sa_mask)
  for s in [SIGINT, SIGTERM, SIGHUP]: discard sigaction(s, sa, nil)

  initGuile()
  registerPrimitives()
  if not scm_is_true(callScheme("%glasses-load", toScm(data / "glasses.scm"))):
    log("failed to load " & (data / "glasses.scm"))
    cleanup()
    quit(1)
  let config = userConfig(configOverride)
  if not scm_is_true(callScheme("%glasses-load-config", toScm(config), toScm(data / "config.scm"))):
    log("cannot run without a config: " & config)
    cleanup()
    quit(1)

  grabKeys()
  grabMouse()
  scanExisting(restarted = getEnv("GLASSES_RESTARTED").len > 0)
  arrange()
  focus(nil)
  if getEnv("GLASSES_RESTARTED").len == 0:
    discard callScheme("%glasses-run-autostart")
  delEnv("GLASSES_RESTARTED")
  discard xcb_flush(conn)
  log("ready (" & $sw & "x" & $sh & ")")

  let sockPath = socketPath()
  let ipcFd = listenSocket(sockPath)
  if ipcFd < 0:
    log(if sockPath.len == 0: "no command socket: XDG_RUNTIME_DIR is not set"
        else: "no command socket at " & sockPath)
  let evalExpr = proc (expr: string): string =
    result = toStr(callScheme("%glasses-eval-string", toScm(expr)))
    discard xcb_flush(conn)

  var pfds = [TPollfd(fd: xcb_get_file_descriptor(conn), events: POLLIN),
              TPollfd(fd: ipcFd, events: POLLIN)]
  while running:
    let ev = xcb_poll_for_event(conn)
    if ev != nil:
      handleEvent(ev)
      c_free(ev)
      continue
    if xcb_connection_has_error(conn) != 0:
      log("lost connection to the X server")
      quit(1)
    # Drawing asks the server questions, which can read new events into
    # memory, where poll() does not see them: look again before sleeping.
    if drawBars(): continue
    discard xcb_flush(conn)
    let queued = xcb_poll_for_queued_event(conn)   # flushing can read events too
    if queued != nil:
      handleEvent(queued)
      c_free(queued)
      continue
    pfds[1].revents = 0
    if poll(addr pfds[0], Tnfds(if ipcFd >= 0: 2 else: 1), -1) > 0 and (pfds[1].revents and POLLIN) != 0:
      serveOne(ipcFd, evalExpr)             # EINTR on signals is fine

  if ipcFd >= 0:
    discard close(ipcFd)
    discard unlink(sockPath.cstring)
  cleanup()
  if restartRequested:
    putEnv("GLASSES_RESTARTED", "1")
    # By the name it was started with, so that an upgraded glasses is the one
    # that runs. The running binary may have been replaced or removed.
    let args = allocCStringArray(@[paramStr(0)] & commandLineParams())
    discard execvp(paramStr(0).cstring, args)
    discard execv("/proc/self/exe", args)
    log("restart failed: " & $strerror(errno))
    quit(1)

when isMainModule:
  main()
