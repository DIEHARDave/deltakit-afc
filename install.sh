#!/bin/bash
# FLSUN_AFC installer: the AFC-Klipper-Add-On (BoxTurtle, NightOwl, HTLF,
# Claymore, QuattroBox, OpenAMS, ViViD, EMU) on the FLSun T1, S1 and V400.
# Needs upstream Klipper from DeltaKit Klipper. Run as the pi user from the cloned
# repo; safe to re-run (it keeps your AFC config).
#
#   ~/FLSUN_AFC/install.sh           install, or update the links and includes
#   ~/FLSUN_AFC/install.sh --setup   set the unit up again from flsun_afc_unit.conf
#                                    (the old AFC folder is kept as AFC.backup-<date>)
#   ~/FLSUN_AFC/install.sh --menu    set the unit up with AFC's own installer menus
#                                    (over SSH, needs a terminal)

set -e

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="${HOME}/printer_data/config"
PRINTER_CFG="${CONFIG_DIR}/printer.cfg"
UPSTREAM_CFG="${CONFIG_DIR}/printer_upstream.cfg"
MOONRAKER_CONF="${CONFIG_DIR}/moonraker.conf"
SETTINGS="${CONFIG_DIR}/flsun_afc_unit.conf"
AFC_DIR="${HOME}/AFC-Klipper-Add-On"
AFC_CFG_DIR="${CONFIG_DIR}/AFC"
AFC_REPO="https://github.com/AFCProject/AFC-Klipper-Add-On.git"
# Branch (or tag) of a new AFC clone; AFC_BRANCH in flsun_afc_unit.conf wins.
# scripts/afc_setup.sh works with AFC's Python installer (v1.3.0 and later) and
# its older bash one.
AFC_PIN="main"
KLIPPER="${HOME}/klipper-upstream"
KLIPPY_ENV="${HOME}/klippy-env-upstream"
DROPIN_DIR="/etc/systemd/system/klipper.service.d"
AFC_INCLUDE="[include AFC/*.cfg]"
OWN_INCLUDE="[include flsun_afc.cfg]"
T1="${REPO_DIR}/scripts/t1_defaults.py"

msg() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARNING:\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

mode=install
case "${1:-}" in
    "") ;;
    --setup) mode=setup ;;
    --menu) mode=menu ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) die "unknown option $1 (see --help)" ;;
esac

[ "$(id -u)" -ne 0 ] || die "run as the pi user, not root (sudo is used where needed)"
# The Klipper links and the systemd drop-in point into this path.
[ "$REPO_DIR" = "${HOME}/FLSUN_AFC" ] \
    || die "clone the repo to ${HOME}/FLSUN_AFC (it is at $REPO_DIR)"
[ -d "${KLIPPER}/klippy/extras" ] && [ -f "$UPSTREAM_CFG" ] && [ -x "${KLIPPY_ENV}/bin/python" ] \
    || die "AFC needs upstream Klipper: install DeltaKit Klipper first (DeltaKit Updater, or ~/deltakit-klipper/install.sh)"
"${KLIPPY_ENV}/bin/python" -c 'import sys; sys.exit(sys.version_info < (3, 8))' \
    || die "AFC needs Python 3.8 or newer in ${KLIPPY_ENV}"
[ -f "$MOONRAKER_CONF" ] || die "$MOONRAKER_CONF not found"
if [ ! -f "${DROPIN_DIR}/flsun_klipper_upstream.conf" ]; then
    warn "Klipper isn't switched to upstream Klipper; AFC loads only once it is (sudo bash ~/deltakit-klipper/scripts/switch_klipper.sh upstream)."
fi

printing() {
    local state
    state=$(curl -s -m 5 "http://127.0.0.1:7125/printer/objects/query?print_stats=state" \
        | sed -n 's/.*"state": *"\([a-z]*\)".*/\1/p')
    case "$state" in printing|paused) return 0 ;; esac
    return 1
}

# --- Settings ---------------------------------------------------------------------
if [ ! -f "$SETTINGS" ]; then
    cp "${REPO_DIR}/flsun_afc_unit.example.conf" "$SETTINGS"
    msg "Wrote ${SETTINGS} (unit: BoxTurtle, 4 lanes). Edit it and run install.sh --setup for another unit."
fi
branch=$(sed -n 's/^[[:space:]]*AFC_BRANCH[[:space:]]*=[[:space:]]*\([A-Za-z0-9._/-]*\).*/\1/p' "$SETTINGS" | tail -n 1)

# --- AFC-Klipper-Add-On -----------------------------------------------------------
if [ ! -d "${AFC_DIR}/.git" ]; then
    [ ! -e "$AFC_DIR" ] || die "${AFC_DIR} exists but is not a git clone; move it away first"
    msg "Cloning AFC-Klipper-Add-On (${branch:-$AFC_PIN})"
    git -c advice.detachedHead=false clone --branch "${branch:-$AFC_PIN}" "$AFC_REPO" "$AFC_DIR"
fi
afc_commit=$(git -C "$AFC_DIR" log -1 --format='%h %cs' 2> /dev/null || echo unknown)
msg "AFC-Klipper-Add-On ${afc_commit}"

# --- Unit config (~/printer_data/config/AFC) ----------------------------------------
backup_afc() {
    local dst="${AFC_CFG_DIR}.backup-$(date +%Y%m%d-%H%M%S)"
    mv "$AFC_CFG_DIR" "$dst"
    msg "Kept the old AFC config as ${dst}"
}
fresh=0
if [ "$mode" = menu ]; then
    [ -t 0 ] || die "--menu needs a terminal (run it over SSH)"
    missing=""
    for tool in crudini jq envsubst; do command -v "$tool" > /dev/null || missing="$missing $tool"; done
    if [ -n "$missing" ]; then
        msg "Installing what AFC's installer needs:$missing"
        sudo apt-get install -y crudini jq gettext-base
    fi
    msg "Starting AFC's installer for upstream Klipper"
    ( cd "$AFC_DIR" && ./install-afc.sh -k "$KLIPPER" -y "${KLIPPY_ENV}/bin" -p "$CONFIG_DIR" -s klipper )
    fresh=1
elif [ "$mode" = setup ] || [ ! -d "$AFC_CFG_DIR" ]; then
    [ ! -d "$AFC_CFG_DIR" ] || backup_afc
    # Only AFC's old bash installer needs envsubst.
    [ -d "${AFC_DIR}/installer" ] || command -v envsubst > /dev/null \
        || sudo apt-get install -y gettext-base
    msg "Setting up the AFC config from ${SETTINGS}"
    if ! AFC_PYTHON="${KLIPPY_ENV}/bin/python" \
            bash "${REPO_DIR}/scripts/afc_setup.sh" "$AFC_DIR" "$CONFIG_DIR" "$KLIPPER" "$SETTINGS"; then
        rm -rf "$AFC_CFG_DIR"
        die "AFC setup failed; nothing was changed in ${AFC_CFG_DIR}"
    fi
    python3 "$T1" macro-vars "$AFC_CFG_DIR"
    fresh=1
else
    msg "Keeping the AFC config in ${AFC_CFG_DIR}"
fi
[ -d "$AFC_CFG_DIR" ] || die "no AFC config in ${AFC_CFG_DIR}"

# FLSun's own Klipper reads printer.cfg too, and can't load AFC. AFC's menu
# adds its include there; it belongs in printer_upstream.cfg.
if grep -qF "$AFC_INCLUDE" "$PRINTER_CFG"; then
    cp "$PRINTER_CFG" "${PRINTER_CFG}.flsun_afc.bak"
    python3 "$T1" remove "$PRINTER_CFG" "$AFC_INCLUDE"
    msg "Moved ${AFC_INCLUDE} from printer.cfg to printer_upstream.cfg"
fi

# --- Klipper modules ----------------------------------------------------------------
msg "Linking AFC's modules into upstream Klipper"
bash "${REPO_DIR}/scripts/link_afc.sh" "$HOME"
if [ -f "${AFC_DIR}/lib/src/afc_lib/__init__.py" ]; then
    "${KLIPPY_ENV}/bin/python" -c 'import afc_lib' \
        || die "Klipper's Python (${KLIPPY_ENV}) can't load AFC's library ${AFC_DIR}/lib"
fi
sed "s|/home/pi|${HOME}|g" "${REPO_DIR}/system/flsun_afc.conf" > /tmp/flsun_afc.conf.$$
if ! cmp -s /tmp/flsun_afc.conf.$$ "${DROPIN_DIR}/flsun_afc.conf"; then
    sudo mkdir -p "$DROPIN_DIR"
    sudo install -m 644 /tmp/flsun_afc.conf.$$ "${DROPIN_DIR}/flsun_afc.conf"
    sudo systemctl daemon-reload
fi
rm -f /tmp/flsun_afc.conf.$$
# USB unit boards show up as /dev/ttyACM*, group dialout.
id -nG | tr ' ' '\n' | grep -qx dialout || sudo usermod -aG dialout "$USER"

# --- printer_upstream.cfg -------------------------------------------------------------
ln -sfn "${REPO_DIR}/config/flsun_afc.cfg" "${CONFIG_DIR}/flsun_afc.cfg"
python3 "$T1" serial "$AFC_CFG_DIR"
[ -f "${UPSTREAM_CFG}.flsun_afc.bak" ] || cp "$UPSTREAM_CFG" "${UPSTREAM_CFG}.flsun_afc.bak"
if python3 "$T1" ready "$AFC_CFG_DIR" > /tmp/flsun_afc_ready.$$; then
    # flsun_afc.cfg first: it lets AFC share the T1's sensor pin.
    python3 "$T1" include "$UPSTREAM_CFG" "$OWN_INCLUDE" "$AFC_INCLUDE"
    afc_on=1
else
    # Klipper would stop with "Unable to connect" until the unit is there.
    python3 "$T1" remove "$UPSTREAM_CFG" "$AFC_INCLUDE"
    python3 "$T1" include "$UPSTREAM_CFG" "$OWN_INCLUDE"
    afc_on=0
fi

# --- Moonraker ----------------------------------------------------------------------
msg "Adding the Moonraker update manager entries"
[ -f "${CONFIG_DIR}/flsun_afc.conf" ] || cp "${REPO_DIR}/config/flsun_afc.conf" "${CONFIG_DIR}/flsun_afc.conf"
afc_ref="${branch:-$AFC_PIN}"
if git -C "$AFC_DIR" show-ref --verify --quiet "refs/tags/${afc_ref}"; then
    # Moonraker follows branches only; an update would move AFC to main.
    msg "AFC is pinned to ${afc_ref}: no Moonraker update entry for it"
elif ! grep -qs '^#\?\[update_manager afc-software\]' "${CONFIG_DIR}"/*.conf; then
    # The entry AFC's own installer writes (include/constants.sh), in our own
    # file so that moonraker.conf stays as it is.
    printf '\n[update_manager afc-software]\ntype: git_repo\npath: ~/AFC-Klipper-Add-On\norigin: %s\nmanaged_services: klipper\nprimary_branch: %s\nis_system_service: False\ninfo_tags:\n    desc=AFC Klipper Add On\n' \
        "$AFC_REPO" "$afc_ref" >> "${CONFIG_DIR}/flsun_afc.conf"
fi
if ! grep -q '^\[include flsun_afc\.conf\]' "$MOONRAKER_CONF"; then
    [ -f "${MOONRAKER_CONF}.flsun_afc.bak" ] || cp "$MOONRAKER_CONF" "${MOONRAKER_CONF}.flsun_afc.bak"
    printf '\n[include flsun_afc.conf]\n' >> "$MOONRAKER_CONF"
fi

msg "Restarting Moonraker and Klipper"
sudo systemctl restart moonraker
if printing; then
    echo "A print is running; Klipper loads AFC at its next restart."
else
    sudo systemctl restart klipper
fi

if [ "$afc_on" = 1 ]; then
    msg "Done. AFC is on."
else
    msg "Done, but AFC is not switched on yet:"
    sed 's/^/    /' /tmp/flsun_afc_ready.$$
    cat <<EOF
    Flash the unit's board with Klipper (see README, "Unit firmware"), plug it into
    the T1's USB port and run ~/FLSUN_AFC/install.sh again: it fills in the serial
    when exactly one Klipper USB device is free. For CAN or several boards, set
    serial/canbus_uuid in the files above yourself. Options still set to a
    <placeholder> (pins of your unit's wiring) need your values too. Then run
    install.sh again; AFC is switched on once nothing above is left.
EOF
fi
rm -f /tmp/flsun_afc_ready.$$
if [ "$fresh" = 1 ]; then
    cat <<EOF
    Next: measure tool_stn in ${AFC_CFG_DIR}/AFC_Hardware.cfg (README, "Toolhead
    sensor"), then run CALIBRATE_AFC from the console.
EOF
fi
