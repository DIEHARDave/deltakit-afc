#!/usr/bin/env python3
"""Pausing a print on the T1 with AFC, loading a lane meanwhile, and RESUME,
without a printer (Linux; WSL works).

Sets AFC up for a 4-lane BoxTurtle as check_t1_afc.sh does and runs upstream
Klipper in batch mode with DeltaKit Klipper's T1 config, AFC and this repo's
flsun_afc.py. t1_sim.py stands in for the filament and records every move.

  tests/pause_load_test.py <upstream klipper> <python with Klipper's packages>
      <deltakit-klipper checkout> <AFC-Klipper-Add-On checkout> <stm32 dict>
"""
import glob
import http.server
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time

TESTS = os.path.dirname(os.path.realpath(__file__))
REPO = os.path.dirname(TESTS)
PRINT = """G90
M83
T0
G1 Z0.4 F600
G1 X0 Y20 F6000
G1 X10 Y20 E2 F600
%s
G1 X20 Y20 E2 F600
G1 X30 Y20 E2 F600
SIM_SLEEP S=2
"""
SLEEP = "\n".join(["SIM_SLEEP S=.5"] * 10)  # short: other commands wait for one
NEXT = """G90
M83
T0
G1 Z20 F600
G1 X0 Y50 F6000
G1 X10 Y50 E2 F600
T1
G1 X20 Y50 E2 F600
"""
failed = []


def check(what, ok, detail=""):
    print("%s %s%s" % ("ok  " if ok else "FAIL", what, "" if ok else "  (%s)" % (detail,)), flush=True)
    if not ok:
        failed.append(what)
    return ok


class Moonraker(http.server.BaseHTTPRequestHandler):
    """What AFC asks for at the start and about a print file."""
    def answer(self):
        self.rfile.read(int(self.headers.get('Content-Length') or 0))
        result = {}
        if self.path.startswith('/server/info'):
            result = {'klippy_state': 'ready'}
        elif self.path.startswith('/server/config'):
            result = {'orig': {}, 'config': {}}
        elif self.path.startswith('/server/database/item'):
            result = {'value': {}}
        body = json.dumps({'result': result}).encode()
        self.send_response(200)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    do_GET = do_POST = do_DELETE = answer

    def log_message(self, *args):
        pass


class Printer:
    def __init__(self, klipper, py, kit, afc, dict_path):
        self.dir = W = tempfile.mkdtemp(prefix="t1_pause_")
        home, self.count = W + "/home", 0
        cfg = home + "/printer_data/config"
        os.makedirs(cfg)
        os.makedirs(W + "/gcodes")
        kl = home + "/klipper-upstream"
        shutil.copytree(klipper, kl, symlinks=True, ignore=shutil.ignore_patterns("out", ".git", "__pycache__"))
        shutil.copytree(afc, home + "/AFC-Klipper-Add-On", symlinks=True)
        stock = kit + "/test/stock_mcu_v0.10.0-439-gdfa5afdf.dict"
        env = dict(os.environ, HOME=home, AFC_PYTHON=py, FLSUN_KLIPPER_CONFIG_DIR=cfg,
                   FLSUN_KLIPPER_KLIPPER_DIR=kl, FLSUN_KLIPPER_MCU_VERSION_FILE=W + "/mcu_version",
                   FLSUN_KLIPPER_STOCK_SHAPER_FILE=W + "/stock_shaper", PYTHONDONTWRITEBYTECODE="1")
        with open(stock) as f, open(W + "/mcu_version", "w") as out:
            out.write(json.load(f)["version"])

        def run(*cmd):
            r = subprocess.run(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            if r.returncode:
                sys.exit("%s:\n%s" % (" ".join(cmd), r.stdout[-3000:]))
        shutil.copy(kit + "/test/printer.cfg", cfg)
        open(cfg + "/timelapse.cfg", "w").close()
        os.symlink(kit + "/config", cfg + "/flsun_klipper")
        for step in ("create", "includes", "extras"):
            run("python3", kit + "/scripts/flsun_klipper_cfg.py", step)
        shutil.copy(REPO + "/flsun_afc_unit.example.conf", cfg + "/flsun_afc_unit.conf")
        run("bash", REPO + "/scripts/afc_setup.sh", home + "/AFC-Klipper-Add-On", cfg, kl,
            cfg + "/flsun_afc_unit.conf")
        run("python3", REPO + "/scripts/t1_defaults.py", "macro-vars", cfg + "/AFC")
        # Klipper's environment as on the T1, with py's packages (link_afc.sh adds to it)
        kenv = home + "/klippy-env-upstream"
        run(py, "-m", "venv", "--without-pip", kenv)
        packages = subprocess.check_output(
            [py, "-c", "import site; print('\\n'.join(site.getsitepackages()))"], text=True)
        for site in glob.glob(kenv + "/lib/python3*/site-packages"):
            with open(site + "/test_packages.pth", "w") as f:
                f.write(packages)
        py = kenv + "/bin/python"
        run("bash", REPO + "/scripts/link_afc.sh", home)
        os.symlink(REPO + "/config/flsun_afc.cfg", cfg + "/flsun_afc.cfg")
        os.symlink(TESTS + "/t1_sim.py", kl + "/klippy/extras/t1_sim.py")
        os.makedirs(W + "/by-id")
        for d, _, files in os.walk(cfg + "/AFC"):
            for name in files:
                with open(os.path.join(d, name)) as f:
                    text = f.read()
                new = re.sub(r"(?m)^(serial|canbus_uuid): *<.*", "serial: /dev/fake", text)
                if new != text:
                    with open(os.path.join(d, name), "w") as f:
                        f.write(new)
        web = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Moonraker)
        threading.Thread(target=web.serve_forever, daemon=True).start()
        with open(cfg + "/t1_sim.cfg", "w") as f:
            f.write("[t1_sim]\ndir: %s\nlanes: lane1, lane2, lane3, lane4\nloaded: lane1, lane2, lane3\n"
                    "[AFC]\nmoonraker_host: http://127.0.0.1\nmoonraker_port: %d\n"
                    "[virtual_sdcard]\npath: %s/gcodes\n[extruder]\nmin_extrude_temp: 0\n"
                    % (W, web.server_port, W))
        run("python3", REPO + "/scripts/t1_defaults.py", "include", cfg + "/printer_upstream.cfg",
            "[include flsun_afc.cfg]", "[include AFC/*.cfg]", "[include t1_sim.cfg]")
        os.mkfifo(W + "/in")
        self.fifo = os.open(W + "/in", os.O_RDWR)
        open(W + "/results.jsonl", "w").close()
        self.proc = subprocess.Popen(
            [py, kl + "/klippy/klippy.py", cfg + "/printer_upstream.cfg", "-i", W + "/in",
             "-o", W + "/out.serial", "-d", stock, "-d", "Turtle_1=" + dict_path, "-l", W + "/klippy.log"],
            env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def send(self, line, rid, timeout=120):
        os.write(self.fifo, (line + "\n").encode())
        end = time.time() + timeout
        while time.time() < end and self.proc.poll() is None:
            with open(self.dir + "/results.jsonl") as f:
                for row in f.read().splitlines():
                    row = json.loads(row)
                    if row['id'] == rid:
                        return row['ok'], row['value']
            time.sleep(.05)
        sys.exit("no answer to %s, see %s/klippy.log" % (line, self.dir))

    def gcode(self, cmd):
        self.count += 1
        return self.send('SIM_RUN ID=%d CMD="%s"' % (self.count, cmd), str(self.count))

    def eval(self, expr):
        self.count += 1
        with open("%s/%d.py" % (self.dir, self.count), "w") as f:
            f.write(expr)
        ok, value = self.send("SIM_EVAL ID=%d" % self.count, str(self.count))
        if not ok:
            raise RuntimeError(value)
        return value

    def status(self, name, key):
        return self.eval("lookup(%r).get_status(now)[%r]" % (name, key))

    def state(self):
        return self.status("print_stats", "state")

    def moves(self, start=0):
        return self.eval("printer.moves[%d:]" % start)

    def close(self):
        self.proc.kill()
        self.proc.wait()
        os.close(self.fifo)


def wait_for(fn, timeout=60):
    end = time.time() + timeout
    while time.time() < end:
        if fn():
            return True
        time.sleep(.2)
    return False


def fed(moves, y, z):
    """[(x, filament)] of the print's lines at y and z."""
    return [(b[0], round(b[3] - a[3], 2)) for a, b in zip(moves, moves[1:])
            if abs(a[1] - y) + abs(b[1] - y) + abs(a[2] - z) + abs(b[2] - z) < .02
            and b[0] - a[0] > 5]


def start(p, text):
    with open(p.dir + "/gcodes/test.gcode", "w") as f:
        f.write(text)
    n = len(p.moves())
    p.gcode("SET_KINEMATIC_POSITION X=0 Y=0 Z=30")
    p.gcode("M104 S200")
    p.gcode("SDCARD_PRINT_FILE FILENAME=test.gcode")
    wait_for(lambda: any(m[:2] == [10, 20] for m in p.moves(n)))


def paused(p, what):
    wait_for(lambda: p.state() == "paused", 30)
    pos = p.moves()[-1]
    check(what + ": paused, also for Klipper's RESUME",
          p.state() == "paused" and p.status("pause_resume", "is_paused"),
          (p.state(), p.status("pause_resume", "is_paused")))
    check(what + ": the T1's PAUSE parked the head", pos[:2] == [-110, 0] and pos[2] > 5, pos)


def load(p, what, lane):
    n = len(p.moves())
    ok, err = p.gcode("CHANGE_TOOL LANE=" + lane)
    check(what + ": %s loaded during the pause" % lane,
          ok and p.eval("lookup('AFC').current") == lane, (err, p.eval("lookup('AFC').current")))
    low = [m for m in p.moves(n) if m[2] < 5]
    check(what + ": the head stays up", not low, low[:3])


def resume(p, what):
    n = len(p.moves())
    ok, err = p.gcode("RESUME")
    absolute = None
    if wait_for(lambda: any(m[0] == 30 for m in p.moves(n)), 20):
        absolute = p.eval("lookup('gcode_move').absolute_extrude"
                          " if hasattr(lookup('gcode_move'), 'absolute_extrude')"
                          " else lookup('gcode_move').allow_absolute_extrude")
    wait_for(lambda: p.state() == "complete", 20)
    lines = fed(p.moves(n), 20, .4)
    check(what + ": RESUME prints the rest at the right height, with filament",
          lines == [(20, 2.0), (30, 2.0)], (err, lines, p.moves(n)[-3:]))
    check(what + ": extrusion mode as the file set it (M83)", absolute is False, absolute)
    if not check(what + ": print completes", p.state() == "complete", p.state()):
        p.gcode("CANCEL_PRINT")
    p.gcode("CLEAR_PAUSE")


def main():
    if len(sys.argv) != 6:
        sys.exit(__doc__)
    p = Printer(*[os.path.abspath(a) if i != 1 else a for i, a in enumerate(sys.argv[1:])])
    try:
        ready = wait_for(lambda: p.eval("lookup('AFC').prep_done"), 60)
        check("AFC is ready", ready)
        p.gcode("SET_KINEMATIC_POSITION X=0 Y=0 Z=30")

        for lane in (None, "lane2"):
            what = "pause from the screen" + (", load" if lane else "")
            start(p, PRINT % SLEEP)
            p.gcode("PAUSE")
            paused(p, what)
            if lane:
                load(p, what, lane)
            resume(p, what)

        what = "PAUSE in the file, load"
        start(p, PRINT % "PAUSE")
        paused(p, what)
        load(p, what, "lane2")
        resume(p, what)

        what = "runout, load"
        start(p, PRINT % SLEEP)
        p.eval("sim.runout('lane1')")
        paused(p, what)
        load(p, what, "lane3")
        resume(p, what)

        what = "runout, infinite spool"
        p.eval("sim.refill('lane1')")
        p.gcode("SET_RUNOUT LANE=lane3 RUNOUT=lane2")
        n = len(p.moves())
        start(p, PRINT.replace("T0\n", "") % SLEEP)
        p.eval("sim.runout('lane3')")
        wait_for(lambda: p.state() == "complete", 60)
        lines = fed(p.moves(n), 20, .4)
        check(what + ": goes on by itself with lane2 at the right place, with filament",
              p.state() == "complete" and p.eval("lookup('AFC').current") == "lane2"
              and lines == [(10, 2.0), (20, 2.0), (30, 2.0)],
              (p.state(), p.eval("lookup('AFC').current"), lines))
        p.eval("sim.refill('lane3')")

        what = "load, cancel, next print"
        p.gcode("SET_MAP LANE=lane2 MAP=T0")
        p.gcode("SET_MAP LANE=lane3 MAP=T1")
        start(p, PRINT % SLEEP)
        p.gcode("PAUSE")
        load(p, what, "lane3")
        p.gcode("CANCEL_PRINT")
        n = len(p.moves())
        start(p, NEXT)
        wait_for(lambda: p.state() == "complete", 60)
        lines = fed(p.moves(n), 50, 20)
        check(what + ": right place after its own tool change",
              lines == [(10, 2.0), (20, 2.0)], (p.state(), lines))
    finally:
        p.close()
        print("work files: " + p.dir)
    print("FAILED: %s" % failed if failed else "ALL PASSED")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
