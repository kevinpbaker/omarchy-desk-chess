#!/usr/bin/env python3
# Makes move.wav and capture.wav in this folder: a wooden piece set down on a
# wooden board, by modal synthesis (a short noise click exciting a few damped
# wood resonances, plus a low thump from the board). Standard library only;
# the output is the same every run. Run: python3 sounds/make-sounds.py
import math, os, random, struct, wave
SR = 48000
OUT = os.path.dirname(os.path.abspath(__file__))
def knock(n, modes, thump, click, seed, t0=0.0, gain=1.0, buf=None):
    rnd = random.Random(seed)
    buf = buf if buf is not None else [0.0] * n
    start = int(t0 * SR)
    # click: short noise burst through a one-pole low-pass
    lp, a = 0.0, click[1]
    for i in range(int(0.004 * SR)):
        env = math.exp(-i / (click[2] * SR))
        lp += a * (rnd.uniform(-1, 1) - lp)
        if start + i < n: buf[start + i] += gain * click[0] * env * lp
    for f, tau, amp in modes + [thump]:
        ph = rnd.uniform(0, 2 * math.pi)
        f *= 1 + rnd.uniform(-0.01, 0.01)
        for i in range(int(tau * 7 * SR)):
            if start + i >= n: break
            t = i / SR
            att = min(1.0, t / 0.0006)
            buf[start + i] += gain * amp * att * math.exp(-t / tau) * math.sin(2 * math.pi * f * t + ph)
    return buf

def write(name, buf, peak=0.7):
    m = max(abs(x) for x in buf) or 1
    # fade the tail to silence
    n = len(buf)
    for i in range(int(0.02 * SR)):
        buf[n - 1 - i] *= i / (0.02 * SR)
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes(b"".join(struct.pack("<h", int(32767 * peak * x / m)) for x in buf))

N = int(0.22 * SR)
# Resonances [(frequency Hz, decay s, amplitude)], board thump, and click
# (amplitude, low-pass coefficient, decay s).
MODES = [(480, 0.038, 1.0), (1010, 0.024, 0.55), (1720, 0.014, 0.3), (2650, 0.008, 0.15)]
THUMP = (120, 0.040, 0.8)
CLICK = (0.7, 0.25, 0.0007)

write("move", knock(N, MODES, THUMP, CLICK, 1))
# A capture: the taken piece knocked, a little higher, then yours set down
# 28 ms later.
buf = knock(N, [(f * 1.12, t, a) for f, t, a in MODES], THUMP, (CLICK[0] * 1.4, min(0.8, CLICK[1] * 1.5), CLICK[2]), 2, 0.0, 0.7)
buf = knock(N, MODES, THUMP, (CLICK[0] * 1.2, CLICK[1], CLICK[2]), 3, 0.028, 1.0, buf)
write("capture", buf, 0.8)
