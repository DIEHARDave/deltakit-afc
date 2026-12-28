#!/bin/bash
# Offline check of FLSUN_AFC on any Linux PC (WSL works), without a printer:
# for each unit type it sets up AFC the way install.sh does (afc_setup.sh,
# T1 defaults, serial fill-in, includes in printer_upstream.cfg) on top of
# FLSUN_klipper's printer_upstream.cfg, then runs upstream Klipper in batch
# mode against the T1 mainboard's dictionary and a unit board dictionary.
#
#   tests/check_t1_afc.sh <upstream klipper> <python with Klipper's packages> \
#       <FLSUN_klipper checkout> <AFC-Klipper-Add-On checkout> <stm32 dict> \
#       <rp2040 dict> [<unit>...]
#
# The dicts are out/klipper.dict of any Klipper build of the same version as
# <upstream klipper>, for an STM32 (e.g. stm32h723) and an RP2040. Units
# default to all of them.
set -u
TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(dirname "$TESTS")"
KLIPPER_SRC="$(cd "$1" && pwd)"; PY="$2"
FK="$(cd "$3" && pwd)"; AFC="$(cd "$4" && pwd)"
STM_DICT="$(realpath "$5")"; RP_DICT="$(realpath "$6")"
shift 6
UNITS=("$@")
[ ${#UNITS[@]} -gt 0 ] || UNITS=(BoxTurtle4 BoxTurtle8 NightOwl HTLF Claymore QuattroBox ViViD EMU ramming)
MAIN_DICT="$FK/test/stock_mcu_v0.10.0-439-gdfa5afdf.dict"

fail=0
run_unit() {
    local unit="$1" sensor=t1
    [ "$unit" = ramming ] && { unit=BoxTurtle4; sensor=ramming; }
    local W; W="$(mktemp -d)"
    mkdir -p "$W/home/printer_data/config" "$W/by-id"
    local CFG="$W/home/printer_data/config"
    # Our own copy of Klipper: AFC's installer links modules into it.
    cp -r "$KLIPPER_SRC" "$W/home/klipper-upstream" 2> /dev/null
    rm -rf "$W/home/klipper-upstream/out"
    ln -s "$AFC" "$W/home/AFC-Klipper-Add-On"
    # Klipper's environment as on the T1, with $PY's packages (link_afc.sh adds to it).
    local KPY="$W/home/klippy-env-upstream/bin/python" site
    "$PY" -m venv --without-pip "$W/home/klippy-env-upstream"
    for site in "$W"/home/klippy-env-upstream/lib/python3*/site-packages; do
        "$PY" -c 'import site; print("\n".join(site.getsitepackages()))' > "$site/test_packages.pth"
    done

    # FLSUN_klipper's printer_upstream.cfg (as its test/check_config.sh does).
    export FLSUN_KLIPPER_MCU_VERSION_FILE="$W/mcu_version"
    export FLSUN_KLIPPER_STOCK_SHAPER_FILE="$W/stock_shaper"
    python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$MAIN_DICT" > "$FLSUN_KLIPPER_MCU_VERSION_FILE"
    cp "$FK/test/printer.cfg" "$CFG/printer.cfg"
    : > "$CFG/timelapse.cfg"
    ln -s "$FK/config" "$CFG/flsun_klipper"
    FLSUN_KLIPPER_CONFIG_DIR="$CFG" python3 "$FK/scripts/flsun_klipper_cfg.py" create > /dev/null
    FLSUN_KLIPPER_CONFIG_DIR="$CFG" python3 "$FK/scripts/flsun_klipper_cfg.py" includes
    FLSUN_KLIPPER_KLIPPER_DIR="$W/home/klipper-upstream" python3 "$FK/scripts/flsun_klipper_cfg.py" extras > /dev/null

    # What install.sh does.
    sed "s/^UNIT=.*/UNIT=$unit/; s/^TOOLHEAD_SENSOR=.*/TOOLHEAD_SENSOR=$sensor/" \
        "$REPO/flsun_afc_unit.example.conf" > "$CFG/flsun_afc_unit.conf"
    if ! HOME="$W/home" AFC_PYTHON="$PY" bash "$REPO/scripts/afc_setup.sh" "$W/home/AFC-Klipper-Add-On" "$CFG" \
            "$W/home/klipper-upstream" "$CFG/flsun_afc_unit.conf" > "$W/setup.log" 2>&1; then
        echo "FAIL $1: afc_setup.sh"; tail -n 15 "$W/setup.log"; fail=1; return
    fi
    python3 "$REPO/scripts/t1_defaults.py" macro-vars "$CFG/AFC"
    bash "$REPO/scripts/link_afc.sh" "$W/home"
    ln -s "$REPO/config/flsun_afc.cfg" "$CFG/flsun_afc.cfg"
    python3 "$REPO/scripts/t1_defaults.py" include "$CFG/printer_upstream.cfg" "[include flsun_afc.cfg]"
    if python3 "$REPO/scripts/t1_defaults.py" ready "$CFG/AFC" > /dev/null; then
        echo "FAIL $1: ready before any serial was set"; fail=1
    fi
    # One free Klipper USB board: the serial is filled in.
    : > "$W/by-id/usb-Klipper_stm32h723xx_TEST-if00"
    python3 "$REPO/scripts/t1_defaults.py" serial "$CFG/AFC" "$W/by-id" > "$W/serial.log"
    # Boards it can't pick (several, CAN): a stand-in serial.
    local n=0 f
    for f in "$CFG"/AFC/*.cfg "$CFG"/AFC/mcu/*.cfg; do
        awk '/^(serial|canbus_uuid): *</ { n++; print "serial: /dev/fake-" FILENAME n; next } { print }' \
            "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    done
    if ! python3 "$REPO/scripts/t1_defaults.py" ready "$CFG/AFC" > "$W/ready.log"; then
        if grep -q "has no serial" "$W/ready.log"; then
            echo "FAIL $1: not ready"; cat "$W/ready.log"; fail=1; return
        fi
        # The unit's template has pins the user must fill in. install.sh
        # leaves AFC off then (Klipper would stop on them); that's the check.
        echo "ok   $1 (AFC stays off until set: $(cut -d: -f2- "$W/ready.log" | tr -s ' ' | tr '\n' ';'))"
        [ -n "${KEEP:-}" ] && echo "     kept $W" || rm -rf "$W"
        return
    fi
    python3 "$REPO/scripts/t1_defaults.py" include "$CFG/printer_upstream.cfg" \
        "[include flsun_afc.cfg]" "[include AFC/*.cfg]"
    # Unchanged when run again.
    cp "$CFG/printer_upstream.cfg" "$W/before"
    python3 "$REPO/scripts/t1_defaults.py" include "$CFG/printer_upstream.cfg" \
        "[include flsun_afc.cfg]" "[include AFC/*.cfg]"
    cmp -s "$W/before" "$CFG/printer_upstream.cfg" || { echo "FAIL $1: include not idempotent"; fail=1; }

    # A dictionary for each unit board.
    local dicts=(-d "$MAIN_DICT")
    while read -r mcu kind; do
        if [ "$kind" = rp2040 ]; then dicts+=(-d "$mcu=$RP_DICT"); else dicts+=(-d "$mcu=$STM_DICT"); fi
    done < <(python3 - "$CFG/AFC" "$REPO/scripts" <<'EOF'
import re, sys
sys.path.insert(0, sys.argv[2])
import t1_defaults
files = [t1_defaults.read(f) for f in t1_defaults.afc_cfg_files(sys.argv[1])]
for _, name, _ in t1_defaults.unit_mcus(sys.argv[1]):
    # RP2040 boards (ERB) name their pins gpioN.
    mine = [t for t in files if "[mcu %s]" % name in t
            or re.search(r"^mcu\s*:[^#\n]*\b%s\b" % re.escape(name), t, re.M)]
    print(name, "rp2040" if any("gpio" in t for t in mine) else "stm32")
EOF
)
    # AFC leaves a thread running after klippy exits in batch mode.
    ( cd "$W" && timeout 120 "$KPY" "$W/home/klipper-upstream/klippy/klippy.py" "$CFG/printer_upstream.cfg" \
        -i "$TESTS/commands.gcode" -o "$W/out.serial" -v "${dicts[@]}" -l "$W/klippy.log" ) > /dev/null 2>&1
    local rc=$?
    [ $rc -eq 124 ] && grep -q "^Exiting (print time" "$W/klippy.log" && rc=0
    local problems
    problems=$(grep -E "Unknown command|Error|Traceback|error:" "$W/klippy.log" \
        | grep -vE "action_raise_error|action_respond_info|device-tree|dmi/id|chamber light" || true)
    if [ $rc -ne 0 ] || [ -n "$problems" ]; then
        echo "FAIL $1 (klippy rc $rc)"; echo "$problems" | head -n 20
        grep -m1 -B2 -A12 "Config error\|Traceback" "$W/klippy.log" | head -n 30
        fail=1; return
    fi
    grep -q "flsun_afc: hotend relay follows" "$W/klippy.log" || { echo "FAIL $1: no relay hook"; fail=1; }
    if [ "$sensor" = t1 ]; then
        grep -q "FLSun's filament_sensor no longer pauses" "$W/klippy.log" || { echo "FAIL $1: sensor not shared"; fail=1; }
    else
        ! grep -q "FLSun's filament_sensor no longer pauses" "$W/klippy.log" || { echo "FAIL $1: sensor taken in ramming mode"; fail=1; }
    fi
    grep -q "FLSUN_AFC: hotend relay hook on" "$W/klippy.log" || { echo "FAIL $1: FLSUN_AFC_STATUS"; fail=1; }
    # AFC replaced M104 (no relay_on macro there): the relay (PD6) still goes on
    # with M104 S200 and off with relay_off. Seen in what Klipper sent the mainboard.
    "$PY" "$W/home/klipper-upstream/klippy/parsedump.py" "$MAIN_DICT" "$W/out.serial" > "$W/out.txt" 2>&1
    local oid relay
    oid=$(sed -n 's/^config_digital_out oid=\([0-9]*\) pin=PD6 .*/\1/p' "$W/out.txt")
    relay=$(sed -n "s/^queue_digital_out oid=$oid .*on_ticks=\([0-9]*\).*/\1/p" "$W/out.txt" | tr '\n' ' ')
    [ -n "$oid" ] && [ "$relay" = "1 0 " ] || { echo "FAIL $1: relay commands '$relay'"; fail=1; }
    echo "ok   $1 ($(grep -c '' "$W/klippy.log") log lines$(sed 's/^/; /' "$W/serial.log" | tr -d '\n'))"
    [ -n "${KEEP:-}" ] && echo "     kept $W" || rm -rf "$W"
}

for u in "${UNITS[@]}"; do run_unit "$u"; done
exit $fail
