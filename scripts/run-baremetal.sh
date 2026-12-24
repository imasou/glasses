#!/usr/bin/env bash
# Run a stream + glasses session on a real X server (Xlibre or X.Org).
#
# Expects the stream repository next to this one, or its path in STREAM_DIR.
#
# Switch to a text console (e.g. Ctrl+Alt+F4), log in as your normal user
# (not root, no sudo) and run it there. X starts on that same console.
#
#   scripts/run-baremetal.sh            # XRender backend (vsync via Present)
#   scripts/run-baremetal.sh --vulkan   # experimental on NVIDIA bare metal
#
# Super+Escape quits glasses, which ends the session. The full log is
# written to output-xrender or output-vulkan in the glasses directory.
set -euo pipefail

GLASSES_DIR="$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"
STREAM_DIR="$(realpath -m "${STREAM_DIR:-$GLASSES_DIR/../stream}")"
BACKEND=xrender

for arg in "$@"; do
    case "$arg" in
        --vulkan) BACKEND=vulkan ;;
        --xrender) BACKEND=xrender ;;
        -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
        *) echo "unknown argument: $arg" >&2; exit 2 ;;
    esac
done

LOG="$GLASSES_DIR/output-$BACKEND"

if [[ ! -f "$STREAM_DIR/Makefile" ]]; then
    echo "error: stream not found in $STREAM_DIR; clone it there or set STREAM_DIR" >&2
    exit 1
fi

if [[ $EUID -eq 0 ]]; then
    echo "error: don't run this as root or with sudo; log in as your user on a console" >&2
    exit 1
fi

# A normal user may only start X on the console they are logged in on
# (logind grants access to that VT), so X runs on the current one.
TTY="$(tty)" || TTY=
if [[ "$TTY" != /dev/tty[0-9]* ]]; then
    echo "error: run this from a text console (Ctrl+Alt+F4 and log in), not a terminal" >&2
    echo "       window, ssh or another graphical session (tty is '${TTY:-none}')" >&2
    exit 1
fi
VT="vt${TTY#/dev/tty}"

# Apps (terminals, browsers, portals) need the user's session bus.
if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" && -S "${XDG_RUNTIME_DIR:-/run/user/$UID}/bus" ]]; then
    export DBUS_SESSION_BUS_ADDRESS="unix:path=${XDG_RUNTIME_DIR:-/run/user/$UID}/bus"
fi

# First free display number.
DPY=1
while [[ -e /tmp/.X11-unix/X$DPY || -e /tmp/.X$DPY-lock ]]; do DPY=$((DPY + 1)); done

exec > >(tee "$LOG") 2>&1
START="$(date '+%Y-%m-%d %H:%M:%S')"
echo "== stream + glasses on :$DPY $VT ($BACKEND) — $(date)"

make -C "$STREAM_DIR"
make -C "$GLASSES_DIR"

# Cursor theme for glasses and X apps; default to the GTK setting.
gtk_setting() { sed -n "s/^$1 *= *//p" "${XDG_CONFIG_HOME:-$HOME/.config}/gtk-3.0/settings.ini" 2>/dev/null | head -1; }
export XCURSOR_THEME="${XCURSOR_THEME:-$(gtk_setting gtk-cursor-theme-name)}"
export XCURSOR_SIZE="${XCURSOR_SIZE:-$(gtk_setting gtk-cursor-theme-size)}"
[[ -n "$XCURSOR_THEME" ]] || unset XCURSOR_THEME
[[ -n "$XCURSOR_SIZE" ]] || unset XCURSOR_SIZE

XINITRC="$(mktemp --suffix=.xinitrc)"
trap 'rm -f "$XINITRC"' EXIT
cat > "$XINITRC" <<RC
#!/bin/sh
# Fetch tools (fastfetch, neofetch) show this as the Desktop Environment.
export XDG_CURRENT_DESKTOP=stream XDG_SESSION_TYPE=x11
# Let user services (portals, notifications) see this display.
systemctl --user import-environment DISPLAY XAUTHORITY 2>/dev/null
dbus-update-activation-environment --systemd DISPLAY XAUTHORITY 2>/dev/null
"$STREAM_DIR/stream" --backend=$BACKEND -v &
STREAM=\$!
trap 'kill \$STREAM 2>/dev/null' EXIT
"$GLASSES_DIR/glasses"
RC
chmod +x "$XINITRC"

startx "$XINITRC" -- ":$DPY" "$VT" -nolisten tcp
echo "== session ended"
# GPU faults (NVIDIA Xid) only show up in the kernel log.
echo "== kernel GPU messages during the session:"
journalctl -k --since "$START" --no-pager 2>/dev/null | grep -E "NVRM|amdgpu|i915" || echo "(none)"
