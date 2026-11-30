# -*- coding: utf-8 -*-

# LibreMaps: short alert sounds, made at start-up.
#
# A confined app's media player may only play files from the app's own
# folders, so the sounds are written into the cache folder instead of being
# shipped. "alert" (two soft rising notes) comes before a spoken warning;
# "speeding" (two quick high beeps) when going over the limit.
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.

"""Alert chimes as WAV files in the cache folder."""

import math
import os
import struct
import wave

import poor

__all__ = ("ensure",)

RATE = 22050
VERSION = 1

# (frequency Hz, start s, length s, volume 0..1)
SOUNDS = {
    "alert": [(784, 0.00, 0.30, 0.55), (1175, 0.16, 0.42, 0.55)],     # G5 then D6
    "speeding": [(1568, 0.00, 0.11, 0.5), (1568, 0.17, 0.11, 0.5)],   # G6 twice
}


def _render(notes):
    total = max(start + length for _, start, length, _ in notes) + 0.05
    n = int(total * RATE)
    buf = [0.0] * n
    for freq, start, length, vol in notes:
        a = int(start * RATE)
        m = int(length * RATE)
        for i in range(m):
            t = i / RATE
            # quick attack, bell-like decay
            env = min(1.0, t / 0.008) * math.exp(-t * 6.0)
            s = math.sin(2 * math.pi * freq * t) + 0.25 * math.sin(4 * math.pi * freq * t)
            if a + i < n:
                buf[a + i] += vol * env * s / 1.25
    peak = max(1e-9, max(abs(x) for x in buf))
    scale = min(1.0, 0.9 / peak)
    return b"".join(struct.pack("<h", int(x * scale * 32767)) for x in buf)


def ensure():
    """Write any missing sound; return {name: file URL}."""
    folder = os.path.join(poor.CACHE_HOME_DIR, "chimes")
    os.makedirs(folder, exist_ok=True)
    out = {}
    for name, notes in SOUNDS.items():
        path = os.path.join(folder, "%s-%d.wav" % (name, VERSION))
        if not os.path.isfile(path):
            tmp = path + ".tmp"
            with wave.open(tmp, "wb") as w:
                w.setnchannels(1)
                w.setsampwidth(2)
                w.setframerate(RATE)
                w.writeframes(_render(notes))
            os.replace(tmp, path)
        out[name] = "file://" + path
    return out
