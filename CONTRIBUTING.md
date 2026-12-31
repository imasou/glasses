# Contributing to glasses

1. Create a feature branch
2. Make your changes
3. `make`, then `make check` (headless test under Xvfb; needs Xvfb, xterm,
   python-xlib, and [stream](../../../stream) cloned next to this repository)
   Set `TEST_DISPLAY` (default `:87`) to run two suites side by side.
4. Open a pull request with a focused change and a clear description

## Where things go

- **Mechanism** (anything that talks X11) belongs in Nim (`src/`).
- **Policy** (what happens on a key, how windows are arranged, rules)
  belongs in Scheme (`scm/glasses.scm`), exposed through small primitives
  in `src/api.nim`.

## Style

- Nim: 2-space indentation, `nim c` warning-free, XCB structs imported from
  the C headers (never hand-computed offsets).
- Never store `SCM` values in Nim heap objects (`seq`, `ref`): the Guile GC
  cannot see them. Keep such state in Scheme.
- Primitives must not let Guile errors unwind through Nim frames: convert
  with the range-checked helpers in `src/guile.nim`.
- Scheme: 2-space indentation, docstrings on public procedures.

## Reporting issues

Include your distribution, X server (Xlibre/X.Org) version, Guile and Nim
versions, whether stream was running, and the terminal output.

## License

By contributing, you agree that your contributions are licensed under GPLv3+.
