# Installing glasses

## Dependencies

- Nim >= 2.0, GNU Make, pkg-config, a C compiler
- GNU Guile 3.0 (libguile)
- libxcb (with randr), xcb-util, xcb-keysyms, xcb-util-cursor, libxkbcommon
- cairo and pango (for the bar)

| Distribution | Command |
|--------------|---------|
| Arch Linux | `sudo pacman -S nim guile libxcb xcb-util xcb-util-keysyms xcb-util-cursor libxkbcommon cairo pango` |
| Debian/Ubuntu | `sudo apt install nim guile-3.0-dev libxcb1-dev libxcb-util-dev libxcb-keysyms1-dev libxcb-cursor-dev libxcb-randr0-dev libxkbcommon-dev libcairo2-dev libpango1.0-dev` |
| Fedora | `sudo dnf install nim guile30-devel libxcb-devel xcb-util-devel xcb-util-keysyms-devel xcb-util-cursor-devel libxkbcommon-devel cairo-devel pango-devel` |

## Build and install

```sh
make
sudo make install          # /usr/local/bin/glasses, /usr/local/share/glasses/*.scm
```

glasses finds its Scheme runtime in `$GLASSES_DATA_DIR`, next to the binary
(`scm/`, for running from the source tree), or in `../share/glasses`
relative to the binary (installed).

The default configuration also uses WezTerm and dmenu.

glasses writes its default config to `~/.config/glasses/config.scm` on first
start. Edit that file to change it.

## GNU Guix

The [guix-channel](https://github.com/imasou/guix-channel) repository has a
`glasses` package and describes how to use it. To build a checkout instead, run
`guix shell -D glasses -- make`.
