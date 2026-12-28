#!/bin/bash
# Installs, updates and uninstalls FLSUN_AFC in a home folder of its own, with an
# AFC from before and one from after its afc_lib package, and checks that
# upstream Klipper's Python finds afc_lib whenever AFC needs it. No printer and
# no root: sudo, systemctl and curl are stand-ins, and nothing is downloaded
# except by the last part (pip, as AFC's own installer runs it).
#
#   tests/afc_lib_test.sh <upstream klipper> <AFC-Klipper-Add-On clone> \
#       <commit before afc_lib> <commit with afc_lib>
set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KLIPPER_SRC="$(cd "$1" && pwd)"; AFC_SRC="$(cd "$2" && pwd)"; OLD="$3"; NEW="$4"
W="$(mktemp -d)"
export HOME="$W/home"
CFG="$HOME/printer_data/config"; AFC="$HOME/AFC-Klipper-Add-On"
EXTRAS="$HOME/klipper-upstream/klippy/extras"; KENV="$HOME/klippy-env-upstream"
fail=0
check() {       # WHAT COMMAND...
    local what="$1"; shift
    if "$@" > "$W/check.log" 2>&1; then echo "ok   $what"
    else echo "FAIL $what"; tail -n 5 "$W/check.log"; fail=1; fi
}
not() { ! "$@"; }
finds() { ( cd / && "$KENV/bin/python" -c 'import afc_lib, os, sys
sys.exit(not os.path.realpath(afc_lib.__file__).startswith(os.path.realpath(sys.argv[1])))' "$AFC" ); }
has_pth() { ls "$KENV"/lib/python3*/site-packages/flsun_afc_lib.pth; }
links_ok() {    # every AFC module is linked, and no link is dead
    local f
    for f in "$AFC"/extras/AFC*.py; do [ -e "$EXTRAS/$(basename "$f")" ] || return 1; done
    [ -z "$(find "$EXTRAS" -xtype l)" ]
}
no_links() { [ -z "$(find "$EXTRAS" -type l)" ]; }
afc_at() { git -C "$AFC" -c advice.detachedHead=false checkout -q "$1"; }
# What klipper.service runs before each start
start() { bash "$HOME/FLSUN_AFC/scripts/link_afc.sh" "$HOME"; }
install() { bash "$HOME/FLSUN_AFC/install.sh" "$@" > "$W/install.log" 2>&1; }
uninstall() { bash "$HOME/FLSUN_AFC/uninstall.sh" "$@" > "$W/uninstall.log" 2>&1; }

mkdir -p "$W/bin" "$CFG" "$EXTRAS"
for tool in sudo systemctl curl; do printf '#!/bin/sh\nexit 0\n' > "$W/bin/$tool"; done
chmod +x "$W"/bin/*
export PATH="$W/bin:$PATH"
cp -r "$REPO" "$HOME/FLSUN_AFC"
find "$KLIPPER_SRC/klippy/extras" -maxdepth 1 -name "*.py" -type f -exec cp -t "$EXTRAS" {} +
printf '[printer]\nkinematics: delta\n' | tee "$CFG/printer.cfg" > "$CFG/printer_upstream.cfg"
printf '[server]\nport: 7125\n' > "$CFG/moonraker.conf"
git clone -q "$AFC_SRC" "$AFC" 2> /dev/null
python3 -m venv "$KENV"
# FLSun's own environment: nothing of AFC may get there
mkdir -p "$HOME/klippy-env/bin"
printf '#!/bin/sh\necho "$@" >> "%s/stock_env_used"\n' "$W" > "$HOME/klippy-env/bin/python"
chmod +x "$HOME/klippy-env/bin/python"

echo "-- AFC before afc_lib, then an update by Moonraker"
afc_at "$OLD"
check "install" install
check "no .pth for an AFC without afc_lib" not has_pth
check "modules linked" links_ok
afc_at "$NEW"
check "afc_lib is not found before Klipper restarts" not finds
check "Klipper start" start
check "afc_lib found" finds
check "modules linked, moved ones gone" links_ok
check "AFC's clone stays clean for Moonraker" test -z "$(git -C "$AFC" status --porcelain)"
check "start again" start
check "still one .pth" test "$(has_pth | wc -l)" = 1
rm -rf "$KENV"; python3 -m venv "$KENV"
start
check "found again in a new Klipper environment" finds
afc_at "$OLD"; start
check "back to the older AFC: .pth gone" not has_pth
check "back to the older AFC: modules linked" links_ok

echo "-- new install with afc_lib"
afc_at "$NEW"
check "install --setup" install --setup
check "afc_lib found" finds
check "FLSun's own environment untouched" test ! -e "$W/stock_env_used"
check "install again" install
rm -f "$KENV"/lib/python3*/site-packages/flsun_afc_lib.pth
chmod a-w "$KENV"/lib/python3*/site-packages
check "install stops when afc_lib can't be made known" not install
check "and says so" grep -q "can't load AFC's library" "$W/install.log"
chmod u+w "$KENV"/lib/python3*/site-packages
check "install repairs it" install
check "afc_lib found" finds

echo "-- uninstall"
check "uninstall" uninstall
check ".pth gone" not has_pth
check "afc_lib not found" not finds
check "links gone" no_links
check "AFC clone and config kept" test -d "$AFC/extras" -a -d "$CFG/AFC"
check "install brings it back" install
check "afc_lib found" finds
if "$KENV/bin/python" -m pip install --disable-pip-version-check -q -e "$AFC/lib" > "$W/pip.log" 2>&1; then
    check "found with AFC's own pip install next to it" finds
    check "uninstall --remove-afc" uninstall --remove-afc
    check "pip's afc_lib gone" not "$KENV/bin/python" -m pip show -q afc_lib
    check "AFC clone gone" test ! -e "$AFC"
    check "nothing of afc_lib left" test -z "$(find "$KENV" -iname '*afc_lib*')"
else
    echo "SKIP pip install -e (no internet?)"; tail -n 3 "$W/pip.log"
fi
[ -n "${KEEP:-}" ] && echo "kept $W" || rm -rf "$W"
exit $fail
