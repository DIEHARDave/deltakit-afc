# FLSUN_AFC: makes the AFC-Klipper-Add-On work on the FLSun T1 / T1 Pro
# (upstream Klipper from FLSUN_klipper).
#
# - Hotend relay: relay PD6 powers the hotend heater. FLSun's Klipper switched
#   it on whenever the extruder got a target; FLSUN_klipper does that with
#   M104/M109/SET_HEATER_TEMPERATURE macros. AFC replaces M104/M109 and sets
#   temperatures directly in Python, past those macros, so the hotend would
#   never heat. This switches the relay on for every target above 0.
# - T1 filament sensor: AFC may use the T1's own runout sensor (PE7) as its
#   toolhead sensor (pin_tool_start). The pin is shared with FLSun's
#   [filament_switch_sensor filament_sensor], which macros and screens still
#   read, and that sensor's own runout handling is switched off so only AFC
#   reacts to a runout.
# - Loading a lane while the print is paused: see _restore_pos.
#
# Copyright (C) 2026 DIEHARDave
# This file may be distributed under the terms of the GNU GPLv3 license.

import logging


def _pin_name(desc):
    """'^!PE7' / 'mcu:PE7' -> 'mcu:PE7'; None for no pin or 'buffer'."""
    if not desc:
        return None
    desc = desc.strip().lstrip("^~!").strip()
    if not desc or desc.lower() in ("buffer", "unknown", "none"):
        return None
    if ":" not in desc:
        desc = "mcu:" + desc
    chip, pin = [s.strip() for s in desc.split(":", 1)]
    return "%s:%s" % (chip, pin.lstrip("^~!").strip())


class FlsunAFC:
    def __init__(self, config):
        self.printer = config.get_printer()
        self.relay_name = config.get("relay_pin", "relay_pin")
        self.hotend_relay = config.getboolean("hotend_relay", True)
        self.sensor_pin = config.get("sensor_pin", "PE7")
        self.sensor_name = config.get("filament_sensor", "filament_sensor")
        self.relay = None
        self.relay_hooked = False
        self.sensor_shared = False
        # FLSun's sensor section loads before AFC's, so AFC's pin_tool_start
        # on the same pin needs this. Harmless when AFC doesn't use it.
        self.printer.lookup_object("pins").allow_multi_use_pin(self.sensor_pin)
        self.printer.register_event_handler("klippy:connect",
                                            self._handle_connect)
        gcode = self.printer.lookup_object("gcode")
        gcode.register_command("FLSUN_AFC_STATUS", self.cmd_FLSUN_AFC_STATUS,
                               desc=self.cmd_FLSUN_AFC_STATUS_help)

    def _handle_connect(self):
        if self.hotend_relay:
            self._hook_relay()
        self._share_sensor()
        self._hook_restore_pos()

    # --- Loading while paused -------------------------------------------------

    def _hook_restore_pos(self):
        self.afc = self.printer.lookup_object("AFC", None)
        if self.afc is not None:
            self.afc_restore_pos = self.afc.restore_pos
            self.afc.restore_pos = self._restore_pos

    def _restore_pos(self, move_z_first=True):
        # AFC goes back to the print after every tool change, also after one
        # made while the print is paused. The nozzle would wait on the part,
        # and RESUME would have no position left: too high and in M82, so
        # almost without filament. Keep the position for RESUME, which AFC
        # restores once the print is no longer paused.
        if self.afc.function.is_paused():
            if self.afc.current_state != "Error":
                self.afc.current_state = type(self.afc.current_state).IDLE
            return
        self.afc_restore_pos(move_z_first)

    # --- Hotend relay ---------------------------------------------------------

    def _hook_relay(self):
        self.relay = self.printer.lookup_object(
            "output_pin " + self.relay_name, None)
        extruder = self.printer.lookup_object("extruder", None)
        if self.relay is None or extruder is None:
            logging.info("flsun_afc: no [output_pin %s] or [extruder]; "
                         "hotend relay hook not installed", self.relay_name)
            return
        heater = extruder.get_heater()
        orig_set_temp = heater.set_temp

        def set_temp(degrees):
            orig_set_temp(degrees)
            if degrees and degrees > 0.5:
                self._relay_on()
        heater.set_temp = set_temp
        self.relay_hooked = True
        logging.info("flsun_afc: hotend relay follows the extruder target")

    def _relay_on(self):
        relay = self.relay
        if relay.get_status(None).get("value", 0.) >= 0.5:
            return
        # In G-code order, as SET_PIN (relay_on) does; set_temperature()
        # already synchronizes with the toolhead the same way.
        relay.gcrq.queue_gcode_request(1.)

    # --- T1 filament sensor -----------------------------------------------------

    def _afc_uses_sensor(self):
        want = _pin_name(self.sensor_pin)
        for name, obj in self.printer.lookup_objects("AFC_extruder"):
            if _pin_name(getattr(obj, "tool_start", None)) == want:
                return name
        return None

    def _share_sensor(self):
        user = self._afc_uses_sensor()
        if user is None:
            return
        sensor = self.printer.lookup_object(
            "filament_switch_sensor " + self.sensor_name, None)
        if sensor is None:
            return
        helper = sensor.runout_helper
        helper.runout_pause = False
        helper.runout_gcode = None
        helper.insert_gcode = None
        self.sensor_shared = True
        logging.info("flsun_afc: [%s] uses %s; FLSun's filament_sensor no "
                     "longer pauses on runout (AFC does)", user,
                     self.sensor_pin)

    def get_status(self, eventtime):
        return {"relay_hook": self.relay_hooked,
                "afc_owns_sensor": self.sensor_shared}

    cmd_FLSUN_AFC_STATUS_help = "Show what FLSUN_AFC changed for AFC"

    def cmd_FLSUN_AFC_STATUS(self, gcmd):
        gcmd.respond_info(
            "FLSUN_AFC: hotend relay hook %s; T1 filament sensor (%s) %s"
            % ("on" if self.relay_hooked else "off", self.sensor_pin,
               "used by AFC as its toolhead sensor" if self.sensor_shared
               else "not used by AFC"))


def load_config(config):
    return FlsunAFC(config)
