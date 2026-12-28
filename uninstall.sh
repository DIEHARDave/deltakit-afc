#!/bin/bash
# Removes FLSUN_AFC: AFC is no longer loaded by Klipper. Your AFC config
# (~/printer_data/config/AFC) and the AFC-Klipper-Add-On clone are kept, so
# install.sh brings everything back as it was.
#
#   ~/FLSUN_AFC/uninstall.sh              keep the AFC config and clone
#   ~/FLSUN_AFC/uninstall.sh --remove-afc also delete ~/AFC-Klipper-Add-On and its
#                                         Moonraker entry (the config is still kept
#                                         as AFC.removed-<date>)

set -e

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="${HOME}/printer_data/config"
PRINTER_CFG="${CONFIG_DIR}/printer.cfg"
UPSTREAM_CFG="${CONFIG_DIR}/printer_upstream.cfg"
MOONRAKER_CONF="${CONFIG_DIR}/moonraker.conf"
AFC_DIR="${HOME}/AFC-Klipper-Add-On"
EXTRAS="${HOME}/klipper-upstream/klippy/extras"
KLIPPY_ENV="${HOME}/klippy-env-upstream"
T1="${REPO_DIR}/scripts/t1_defaults.py"

msg() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }

[ "$(id -u)" -ne 0 ] || { echo "run as the pi user, not root" >&2; exit 1; }
remove_afc=0
[ "${1:-}" != "--remove-afc" ] || remove_afc=1

msg "Removing the includes"
for cfg in "$UPSTREAM_CFG" "$PRINTER_CFG"; do
    [ -f "$cfg" ] && python3 "$T1" remove "$cfg" "[include flsun_afc.cfg]" "[include AFC/*.cfg]"
done
rm -f "${CONFIG_DIR}/flsun_afc.cfg"

msg "Removing the Klipper module links"
sudo rm -f /etc/systemd/system/klipper.service.d/flsun_afc.conf
sudo systemctl daemon-reload
exclude="${HOME}/klipper-upstream/.git/info/exclude"
for l in "${EXTRAS}"/*.py; do
    [ -L "$l" ] || continue
    case "$(readlink "$l")" in
        "${AFC_DIR}"/*|"${REPO_DIR}"/*)
            rm -f "$l"
            [ -f "$exclude" ] && sed -i "\|^klippy/extras/$(basename "$l")\$|d" "$exclude"
            ;;
    esac
done
rm -f "${KLIPPY_ENV}"/lib/python3*/site-packages/flsun_afc_lib.pth
# AFC's own installer (install.sh --menu) installs its library with pip
for d in "${KLIPPY_ENV}"/lib/python3*/site-packages/afc_lib-*.dist-info; do
    [ -d "$d" ] || continue
    "${KLIPPY_ENV}/bin/python" -m pip uninstall --disable-pip-version-check -q -y afc_lib \
        || echo "Could not remove afc_lib from ${KLIPPY_ENV}; it does no harm there."
done

msg "Removing the Moonraker settings"
sed -i '/^\[include flsun_afc\.conf\]/d' "$MOONRAKER_CONF"
rm -f "${CONFIG_DIR}/flsun_afc.conf"
if [ "$remove_afc" = 1 ]; then
    # Drops the [update_manager afc-software] section (up to the next section).
    # The DeltaKit Updater moves it from moonraker.conf to user.moonraker.conf.
    for conf in "$MOONRAKER_CONF" "${CONFIG_DIR}/user.moonraker.conf"; do
        grep -qs '^\[update_manager afc-software\]' "$conf" || continue
        awk '/^\[update_manager afc-software\]/ { skip = 1; next }
             /^\[/ { skip = 0 }
             !skip' "$conf" > "${conf}.tmp" && mv "${conf}.tmp" "$conf"
    done
    rm -rf "$AFC_DIR"
    [ ! -d "${CONFIG_DIR}/AFC" ] || mv "${CONFIG_DIR}/AFC" "${CONFIG_DIR}/AFC.removed-$(date +%Y%m%d-%H%M%S)"
fi

msg "Removing AFC's lane records from Moonraker"
python3 "${REPO_DIR}/scripts/clear_afc_lane_data.py" http://127.0.0.1:7125 \
    || echo "Could not remove them: delete the T<n> keys of Moonraker's lane_data by hand."

msg "Restarting Moonraker and Klipper"
sudo systemctl restart moonraker
state=$(curl -s -m 5 "http://127.0.0.1:7125/printer/objects/query?print_stats=state" \
    | sed -n 's/.*"state": *"\([a-z]*\)".*/\1/p')
case "$state" in
    printing|paused) echo "A print is $state; Klipper drops AFC at its next restart." ;;
    *) sudo systemctl restart klipper ;;
esac

msg "Done. You can delete ~/FLSUN_AFC now."
