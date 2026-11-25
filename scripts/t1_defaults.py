#!/usr/bin/env python3
"""T1 values for a freshly set up AFC config (afc_setup.sh), and the include
lines in printer_upstream.cfg.

  t1_defaults.py macro-vars <AFC dir>   T1 park position etc. in AFC_Macro_Vars.cfg
  t1_defaults.py include <printer_upstream.cfg> <line>...
                                        add the lines above SAVE_CONFIG (once)
  t1_defaults.py remove <cfg> <line>... remove the lines
  t1_defaults.py serial <AFC dir>       fill in the unit board's USB serial
                                        (one board without one, one free
                                        Klipper USB device)
  t1_defaults.py ready <AFC dir>        exit 1 while a unit board has no
                                        serial or CAN UUID

Runs on Python 3.7 (FLSun's) and newer.
"""
import os
import re
import sys

SAVE_MARK = "#*# <---------------------- SAVE_CONFIG ---------------------->"

# section -> {variable: value}. The T1 Pro's bed is round (print_radius 133,
# centre 0,0). Park at the front edge, away from most parts, with a z hop.
MACRO_VARS = {
    "gcode_macro _AFC_PARK_VARS": {
        "variable_park_loc_xy": "0, -120",
        "variable_z_hop": "5",
    },
}


def read(path):
    with open(path) as f:
        return f.read()


def write(path, text):
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        f.write(text)
    os.replace(tmp, path)


def set_vars(text, section, values):
    out, current, done = [], None, set()
    for line in text.split("\n"):
        m = re.match(r"^\[([^\]]+)\]", line)
        if m:
            current = m.group(1).strip()
        elif current == section:
            m = re.match(r"^(\s*)(variable_\w+)(\s*:\s*)([^#]*?)(\s*#.*)?$", line)
            if m and m.group(2) in values:
                line = "%s%s%s%s%s" % (m.group(1), m.group(2), m.group(3),
                                        values[m.group(2)], m.group(5) or "")
                done.add(m.group(2))
        out.append(line)
    missing = set(values) - done
    if missing:
        print("note: not in [%s]: %s" % (section, ", ".join(sorted(missing))))
    return "\n".join(out)


def cmd_macro_vars(afc_dir):
    path = os.path.join(afc_dir, "AFC_Macro_Vars.cfg")
    text = read(path)
    for section, values in MACRO_VARS.items():
        text = set_vars(text, section, values)
    write(path, text)


def cmd_include(path, lines):
    """Puts the lines, in this order, above SAVE_CONFIG. Nothing changes
    when they are all there in this order already."""
    text = read(path)
    rows = text.split("\n")
    where = [i for l in lines for i, r in enumerate(rows) if r.strip() == l]
    if len(where) == len(lines) and where == sorted(where):
        return
    rows = [r for r in rows if r.strip() not in lines]
    at = next((i for i, l in enumerate(rows) if l.startswith(SAVE_MARK)), None)
    new = list(lines)
    block = new + [""]
    if at is None:
        if rows and rows[-1] == "":
            rows.pop()
        rows += [""] + new + [""]
    else:
        rows[at:at] = block
    write(path, "\n".join(rows))


def cmd_remove(path, lines):
    text = read(path)
    rows = [l for l in text.split("\n") if l.strip() not in lines]
    if rows != text.split("\n"):
        write(path, "\n".join(rows))


MCU_RE = re.compile(r"^\[mcu\s+([^\]]+)\]")
CONN_RE = re.compile(r"^(serial|canbus_uuid)\s*:\s*(.*?)\s*(#.*)?$")


def afc_cfg_files(afc_dir):
    files = []
    for sub in ("", "mcu"):
        d = os.path.join(afc_dir, sub)
        if os.path.isdir(d):
            files += sorted(os.path.join(d, f) for f in os.listdir(d)
                            if f.endswith(".cfg"))
    return files


def unit_mcus(afc_dir):
    """[(file, mcu name, connection or None)] for every [mcu x] section.
    A placeholder such as <insert serial> counts as no connection."""
    found = []
    for path in afc_cfg_files(afc_dir):
        current = None
        for line in read(path).split("\n"):
            m = MCU_RE.match(line)
            if m:
                current = [path, m.group(1).strip(), None]
                found.append(current)
                continue
            if line.startswith("["):
                current = None
            elif current is not None:
                m = CONN_RE.match(line)
                if m and m.group(2) and "<" not in m.group(2):
                    current[2] = "%s: %s" % (m.group(1), m.group(2))
    return [tuple(f) for f in found]


def klipper_usb_devices(by_id="/dev/serial/by-id"):
    try:
        names = sorted(os.listdir(by_id))
    except OSError:
        return []
    return [os.path.join(by_id, n) for n in names if n.startswith("usb-Klipper_")]


def set_serial(path, mcu, device):
    out, current = [], None
    for line in read(path).split("\n"):
        m = MCU_RE.match(line)
        if m:
            current = m.group(1).strip()
            out.append(line)
            if current == mcu:
                out.append("serial: %s" % device)
            continue
        if line.startswith("["):
            current = None
        elif current == mcu and CONN_RE.match(line):
            line = "#" + line
        out.append(line)
    write(path, "\n".join(out))


def cmd_serial(afc_dir, by_id="/dev/serial/by-id"):
    """Fills in the USB serial of the unit's board when exactly one board is
    missing one and exactly one unused Klipper USB device is plugged in."""
    mcus = unit_mcus(afc_dir)
    used = set(c.split(":", 1)[1].strip() for _, _, c in mcus if c)
    free = [d for d in klipper_usb_devices(by_id) if d not in used]
    todo = [(p, n) for p, n, c in mcus if c is None]
    if len(todo) == 1 and len(free) == 1:
        set_serial(todo[0][0], todo[0][1], free[0])
        print("[mcu %s] serial: %s (in %s)" % (todo[0][1], free[0],
                                              os.path.basename(todo[0][0])))


# An option still set to one of AFC's template placeholders, e.g.
# "pin_tool_start: <enter_pin>" or "advance_pin: <insert_advance_pin>".
PLACEHOLDER_RE = re.compile(r"^(\w+)\s*[:=]\s*[^#]*<[A-Za-z][A-Za-z0-9_ ./-]*>")


def placeholders(afc_dir):
    found = []
    for path in afc_cfg_files(afc_dir):
        section = None
        for line in read(path).split("\n"):
            m = re.match(r"^\[([^\]]+)\]", line)
            if m:
                section = m.group(1).strip()
                continue
            m = PLACEHOLDER_RE.match(line)
            if m and m.group(1) not in ("serial", "canbus_uuid"):
                found.append((path, section, line.strip()))
    return found


def cmd_ready(afc_dir):
    """Exit 0 when every unit board has a serial or CAN UUID and no option
    is a template placeholder; else list what's missing and exit 1."""
    missing = [(p, n) for p, n, c in unit_mcus(afc_dir) if c is None]
    for p, n in missing:
        print("[mcu %s] in %s has no serial yet" % (n, os.path.relpath(p, afc_dir)))
    todo = placeholders(afc_dir)
    for p, s, line in todo:
        print("[%s] in %s: %s" % (s, os.path.relpath(p, afc_dir), line))
    sys.exit(1 if missing or todo else 0)


def main():
    if len(sys.argv) >= 3 and sys.argv[1] == "macro-vars":
        cmd_macro_vars(sys.argv[2])
    elif len(sys.argv) >= 3 and sys.argv[1] == "serial":
        cmd_serial(*sys.argv[2:4])
    elif len(sys.argv) >= 3 and sys.argv[1] == "ready":
        cmd_ready(sys.argv[2])
    elif len(sys.argv) >= 4 and sys.argv[1] == "include":
        cmd_include(sys.argv[2], sys.argv[3:])
    elif len(sys.argv) >= 4 and sys.argv[1] == "remove":
        cmd_remove(sys.argv[2], sys.argv[3:])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
