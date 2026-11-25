#!/bin/bash
# Links AFC's Klipper modules and flsun_afc.py into upstream Klipper. install.sh
# runs it, and a klipper.service drop-in runs it before every Klipper start, so
# modules that an AFC update adds or removes are linked without install.sh.
#
#   scripts/link_afc.sh [<home>]

HOME_DIR="${1:-$HOME}"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AFC_DIR="${HOME_DIR}/AFC-Klipper-Add-On"
KLIPPER="${HOME_DIR}/klipper-upstream"
EXTRAS="${KLIPPER}/klippy/extras"
EXCLUDE="${KLIPPER}/.git/info/exclude"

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
exit 0
