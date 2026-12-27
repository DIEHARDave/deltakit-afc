# Test-only Klipper module of pause_load_test.py ([t1_sim]). Klipper runs in
# batch mode there: no sensor ever reports, homing moves of a lane never
# trigger, and the first G-code error ends it.
#
# - Filament of a BoxTurtle's lanes. `tip` is how far a lane's filament end is
#   past its prep sensor (mm), None without a spool. AFC's lane moves, and the
#   extruder's while a lane is synced to it, move it; a lane's homing move
#   stops where the sensor would change. The lane's prep and load sensors, the
#   hub switch and the T1's filament sensor (AFC's tool_start) follow from it.
# - SIM_RUN ID=<n> CMD="<g-code>" and SIM_EVAL ID=<n> (Python, <dir>/<n>.py):
#   the result goes to <dir>/results.jsonl. SIM_SLEEP S=<seconds>.
# - Every toolhead move is kept in printer.moves.
import json
import logging
import os

class T1Sim:
    def __init__(self, config):
        self.printer = config.get_printer()
        self.reactor = self.printer.get_reactor()
        self.gcode = self.printer.lookup_object('gcode')
        self.dir = config.get('dir')
        self.lane_names = [l.strip() for l in config.get('lanes').split(',')]
        loaded = [l.strip() for l in config.get('loaded', '').split(',') if l.strip()]
        self.load_at = config.getfloat('load_at', 30.)
        self.tip = {n: (self.load_at + 5. if n in loaded else None) for n in self.lane_names}
        self.lanes = {}
        self.geometry = {}
        self.last_e = None
        self.ended = set()
        self.head = None
        self.printer.moves = []
        self.gcode.register_command("SIM_RUN", self.cmd_SIM_RUN)
        self.gcode.register_command("SIM_EVAL", self.cmd_SIM_EVAL)
        self.gcode.register_command("SIM_SLEEP", self.cmd_SIM_SLEEP)
        self.printer.register_event_handler("klippy:connect", self._connect)
        self.printer.register_event_handler("klippy:ready", self._ready)

    # -- geometry --
    def _lane(self, name):
        return self.lanes.get(name)

    # The physical path, fixed at start: AFC rewrites dist_hub and bowden
    # lengths from what it measures, the tubes stay the same
    def hub_at(self, name):
        return self.geometry[name][0]

    def head_at(self, name):
        return self.geometry[name][1]

    def sensor_at(self, name, spec):
        spec = str(spec)
        if spec == 'load':
            return self.load_at
        if spec == 'hub':
            return self.hub_at(name)
        if 'tool' in spec:
            return self.head_at(name)
        return None

    # -- wrapping AFC's stepper moves --
    def _connect(self):
        # Errors are results, not the end of klippy
        self.gcode.is_fileinput = False
        # Batch mode heaters never warm: AFC's wait for the nozzle temperature
        # returns at once (heating is hardware, not what this test checks)
        from extras import AFC as afc_mod
        if not getattr(afc_mod.afc, '_t1_sim_temp', False):
            afc_mod.afc._wait_for_temp_within_tolerance = lambda *a, **kw: None
            afc_mod.afc._t1_sim_temp = True
        # Extruder moves move synced strands at once (AFC checks the head
        # sensor right after its moves; a timer would lag behind). Wrapped at
        # connect: gcode_move takes toolhead.move at ready when no bed_mesh
        # transform sits in between
        th = self.printer.lookup_object('toolhead')
        self.last_e = th.get_position()[3]
        orig_tmove, orig_set = th.move, th.set_position
        def tmove(newpos, speed):
            self.printer.moves.append([round(v, 3) for v in newpos[:4]])
            orig_tmove(newpos, speed)
            self._track_e()
        def set_position(newpos, homing_axes=""):
            orig_set(newpos, homing_axes)
            self.last_e = th.get_position()[3]
        th.move, th.set_position = tmove, set_position
        from extras import AFC_stepper
        cls = AFC_stepper.AFCExtruderStepper
        if getattr(cls, '_t1_sim', None) is None:
            orig_move, orig_home = cls._move, cls.do_homing_move
            sim = self
            def _move(stepper, distance, speed, accel, assist_active=False, sync=True):
                orig_move(stepper, distance, speed, accel, assist_active, sync)
                if stepper.name in sim.tip:
                    sim.moved(stepper.name, distance, "move")
            def do_homing_move(stepper, movepos, speed, accel, endstop_spec,
                               triggered=True, check_trigger=True, assist_active=True):
                if stepper.name not in sim.tip:
                    return orig_home(stepper, movepos, speed, accel, endstop_spec,
                                     triggered, check_trigger, assist_active)
                return sim.home(stepper, movepos, endstop_spec, triggered)
            cls._move, cls.do_homing_move = _move, do_homing_move
            cls._t1_sim = self

    def _ready(self):
        for n in self.lane_names:
            lane = self.lanes[n] = self.printer.lookup_object("AFC_stepper %s" % (n,))
            # A calibrated dist_hub stops hub_clear_move_dis short of the
            # hub switch (AFC_BoxTurtle calibration: hub_pos - hub_clear_move_dis)
            hub = self.load_at + float(lane.dist_hub) + float(lane.hub_obj.hub_clear_move_dis)
            self.geometry[n] = (hub, hub + float(lane.hub_obj.afc_bowden_length))
        self.update(self.reactor.monotonic(), initial=True)
        self.reactor.register_timer(self._poll, self.reactor.NOW)

    def _log(self, msg):
        with open(os.path.join(self.dir, "sim.log"), "a") as f:
            f.write("%.3f %s\n" % (self.reactor.monotonic(), msg))

    def moved(self, name, distance, kind):
        if self.tip[name] is None:
            return
        self.tip[name] = max(self.tip[name] + distance, 0.)
        self._log("%s %s %+.1f -> tip %.1f" % (name, kind, distance, self.tip[name]))
        self.update(self.reactor.monotonic())

    def home(self, stepper, movepos, spec, triggered):
        name = stepper.name
        dist = movepos - stepper._manual_axis_pos
        tip = self.tip[name]
        at = self.sensor_at(name, spec)
        homed, moved = False, dist
        if tip is not None and at is not None:
            if triggered and tip >= at:
                homed, moved = True, 0.
            elif not triggered and tip < at:
                homed, moved = True, 0.
            elif triggered and dist > 0 and tip + dist >= at:
                homed, moved = True, at - tip + .5
            elif not triggered and dist < 0 and tip + dist < at:
                homed, moved = True, at - tip - .5
        if tip is not None:
            self.tip[name] = max(tip + moved, 0.)
        stepper._manual_axis_pos += moved
        self._log("%s home %s triggered=%s dist %+.1f: %s, moved %+.1f -> tip %s"
                  % (name, spec, triggered, dist, "homed" if homed else "no trigger",
                     moved, self.tip[name]))
        self.update(self.reactor.monotonic())
        return (True, abs(moved)) if homed else (False, movepos)

    # -- sensors --
    def _poll(self, eventtime):
        self._track_e()
        return eventtime + .01

    def _track_e(self):
        th = self.printer.lookup_object('toolhead')
        e = th.get_position()[3]
        if self.last_e is not None and e != self.last_e:
            de = e - self.last_e
            for n, lane in self.lanes.items():
                if getattr(lane, '_synced_to_extruder', False) and self.tip[n] is not None:
                    self.moved(n, de, "extruder")
        self.last_e = e

    def update(self, eventtime, initial=False):
        head = False
        hubs = {}
        for n, lane in self.lanes.items():
            tip = self.tip[n]
            hub = lane.hub_obj
            if hub is not None and not hub.is_virtual_pin():
                hubs[hub] = hubs.get(hub, False) or (tip is not None and tip >= self.hub_at(n))
            prep = tip is not None and n not in self.ended
            load = tip is not None and tip >= self.load_at
            if tip is not None and tip >= self.head_at(n):
                head = True
            # load first: a prep trigger with the load sensor clear starts a load
            if initial or bool(lane._load_state) != load:
                lane.load_callback(eventtime, load)
            if initial or bool(lane.prep_state) != prep:
                lane.prep_callback(eventtime, prep)
        for hub, state in hubs.items():
            if initial or bool(hub._state) != state:
                hub.switch_pin_callback(eventtime, state)
                if not initial:
                    self._log("hub %s %s" % (hub.name, "triggered" if state else "clear"))
        if head != self.head:
            self.head = head
            self.printer.lookup_object('AFC_extruder extruder').tool_start_callback(
                eventtime, head)
            self._log("head sensor %s" % ("present" if head else "clear"))

    # -- commands --
    def runout(self, name):
        """The filament's tail leaves the prep sensor"""
        self.ended.add(name)
        self.update(self.reactor.monotonic())
        self.reactor.register_callback(
            lambda eventtime: self.lanes[name].handle_prep_runout(eventtime, False))

    def refill(self, name):
        """A new spool, its end parked where a loaded lane's is"""
        self.ended.discard(name)
        self.tip[name] = self.load_at + 5.
        self.update(self.reactor.monotonic())

    def _result(self, rid, ok, value):
        with open(os.path.join(self.dir, "results.jsonl"), "a") as f:
            f.write(json.dumps({'id': rid, 'ok': ok, 'value': value}, default=str) + "\n")

    def cmd_SIM_RUN(self, gcmd):
        ok, value = True, ""
        try:
            self.gcode.run_script_from_command(gcmd.get('CMD'))
        except Exception as e:
            ok, value = False, str(e)
        self._result(gcmd.get('ID'), ok, value)

    def cmd_SIM_EVAL(self, gcmd):
        rid = gcmd.get('ID')
        try:
            with open(os.path.join(self.dir, rid + ".py")) as f:
                value = eval(f.read(), {'printer': self.printer, 'sim': self,
                                        'lookup': self.printer.lookup_object,
                                        'now': self.reactor.monotonic()})
            self._result(rid, True, value)
        except Exception as e:
            self._result(rid, False, "%s: %s" % (type(e).__name__, e))

    def cmd_SIM_SLEEP(self, gcmd):
        self.reactor.pause(self.reactor.monotonic() + gcmd.get_float('S'))

def load_config(config):
    return T1Sim(config)
