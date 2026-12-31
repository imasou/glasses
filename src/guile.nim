# Minimal libguile bindings plus a safe-call bridge.
#
# Guile runs embedded in the glasses process (one thread, no IPC). Every call
# into Scheme goes through `%glasses-apply`, which catches errors so a broken
# config can never take the window manager down.
#
# GC note: Guile's collector scans the C stack and static data, which is where
# glasses keeps SCM values (locals and globals). SCM values must never be stored
# in Nim heap objects (seq, ref) — keep them in Scheme instead.
#
# SPDX-License-Identifier: GPL-3.0-or-later

const gh = "<libguile.h>"

type SCM* {.importc: "SCM", header: gh.} = distinct pointer

{.push importc, header: gh.}
proc scm_init_guile*()
proc scm_c_define_gsubr*(name: cstring, req, opt, rest: cint, fcn: pointer): SCM
proc scm_c_eval_string*(expr: cstring): SCM
proc scm_c_lookup*(name: cstring): SCM
proc scm_variable_ref*(v: SCM): SCM
proc scm_call_1*(p, a: SCM): SCM
proc scm_call_2*(p, a, b: SCM): SCM
proc scm_from_int32*(v: int32): SCM
proc scm_from_uint32*(v: uint32): SCM
proc scm_to_int32*(v: SCM): int32
proc scm_to_uint32*(v: SCM): uint32
proc scm_to_double*(v: SCM): cdouble
proc scm_from_utf8_string*(s: cstring): SCM
proc scm_from_stringn(s: cstring, len: csize_t, encoding: cstring, handler: cint): SCM
proc scm_from_utf8_symbol*(s: cstring): SCM
proc scm_to_utf8_string*(s: SCM): cstring       # malloc'd
proc scm_cons*(a, b: SCM): SCM
proc scm_car*(p: SCM): SCM
proc scm_cdr*(p: SCM): SCM
proc scm_is_true*(v: SCM): bool
proc scm_is_pair*(v: SCM): bool
proc scm_is_string*(v: SCM): bool
proc scm_is_signed_integer*(v: SCM, lo, hi: int64): bool
proc scm_is_unsigned_integer*(v: SCM, lo, hi: uint64): bool
proc scm_is_real*(v: SCM): bool
proc scm_from_bool*(b: bool): SCM
{.pop.}

let
  SCM_EOL* {.importc: "SCM_EOL", header: gh, nodecl.}: SCM
  SCM_UNSPECIFIED* {.importc: "SCM_UNSPECIFIED", header: gh, nodecl.}: SCM
  SCM_BOOL_F* {.importc: "SCM_BOOL_F", header: gh, nodecl.}: SCM

var SCM_FAILED_CONVERSION_QUESTION_MARK {.importc, header: gh, nodecl.}: cint

proc c_free(p: pointer) {.importc: "free", header: "<stdlib.h>".}

# ---------------------------------------------------------------------------
# Conversions
# ---------------------------------------------------------------------------

proc toScm*(v: int): SCM = scm_from_int32(int32(v))
proc toScm*(v: uint32): SCM = scm_from_uint32(v)
proc toScm*(v: bool): SCM = scm_from_bool(v)

# Window titles and classes come from other programs and need not be valid
# UTF-8: bad bytes become "?" instead of raising a Guile error.
proc toScm*(s: string): SCM =
  scm_from_stringn(s.cstring, csize_t(s.len), "UTF-8", SCM_FAILED_CONVERSION_QUESTION_MARK)

# Range-checked: a Guile conversion error must never unwind through Nim frames.
proc toInt*(v: SCM, default = 0): int =
  if scm_is_signed_integer(v, int32.low, int32.high): int(scm_to_int32(v)) else: default

proc toU32*(v: SCM, default = 0'u32): uint32 =
  if scm_is_unsigned_integer(v, 0, uint32.high): scm_to_uint32(v) else: default

proc toFloat*(v: SCM, default = 0.0): float =
  if scm_is_real(v): float(scm_to_double(v)) else: default

proc toStr*(v: SCM, default = ""): string =
  if not scm_is_string(v): return default
  let p = scm_to_utf8_string(v)
  result = $p
  c_free(p)

proc list*(items: varargs[SCM]): SCM =
  result = SCM_EOL
  for i in countdown(items.high, 0):
    result = scm_cons(items[i], result)

iterator items*(lst: SCM): SCM =
  var p = lst
  while scm_is_pair(p):
    yield scm_car(p)
    p = scm_cdr(p)

# ---------------------------------------------------------------------------
# Bridge
# ---------------------------------------------------------------------------

const bootstrap = """
;; File names are encoded for the locale; without this, non-ASCII ones break.
(false-if-exception (setlocale LC_CTYPE ""))

(define (%glasses-report key args)
  (let ((port (current-error-port)))
    (display "glasses: scheme error: " port)
    (print-exception port #f key args)
    (force-output port)))

;; Apply PROC to ARGS; on any error, report it and return #f.
(define (%glasses-apply proc args)
  (catch #t
    (lambda () (apply proc args))
    (lambda (key . rest) (%glasses-report key rest) #f)))

;; Load a Scheme file; #t on success, #f (reported) on any error.
(define (%glasses-load path)
  (catch #t
    (lambda () (primitive-load path) #t)
    (lambda (key . rest) (%glasses-report key rest) #f)))
"""

proc initGuile*() =
  scm_init_guile()
  discard scm_c_eval_string(bootstrap)

proc lookup*(name: string): SCM =
  scm_variable_ref(scm_c_lookup(name.cstring))

proc applyScheme*(name: string, args: SCM): SCM =
  ## Apply the top-level Scheme procedure `name` to a list, safely (errors → #f).
  scm_call_2(lookup("%glasses-apply"), lookup(name), args)

proc callScheme*(name: string, args: varargs[SCM]): SCM =
  applyScheme(name, list(args))

template defineGsubr*(name: string, req, opt: int, fn: typed) =
  discard scm_c_define_gsubr(name.cstring, cint(req), cint(opt), 0, cast[pointer](fn))
