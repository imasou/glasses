# Command socket: `glasses -e '(view 2)'` evaluates Scheme in the running
# window manager and prints the result. Requests are handled in the main
# loop (no threads), one short connection at a time.
#
# The socket lives in $XDG_RUNTIME_DIR (private to the user) and is 0600.
#
# SPDX-License-Identifier: GPL-3.0-or-later

import std/[monotimes, os, posix, strutils, times]

const MaxRequest = 1 shl 20

proc socketPath*(): string =
  ## One socket per display, e.g. $XDG_RUNTIME_DIR/glasses-0.sock for ":0".
  ## Empty without XDG_RUNTIME_DIR: in a shared directory such as /tmp,
  ## another user could take the name first.
  var dpy = getEnv("DISPLAY", ":0")
  let colon = dpy.rfind(':')
  if colon >= 0: dpy = dpy[colon + 1 .. ^1].split('.')[0]   # without the screen
  dpy = dpy.replace('/', '_')
  let dir = getEnv("XDG_RUNTIME_DIR")
  if dir.len > 0: dir / ("glasses-" & dpy & ".sock") else: ""

proc makeAddr(path: string, a: var Sockaddr_un): bool =
  if path.len == 0 or path.len >= a.sun_path.len: return false
  a.sun_family = TSa_Family(AF_UNIX)
  for i, ch in path: a.sun_path[i] = ch
  a.sun_path[path.len] = '\0'
  true

proc listenSocket*(path: string): cint =
  ## Returns the listening fd, or -1 (glasses then runs without it).
  var a: Sockaddr_un
  if not makeAddr(path, a): return -1
  let fd = cint(socket(AF_UNIX, SOCK_STREAM or SOCK_CLOEXEC, 0))
  if fd < 0: return -1
  discard unlink(path.cstring)              # stale socket from a crash
  let old = umask(0o177)                    # created as 0600
  let ok = bindSocket(SocketHandle(fd), cast[ptr SockAddr](addr a), SockLen(sizeof(a))) == 0
  discard umask(old)
  if not ok or listen(SocketHandle(fd), 4) != 0:
    discard close(fd)
    return -1
  fd

proc readAll(fd: cint, timeoutMs = -1): string =
  ## Read to end of file. With a timeout, the whole read must finish within
  ## it, else the result is empty: a partial request is not to be run.
  var buf: array[4096, char]
  let deadline = getMonoTime() + initDuration(milliseconds = timeoutMs)
  while result.len < MaxRequest:
    if timeoutMs >= 0:
      let left = (deadline - getMonoTime()).inMilliseconds
      var p = TPollfd(fd: fd, events: POLLIN)
      if left <= 0 or poll(addr p, Tnfds(1), cint(left)) <= 0: return ""
    let n = read(fd, addr buf[0], buf.len)
    if n <= 0: break
    let old = result.len
    result.setLen(old + n)
    copyMem(addr result[old], addr buf[0], n)

proc writeAll(fd: cint, s: string) =
  var off = 0
  while off < s.len:
    let n = write(fd, unsafeAddr s[off], s.len - off)
    if n <= 0: break
    off += n

proc serveOne*(listenFd: cint, eval: proc (expr: string): string) =
  ## Accept one client, evaluate its request, reply, close.
  # Close-on-exec: a program spawned by the request would otherwise keep the
  # connection open, and the client would wait for it to exit.
  let fd = cint(accept4(SocketHandle(listenFd), nil, nil, SOCK_CLOEXEC))
  if fd < 0: return
  var tv = Timeval(tv_sec: posix.Time(1), tv_usec: 0)   # a stuck client can't hang the WM
  discard setsockopt(SocketHandle(fd), SOL_SOCKET, SO_SNDTIMEO, addr tv, SockLen(sizeof(tv)))
  let request = readAll(fd, timeoutMs = 1000)
  if request.strip.len > 0: writeAll(fd, eval(request))
  discard close(fd)

proc sendRequest*(expr: string): int =
  ## Client side of `glasses -e`: print the reply; exit status 1 on error.
  let path = socketPath()
  if path.len == 0:
    stderr.writeLine("glasses: XDG_RUNTIME_DIR is not set, so there is no command socket")
    return 1
  var a: Sockaddr_un
  let fd = cint(socket(AF_UNIX, SOCK_STREAM, 0))
  if fd < 0 or not makeAddr(path, a) or
     connect(SocketHandle(fd), cast[ptr SockAddr](addr a), SockLen(sizeof(a))) != 0:
    stderr.writeLine("glasses: cannot connect to " & path & " (is glasses running on this display?)")
    return 1
  writeAll(fd, expr)
  discard shutdown(SocketHandle(fd), SHUT_WR)
  let reply = readAll(fd)
  discard close(fd)
  if reply.startsWith("error: "):
    stderr.write(reply)
    return 1
  if reply.len > 0: stdout.write(reply & "\n")
  0
