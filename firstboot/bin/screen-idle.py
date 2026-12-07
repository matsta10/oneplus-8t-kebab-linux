#!/usr/bin/python3
# Blank the OLED backlight after IDLE s without input; any touch/key wakes it
import os, select, sys
IDLE = int(os.environ.get("IDLE", "120"))
BL = "/sys/class/backlight/ae94000.dsi.0/brightness"
ON = os.environ.get("ON", "360")
devs = [os.open(f"/dev/input/event{n}", os.O_RDONLY | os.O_NONBLOCK) for n in (0, 1, 2, 3)]  # pwrkey, resin, volume, touch
def setbl(v):
    with open(BL, "w") as f: f.write(v)
setbl(ON); on = True
while True:
    r, _, _ = select.select(devs, [], [], IDLE if on else None)
    for fd in r:
        try:
            while os.read(fd, 4096): pass
        except BlockingIOError: pass
    if r and not on: setbl(ON); on = True
    elif not r and on: setbl("0"); on = False
