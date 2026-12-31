<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo/deltakit-afc-logo-dark.png">
    <img src="docs/logo/deltakit-afc-logo.png" alt="DeltaKit AFC logo: a delta printer with a afc badge" width="520">
  </picture>
</p>

# DeltaKit AFC (deltakit-afc)

> **Parts:** the printers, boards, readers and other gear that go with this project are listed at [projects.die-hard.net/gear](https://projects.die-hard.net/gear) (Amazon affiliate links).

> **Part of DeltaKit:** the whole family for FLSun printers is at [projects.die-hard.net/deltakit](https://projects.die-hard.net/deltakit).

*Formerly FLSUN_AFC. Part of DeltaKit, the plugin family for FLSun printers. Folder, plugin and macro names on the printer are unchanged.*

> **Easiest install: use [DeltaKit Updater](https://github.com/DIEHARDave/deltakit-updater).** Install DeltaKit Updater once, then turn on `flsun_afc` in its **PLUGINS** window (a button in Mainsail's and Fluidd's Macros panel). It installs this plugin, keeps it updated and can remove it again. It needs `flsun_klipper` and `flsun_moonraker`: turn them on at the same time and DeltaKit Updater installs them in the right order. The manual steps under [Install](#install) still work.

Runs the full [AFC-Klipper-Add-On](https://github.com/AFCProject/AFC-Klipper-Add-On)
(Armored Turtle / AFC Project) on the FLSun T1, S1 and V400 (T1 Pro and S1 Pro too), so any
filament changer AFC supports can feed them: BoxTurtle (4 or 8 lanes), NightOwl, HTLF,
Claymore, QuattroBox, OpenAMS, ViViD and EMU.

> **Status: experimental.** Checked offline for every unit type (upstream
> Klipper in batch mode with the T1's config; see [Tests](#tests)). It hasn't run
> with a real unit on any of them yet. **Testers wanted:** if you have an AFC unit
> and a T1, S1 or V400, please try it and report in the issues, good or bad (unit type, what worked,
> `FLSUN_AFC_STATUS` output, the AFC part of klippy.log).

DeltaKit AFC installs AFC itself, unchanged, from the AFC Project's repository and
uses AFC's own install functions for the unit config. On top of that it adds what
the T1 needs:

- **Hotend relay.** The T1's hotend heater is powered through a relay (PD6).
  DeltaKit Klipper switches it on in its M104/M109/SET_HEATER_TEMPERATURE macros,
  but AFC replaces M104/M109 and sets temperatures directly, so the hotend
  wouldn't heat during a lane change. `[flsun_afc]` switches the relay on for every
  extruder target above 0.
- **The T1's filament sensor as AFC's toolhead sensor.** AFC can use the T1's own
  runout sensor (PE7) as `pin_tool_start`. The pin stays shared with FLSun's
  `filament_sensor`, so macros and screens that read it keep working, but only AFC
  reacts to a runout (infinite spool, lane change, pause).
- **Loading while paused.** When you load a lane while the print is paused, the
  head stays parked and AFC keeps the saved position for `RESUME`. Without this,
  AFC goes back to the print after the load: the hot nozzle waits on the part,
  and `RESUME` prints on too high and almost without filament.
- **Upstream Klipper only.** AFC's include goes into `printer_upstream.cfg`, not
  `printer.cfg`, because FLSun's own Klipper (Python 3.7, 2022) reads `printer.cfg`
  too and can't load AFC. Switching back to stock Klipper keeps working.
- **T1 defaults.** The T1 has no cutter, purge bucket, kick arm or brush: AFC
  forms a tip on unload and the slicer's prime tower purges. AFC parks at the
  front edge of the bed (0, -120) with a 5 mm z hop.
- **Unit serial.** When the unit's board is plugged in by USB, install.sh fills in
  its `/dev/serial/by-id/usb-Klipper_...` path. AFC is only switched on once every
  unit board has a serial or CAN UUID and no option is left at one of AFC's
  `<placeholder>` values (some templates, e.g. Claymore and QuattroBox, leave
  pins for you to fill in), so the T1 keeps printing until the unit is ready.
- AFC's Klipper modules are linked again before each Klipper start, so an AFC
  update that adds a module needs no reinstall.

## Requirements

- [DeltaKit Klipper](https://github.com/DIEHARDave/deltakit-klipper): upstream Klipper
  on the T1 (AFC needs Python 3.8+ and a current Klipper). Mainboard flashing isn't
  needed. Use a version newer than v0.7.0: up to v0.7.0, a print paused from the
  screen or by a runout doesn't park and can't be resumed once AFC is on.
- [DeltaKit Moonraker](https://github.com/DIEHARDave/deltakit-moonraker) (needed by
  DeltaKit Klipper).
- The unit's board, flashed with Klipper and connected to the T1's USB port (see
  [Unit firmware](#unit-firmware)).

## Install

With [DeltaKit Updater](https://github.com/DIEHARDave/deltakit-updater): turn on
**DeltaKit AFC** in the PLUGINS window.

Or over SSH as `pi`:

```sh
git clone https://github.com/DIEHARDave/deltakit-afc.git ~/FLSUN_AFC
~/FLSUN_AFC/install.sh
```

The first run writes `~/printer_data/config/flsun_afc_unit.conf` (a BoxTurtle with
4 lanes) and sets up `~/printer_data/config/AFC` from it.

### Another unit

Edit `flsun_afc_unit.conf` (Mainsail/Fluidd config editor), then run:

```sh
~/FLSUN_AFC/install.sh --setup
```

The old AFC folder is kept as `AFC.backup-<date>`. The file lists every option;
the main ones:

| Setting | Values |
| --- | --- |
| `UNIT` | `BoxTurtle4`, `BoxTurtle8`, `NightOwl`, `HTLF`, `Claymore`, `QuattroBox`, `OpenAMS`, `ViViD`, `EMU` |
| `BUFFER` | `TurtleNeck`, `TurtleNeckV2`, `FPS_PSF`, `None` |
| `TOOLHEAD_SENSOR` | `t1` (the T1's runout sensor), `ramming` (no sensor, the buffer senses the extruder), or a pin |
| `PARK`, `FORM_TIP`, `CUT`, `POOP`, `KICK`, `WIPE` | `True` / `False` |

`~/FLSUN_AFC/install.sh --menu` runs AFC's own installer menus instead (over SSH;
it installs `crudini` and `jq` first). DeltaKit AFC then moves AFC's include out of
`printer.cfg`.

Running `install.sh` again without an option keeps your AFC config: it only
renews the links and includes and fills in a missing serial.

## Unit firmware

The unit's board runs Klipper firmware of the same Klipper as the T1's upstream
Klipper. See its version with `git -C ~/klipper-upstream describe --tags` (on the
T1) and build the firmware from that Klipper on a PC, following AFC's docs for
your board (afcproject.dev). The T1 has no firmware toolchain.

Plug the board into the T1's USB port and run `~/FLSUN_AFC/install.sh`. It fills
in the serial when exactly one Klipper USB device is free and exactly one unit
board has none. For CAN, or units with several boards (ViViD, EMU), set `serial:`
or `canbus_uuid:` in the `[mcu ...]` sections under `AFC/` yourself. install.sh
lists what is still missing, including options left at a `<placeholder>`. Run it
again when they are set to switch AFC on.

## Toolhead sensor

With `TOOLHEAD_SENSOR=t1`, AFC loads until the filament reaches the T1's runout
sensor, then moves it `tool_stn` mm further, with the extruder, to the nozzle.
`tool_stn` in `AFC/AFC_Hardware.cfg` (`[AFC_extruder extruder]`) is the filament
path from the sensor's switch point to the nozzle tip. The default, 72 mm, fits
the T1; check it if loads stop short or ooze. `tool_stn_unload` is how far to
pull back on unload so the sensor clears. See afcproject.dev, "Toolhead", for the details, then run
`CALIBRATE_AFC` for the bowden length.

`FLSUN_AFC_STATUS` in the console shows whether the relay hook is active and
whether AFC uses the T1 sensor.

## Updates

Moonraker's update manager gets two entries: `afc-software` (AFC itself, the
entry AFC's own installer writes) and `flsun_afc`.

AFC is cloned from `main`. `install.sh --setup` drives AFC's own installer:
the Python one of AFC v1.3.0 and later, or the bash one of older checkouts.
To clone another branch or a tag, set `AFC_BRANCH` in `flsun_afc_unit.conf`
before installing (a tag gets no `afc-software` entry: Moonraker only follows
branches).

If you installed while DeltaKit AFC pinned AFC to v1.2.0 (5 December 2026), your
AFC has no `afc-software` entry. To follow `main` again:
`git -C ~/AFC-Klipper-Add-On checkout main && git -C ~/AFC-Klipper-Add-On pull`,
then run `~/FLSUN_AFC/install.sh` (it adds the entry back).

Newer AFC versions keep part of their code in a Python package, `afc_lib`, and
Klipper doesn't start when it can't find it. `scripts/link_afc.sh` runs before
every Klipper start and makes it known to Klipper's Python environment, so an AFC
update from Moonraker needs nothing else. Update `flsun_afc` before
`afc-software`: DeltaKit AFC versions before this change don't know `afc_lib`.

## Uninstall

```sh
~/FLSUN_AFC/uninstall.sh              # AFC off; config and AFC clone kept
~/FLSUN_AFC/uninstall.sh --remove-afc # also delete ~/AFC-Klipper-Add-On
```

`uninstall.sh` removes the includes, module links, `afc_lib` from Klipper's
Python environment, the systemd drop-in and update entries, and AFC's lane
records (T0, T1, ...) from Moonraker's `lane_data`, so screens and slicers stop
showing AFC's lanes. The AFC config is kept (as `AFC.removed-<date>` with
`--remove-afc`).

## Tests

`tests/check_t1_afc.sh` runs on any Linux PC (WSL works). For each unit type it
does what install.sh does on top of DeltaKit Klipper's `printer_upstream.cfg`, then
runs upstream Klipper in batch mode against the T1 mainboard's dictionary and a
unit board dictionary. It checks that the config loads, that the T1 sensor is
shared (or not, with `ramming`), and that AFC's M104 switches the hotend relay
on in the commands sent to the mainboard.

```sh
tests/check_t1_afc.sh ~/klipper-upstream ~/klippy-env-upstream/bin/python \
    ../FLSUN_klipper ../AFC-Klipper-Add-On stm32h723.dict rp2040.dict
```

`tests/pause_load_test.py` prints a small file on the same setup with a 4-lane
BoxTurtle, whose filament `tests/t1_sim.py` stands in for. It pauses (from the
screen, in the file, by a runout), loads a lane, resumes, and checks every move:
the head stays up during the load, and the print goes on at the right height with
filament. It also covers infinite spool and a cancel after such a load.

```sh
tests/pause_load_test.py ~/klipper-upstream ~/klippy-env-upstream/bin/python \
    ../FLSUN_klipper ../AFC-Klipper-Add-On stm32h723.dict
```

`tests/afc_lib_test.sh` installs, updates and uninstalls DeltaKit AFC in a
temporary home folder, with an AFC commit from before `afc_lib` and one with it,
and checks that Klipper's Python finds it at each step.

```sh
tests/afc_lib_test.sh ~/klipper-upstream ../AFC-Klipper-Add-On <old commit> <new commit>
```

## License

GPLv3, like AFC-Klipper-Add-On and Klipper.
