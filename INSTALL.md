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

Then copy `scm/config.scm` to `~/.config/glasses/config.scm` and edit it.

## GNU Guix

This repository is a Guix channel. Add it to `~/.config/guix/channels.scm`
(or your own channels file) and run `guix pull`:

```scheme
(cons (channel
        (name 'glasses)
        (url "https://github.com/imasou/glasses")
        (branch "main"))
      %default-channels)
```

The `glasses` package is then available like any other, for example in the
`packages` field of a Guix System or Guix Home configuration:

```scheme
(use-modules (glasses-package))   ; provides the variable `glasses'
```

To start a session with [stream](https://github.com/imasou/stream), which is
a channel too, run this from `~/.xinitrc` (as a Guix Home file, for example):

```scheme
(use-modules (glasses-package) (stream-package))

(service home-files-service-type
         `((".xinitrc"
            ,(mixed-text-file "xinitrc"
                              stream "/bin/stream &\n"
                              "exec " glasses "/bin/glasses\n"))))
```

The default configuration starts `wezterm` and `dmenu_run`, so install both or
choose other programs in `config.scm`. `dmenu` is in Guix. WezTerm is not, so
this channel has a `wezterm` package (module `(wezterm-package)`), which
installs the official x86_64 release binaries.

From a checkout, `guix build -f guix.scm` builds it without the channel.
