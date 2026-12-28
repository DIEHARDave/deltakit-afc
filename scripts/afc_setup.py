#!/usr/bin/env python3
"""Set up AFC's config for one unit without AFC's menus (AFC v1.3.0 and later).

AFC v1.3.0 replaced its bash installer with a Python package (installer/ in the
AFC-Klipper-Add-On checkout). This script fills that package's UnitSelection
from flsun_afc_unit.conf and calls its own install_afc(), so every unit type
AFC's installer knows is set up the same way here. scripts/afc_setup.sh runs it
for a checkout that has installer/:

    python3 scripts/afc_setup.py <AFC-Klipper-Add-On dir> <printer config dir> \\
                                 <klipper dir> <settings file>

<printer config dir>/AFC must not exist yet (install.sh moves an old one aside).
Needs Python 3.8 or newer, like AFC's installer.
"""
import re
import sys
from pathlib import Path


def die(msg):
    sys.stderr.write(f"\033[1;31mERROR:\033[0m {msg}\n")
    sys.exit(1)


if len(sys.argv) != 5:
    die("usage: afc_setup.py <AFC dir> <printer config dir> <klipper dir> <settings file>")
if sys.version_info < (3, 8):
    die("AFC's installer needs Python 3.8 or newer")

AFC_DIR = Path(sys.argv[1]).resolve()
CONFIG = Path(sys.argv[2]).resolve()
KLIPPER = Path(sys.argv[3]).resolve()
SETTINGS = Path(sys.argv[4])

if not (AFC_DIR / "installer" / "install_flow" / "install.py").is_file():
    die(f"{AFC_DIR} has no Python installer (installer/); use scripts/afc_setup.sh")
if (CONFIG / "AFC").exists():
    die(f"{CONFIG / 'AFC'} already exists")

sys.path.insert(0, str(AFC_DIR))
# AFC's own installer package, from the checkout above.
from installer.install_flow import install as afc_install  # noqa: E402
from installer.install_flow.install import InstallOptions, install_afc  # noqa: E402
from installer.platform_core import fsops  # noqa: E402
from installer.platform_core.console import Console, Prompter  # noqa: E402
from installer.platform_core.context import Context  # noqa: E402
from installer.platform_core.errors import InstallerExit  # noqa: E402
from installer.platform_core.system import CommandRunner  # noqa: E402
from installer.platform_core.toggles import default_toggles  # noqa: E402
from installer.unit_registry import options as afc_options  # noqa: E402
from installer.unit_registry.naming import valid_unit_name  # noqa: E402
from installer.unit_registry.registry import unit_for  # noqa: E402
from installer.unit_registry.selection import UnitSelection  # noqa: E402


# --- Settings: key=value lines, # starts a comment. Never run as code. --------------
def read_settings(path):
    values = {}
    try:
        lines = path.read_text().splitlines()
    except OSError:
        lines = []
    for line in lines:
        line = re.sub(r"\s*#.*$", "", line).strip()
        if "=" not in line:
            continue
        key, value = line.split("=", 1)
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] == '"':
            value = value[1:-1]
        values[key.strip()] = value
    return values


settings = read_settings(SETTINGS)


def setting(key, default=""):
    return settings.get(key) or default


def boolean(key, default):
    value = setting(key, default).lower()
    if value in ("1", "true", "yes", "on"):
        return True
    if value in ("0", "false", "no", "off"):
        return False
    die(f"{key} must be True or False, not '{setting(key)}'")


def choice(key, value, allowed):
    allowed = [str(a) for a in allowed]
    if str(value) not in allowed:
        die(f"{key}={value} is not one of: {' '.join(allowed)}")
    return value


# --- Unit ---------------------------------------------------------------------------
UNITS = {
    "boxturtle": "BoxTurtle (4-Lane)", "boxturtle4": "BoxTurtle (4-Lane)",
    "boxturtle4lane": "BoxTurtle (4-Lane)",
    "boxturtle8": "BoxTurtle (8-Lane)", "boxturtle8lane": "BoxTurtle (8-Lane)",
    "boxturtlepro": "BoxTurtle (8-Lane)",
    "nightowl": "NightOwl", "htlf": "HTLF", "claymore": "Claymore",
    "quattrobox": "QuattroBox", "openams": "OpenAMS", "ams": "OpenAMS",
    "vivid": "ViViD", "emu": "EMU",
}
unit_key = re.sub(r"[ _-]", "", setting("UNIT", "BoxTurtle4").lower())
if unit_key not in UNITS:
    die(f"UNIT={setting('UNIT')} is not one of BoxTurtle4, BoxTurtle8, NightOwl, HTLF, "
        "Claymore, QuattroBox, OpenAMS, ViViD, EMU")
unit = unit_for(UNITS[unit_key])
if unit is None:
    die(f"this AFC checkout doesn't know the unit type {UNITS[unit_key]}")

sel = UnitSelection(installation_type=unit.display_name)
sel.unit_name = unit.default_name if not unit.display_name.startswith("BoxTurtle") \
    else "Turtle_1"
unit.on_select(sel)

name = setting("UNIT_NAME")
if name:
    if not valid_unit_name(name):
        die("UNIT_NAME may only use letters, digits, _ and -")
    sel.unit_name = name
    sel.turtle_renamed = True

itype = sel.installation_type
if itype == "NightOwl":
    sel.nightowl_board_type = choice("NIGHTOWL_BOARD", setting("NIGHTOWL_BOARD", "ERB_2.0"),
                                     afc_options.NIGHTOWL_BOARD_TYPES)
elif itype == "HTLF":
    sel.htlf_board_type = choice("HTLF_BOARD", setting("HTLF_BOARD", "ERB"),
                                 afc_options.HTLF_BOARD_TYPES)
elif itype == "Claymore":
    sel.claymore_board_type = choice("CLAYMORE_BOARD", setting("CLAYMORE_BOARD", "AFC_Lite"),
                                     afc_options.CLAYMORE_BOARD_TYPES)
elif itype == "QuattroBox":
    sel.qb_board_type = choice("QB_BOARD", setting("QB_BOARD", "MMB_2.0"),
                               afc_options.QB_BOARD_TYPES)
    sel.qb_motor_type = choice("QB_MOTOR", setting("QB_MOTOR", "NEMA_14"),
                               afc_options.QB_MOTOR_TYPES)
elif itype == "EMU":
    sel.emu_board_type = choice("EMU_BOARD", setting("EMU_BOARD", "EBB"),
                                afc_options.EMU_BOARD_TYPES)
    lanes = (afc_options.EMU_EMB_C_LANE_OPTIONS if sel.emu_board_type == "EMB_C"
             else afc_options.EMU_LANE_OPTIONS)
    sel.emu_num_lanes = int(choice("EMU_LANES", setting("EMU_LANES", "5"), lanes))

# --- Toolhead sensor ------------------------------------------------------------------
# t1 = the T1's own runout sensor (PE7, shared with FLSun's filament_sensor),
# ramming = no toolhead sensor (the buffer senses the filament reaching the
# extruder), anything else = a pin on any MCU, e.g. ^Turtle_1:TN_ADV.
sensor = setting("TOOLHEAD_SENSOR", "t1")
if sensor.lower() == "t1":
    sel.toolhead_sensor, sel.toolhead_sensor_pin = "Sensor", "!PE7"
elif sensor.lower() in ("ramming", "buffer"):
    sel.toolhead_sensor = "Ramming"
else:
    sel.toolhead_sensor, sel.toolhead_sensor_pin = "Sensor", sensor
if itype == "OpenAMS":
    sel.toolhead_sensor = "Ramming"

# --- Buffer ---------------------------------------------------------------------------
# Default: TurtleNeck for BoxTurtle, none for the others. Claymore's template
# already has its buffer (Claymore_buffer on the board's ADV/TRL pins); choosing
# TurtleNeck would overwrite it with ^Claymore_1:TN_ADV, which that board doesn't
# define. HTLF: AFC's TurtleNeck pins point at a board the HTLF templates don't
# define either. OpenAMS and ViViD keep what their on_select() chose.
BUFFERS = ("TurtleNeck", "TurtleNeckV2", "TurtleNeck2Remastered", "Compensator", "FPS_PSF",
           "None")
buffer = setting("BUFFER")
if buffer:
    sel.buffer_type = choice("BUFFER", buffer, BUFFERS)
elif itype not in ("OpenAMS", "ViViD"):
    sel.buffer_type = "TurtleNeck" if itype.startswith("BoxTurtle") else "None"
elif sel.buffer_type == "Unknown":
    sel.buffer_type = "None"

# --- Toggles --------------------------------------------------------------------------
# The T1 has no cutter, purge bucket, kick arm or brush; it forms a tip instead
# and the slicer's prime tower does the purging. install.sh adds the includes
# itself (printer_upstream.cfg, not printer.cfg, which FLSun's Klipper reads too).
toggles = default_toggles()
toggles.update({
    "afc_includes": False,
    "park_macro": boolean("PARK", "True"),
    "poop_macro": boolean("POOP", "False"),
    "tip_forming": boolean("FORM_TIP", "True"),
    "toolhead_cutter": boolean("CUT", "False"),
    "hub_cutter": boolean("HUB_CUT", "False"),
    "kick_macro": boolean("KICK", "False"),
    "wipe_macro": boolean("WIPE", "False"),
    "tip_cut_servo": False,
})


class NoTerminal(Prompter):
    """Answers for a run without a terminal: blank (the default) for pin questions,
    and no answer to "replace this file?" (the file is skipped)."""

    def ask(self, prompt):
        if prompt == getattr(fsops, "_CHOICE_PROMPT", None):
            return None
        return ""


# Newer AFC would now run "pip install -e lib" in ~/klippy-env, FLSun's own Klipper
# environment. scripts/link_afc.sh makes afc_lib known to upstream Klipper's.
if hasattr(afc_install, "install_afc_lib"):
    afc_install.install_afc_lib = lambda *args, **kwargs: None

ctx = Context.create(
    afc_path=AFC_DIR,
    printer_config_dir=CONFIG,
    klipper_dir=KLIPPER,
    git_install=False,
    test_mode=True,
)
print("\033[1;32m==>\033[0m AFC unit: {}{}, buffer {}, toolhead sensor {}".format(
    itype, f" ({sel.unit_name})", sel.buffer_type,
    sel.toolhead_sensor_pin if sel.toolhead_sensor == "Sensor" else "ramming"))
try:
    message = install_afc(ctx, Console(), NoTerminal(), CommandRunner(),
                          InstallOptions(selection=sel, toggles=toggles))
except InstallerExit as exc:
    die(f"AFC's installer stopped ({exc})")
except ValueError as exc:
    die(str(exc))
print(message.split("\nYou may now quit")[0].rstrip())
