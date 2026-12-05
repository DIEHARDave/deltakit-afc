#!/bin/bash
# Sets up AFC's config for one unit without AFC's menus, using AFC's own
# installer, so every unit type it knows works the same way here. AFC v1.3.0 and
# later have a Python installer (installer/): scripts/afc_setup.py drives it, run
# with $AFC_PYTHON (Python 3.8+, default python3). Older checkouts have the bash
# one (include/*.sh), used below. FLSUN_AFC's install.sh runs this; it can also
# be run by hand:
#
#   scripts/afc_setup.sh <AFC-Klipper-Add-On dir> <printer config dir> \
#                        <klipper dir> <settings file>
#
# The settings file is flsun_afc_unit.conf (see flsun_afc_unit.example.conf).
# <printer config dir>/AFC must not exist yet: AFC's copy helper would ask
# before overwriting each file. install.sh moves an old one aside first.

set -e

AFC_DIR="$(cd "$1" && pwd)"
CONFIG="$(cd "$2" && pwd)"
KLIPPER="$(cd "$3" && pwd)"
SETTINGS="$4"

die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

if [ -f "${AFC_DIR}/installer/install_flow/install.py" ]; then
    exec "${AFC_PYTHON:-python3}" "$(dirname "${BASH_SOURCE[0]}")/afc_setup.py" \
        "$AFC_DIR" "$CONFIG" "$KLIPPER" "$SETTINGS"
fi
[ -f "${AFC_DIR}/include/install_functions.sh" ] \
    || die "${AFC_DIR} has neither AFC's Python installer nor its bash one"
[ ! -e "${CONFIG}/AFC" ] || die "${CONFIG}/AFC already exists"

# key=value lines; # starts a comment. Values are never run as code.
setting() {
    local key="$1" default="$2" value
    value=$(sed -n "s/^[[:space:]]*${key}[[:space:]]*=[[:space:]]*//p" "$SETTINGS" 2>/dev/null \
        | tail -n 1 | sed 's/[[:space:]]*#.*$//; s/[[:space:]]*$//; s/^"\(.*\)"$/\1/')
    printf '%s' "${value:-$default}"
}
bool() {
    case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
        1|true|yes|on) echo True ;;
        0|false|no|off) echo False ;;
        *) die "$2 must be True or False, not '$1'" ;;
    esac
}

cd "$AFC_DIR"
# shellcheck disable=SC1091
source include/constants.sh
for f in colors utils install_functions update_commands buffer_configurations \
         unit_functions emu_templater; do
    # shellcheck disable=SC1090
    source "include/${f}.sh"
done

# Paths (constants.sh assumes ~/klipper and ~/printer_data/config).
afc_path="$AFC_DIR"
klipper_dir="$KLIPPER"
klipper_extra_path="${klipper_dir}/klippy/extras"
printer_config_dir="$CONFIG"
afc_config_dir="${printer_config_dir}/AFC"
afc_file="${afc_config_dir}/AFC.cfg"
moonraker_config_file="${printer_config_dir}/moonraker.conf"
# install.sh links the modules, adds the includes and the Moonraker entry
# itself (printer_upstream.cfg, not printer.cfg, which FLSun's Klipper reads too).
afc_includes=False
git_install=False
test_mode=True
is_snapmaker=False

unit=$(setting UNIT BoxTurtle4)
name=$(setting UNIT_NAME "")
case "$(printf '%s' "$unit" | tr '[:upper:]' '[:lower:]' | tr -d ' _-')" in
    boxturtle|boxturtle4|boxturtle4lane) installation_type="BoxTurtle (4-Lane)"; boxturtle_name="${name:-Turtle_1}" ;;
    boxturtle8|boxturtle8lane|boxturtlepro) installation_type="BoxTurtle (8-Lane)"; boxturtle_name="${name:-Turtle_1}" ;;
    nightowl) installation_type="NightOwl" ;;
    htlf) installation_type="HTLF"; htlf_board_type=$(setting HTLF_BOARD ERB) ;;
    claymore) installation_type="Claymore"; htlf2_board_type=$(setting CLAYMORE_BOARD AFC_Lite) ;;
    quattrobox) installation_type="QuattroBox"
                qb_board_type=$(setting QB_BOARD MMB_2.0); qb_motor_type=$(setting QB_MOTOR NEMA_14) ;;
    openams|ams) installation_type="OpenAMS" ;;
    vivid) installation_type="ViViD" ;;
    emu) installation_type="EMU"; emu_num_lanes=$(setting EMU_LANES 5); emu_board_type=$(setting EMU_BOARD EBB) ;;
    *) die "UNIT=$unit is not one of BoxTurtle4, BoxTurtle8, NightOwl, HTLF, Claymore, QuattroBox, OpenAMS, ViViD, EMU" ;;
esac
check_list() {
    local value="$1" what="$2"; shift 2
    local v; for v in "$@"; do [ "$v" = "$value" ] && return 0; done
    die "$what=$value is not one of: $*"
}
[ "$installation_type" != "HTLF" ] || check_list "$htlf_board_type" HTLF_BOARD "${htlf_board_types[@]}"
[ "$installation_type" != "Claymore" ] || check_list "$htlf2_board_type" CLAYMORE_BOARD "${htlf2_board_types[@]}"
if [ "$installation_type" = "QuattroBox" ]; then
    check_list "$qb_board_type" QB_BOARD "${qb_board_types[@]}"
    check_list "$qb_motor_type" QB_MOTOR "${qb_motor_types[@]}"
fi
if [ "$installation_type" = "EMU" ]; then
    check_list "$emu_num_lanes" EMU_LANES "${emu_num_lanes_options[@]}"
    check_list "$emu_board_type" EMU_BOARD "${emu_board_types[@]}"
fi
case "$boxturtle_name" in *[!A-Za-z0-9_]*) die "UNIT_NAME may only use letters, digits and _" ;; esac

# Same buffer choices as AFC's menu. ViViD and OpenAMS have none by default.
default_buffer=TurtleNeck
# HTLF: AFC's installer points the TurtleNeck pins at an "HTLF_1" board that the
# HTLF templates don't define (their board is ERB or MMB_HTLF).
case "$installation_type" in ViViD|OpenAMS|QuattroBox|EMU|NightOwl|HTLF) default_buffer=None ;; esac
buffer_type=$(setting BUFFER "$default_buffer")
check_list "$buffer_type" BUFFER TurtleNeck TurtleNeckV2 FPS_PSF None

# t1 = the T1's own runout sensor (PE7, shared with FLSun's filament_sensor),
# ramming = no toolhead sensor (the buffer senses the filament reaching the
# extruder), anything else = a pin on any MCU, e.g. ^Turtle_1:TN_ADV.
sensor=$(setting TOOLHEAD_SENSOR t1)
case "$(printf '%s' "$sensor" | tr '[:upper:]' '[:lower:]')" in
    t1) toolhead_sensor="Sensor"; toolhead_sensor_pin="!PE7" ;;
    ramming|buffer) toolhead_sensor="Ramming" ;;
    *) toolhead_sensor="Sensor"; toolhead_sensor_pin="$sensor" ;;
esac
[ "$installation_type" != "OpenAMS" ] || toolhead_sensor="Ramming"

# The T1 has no cutter, purge bucket, kick arm or brush; it forms a tip
# instead and the slicer's prime tower does the purging.
park_macro=$(bool "$(setting PARK True)" PARK)
poop_macro=$(bool "$(setting POOP False)" POOP)
tip_forming=$(bool "$(setting FORM_TIP True)" FORM_TIP)
toolhead_cutter=$(bool "$(setting CUT False)" CUT)
hub_cutter=$(bool "$(setting HUB_CUT False)" HUB_CUT)
kick_macro=$(bool "$(setting KICK False)" KICK)
wipe_macro=$(bool "$(setting WIPE False)" WIPE)

[ -z "$name" ] || case "$installation_type" in BoxTurtle*) ;; *)
    echo "UNIT_NAME only applies to BoxTurtle units; ignored." ;; esac

printf '\033[1;32m==>\033[0m AFC unit: %s, buffer %s, toolhead sensor %s\n' \
    "$installation_type${name:+ ($boxturtle_name)}" "$buffer_type" \
    "$([ "$toolhead_sensor" = Sensor ] && echo "$toolhead_sensor_pin" || echo ramming)"

# No terminal: AFC's pin questions (TurtleNeck/PSF pins) get empty answers, which
# take the defaults. A question about overwriting a file would fail (no answer).
install_afc < <(printf '\n%.0s' 1 2 3 4 5 6 7 8)
