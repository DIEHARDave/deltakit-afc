#!/bin/bash
# Links AFC's Klipper modules and flsun_afc.py into upstream Klipper. install.sh
# runs it, and a klipper.service drop-in runs it before every Klipper start, so
# modules that an AFC update adds or removes are linked without install.sh.
#
# Newer AFC keeps part of its code in a Python package, lib/src/afc_lib, and its
# own installer runs "pip install -e" on it. Here a .pth file in Klipper's
# environment points at it, which is what pip would write: afc_lib is plain
# Python without dependencies, and this works offline and at every start, also
# after an AFC update by Moonraker or with a new Klipper environment.
#
#   scripts/link_afc.sh [<home>]

HOME_DIR="${1:-$HOME}"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AFC_DIR="${HOME_DIR}/AFC-Klipper-Add-On"
KLIPPER="${HOME_DIR}/klipper-upstream"
EXTRAS="${KLIPPER}/klippy/extras"
EXCLUDE="${KLIPPER}/.git/info/exclude"
KLIPPY_ENV="${HOME_DIR}/klippy-env-upstream"
AFC_LIB="${AFC_DIR}/lib/src"

[ -d "$EXTRAS" ] || { echo "link_afc: no $EXTRAS" >&2; exit 1; }

link() {
    local src="$1" dst="${EXTRAS}/$(basename "$1")"
    [ "$(readlink "$dst" 2> /dev/null)" = "$src" ] || ln -sfn "$src" "$dst"
    # Keeps Moonraker from calling the Klipper checkout dirty.
    if [ -d "$(dirname "$EXCLUDE")" ] && ! grep -qxF "klippy/extras/$(basename "$src")" "$EXCLUDE" 2> /dev/null; then
        echo "klippy/extras/$(basename "$src")" >> "$EXCLUDE"
    fi
}

link "${REPO_DIR}/extras/flsun_afc.py"
if [ -d "${AFC_DIR}/extras" ]; then
    for f in "${AFC_DIR}"/extras/*.py; do
        case "$f" in */__init__.py) continue ;; esac
        link "$f"
    done
fi
# Links to AFC modules an update removed.
for l in "${EXTRAS}"/*.py; do
    [ -L "$l" ] && [ ! -e "$l" ] && case "$(readlink "$l")" in
        "${AFC_DIR}"/*|"${REPO_DIR}"/*) rm -f "$l" ;;
    esac
done

found=0
for site in "${KLIPPY_ENV}"/lib/python3*/site-packages; do
    [ -d "$site" ] || continue
    found=1
    pth="${site}/flsun_afc_lib.pth"
    if [ ! -f "${AFC_LIB}/afc_lib/__init__.py" ]; then
        rm -f "$pth"            # an older AFC (its folder can stay, with __pycache__)
    elif [ "$(cat "$pth" 2> /dev/null)" != "$AFC_LIB" ]; then
        # Whole or not at all: Python reads it at every start
        echo "$AFC_LIB" > "${pth}.tmp" && mv "${pth}.tmp" "$pth" \
            || echo "link_afc: can't write $pth; AFC won't load without it" >&2
    fi
done
if [ "$found" = 0 ] && [ -f "${AFC_LIB}/afc_lib/__init__.py" ]; then
    echo "link_afc: no Python environment in $KLIPPY_ENV; AFC won't load" >&2
fi
exit 0
