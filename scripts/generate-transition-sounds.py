#!/usr/bin/env python3
"""Original, deterministic modal percussion for Focuselle's two notifications.
No samples, speech, musical sequence, third-party recordings or audio requests.
"""
import math
import random
import struct
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "Focuselle" / "Resources" / "Sounds"
RATE = 44100
TAU = 2 * math.pi

def cue(name, frequency, duration, body_decay, peak, seed, softness=1.0):
    rng = random.Random(seed)
    n = round(duration * RATE)
    samples = []
    noise = 0.0
    # Modal glass/bell resonance. A quiet low body, bright inharmonic
    # upper partials with distinct lifetimes, and a tiny diffuse room
    # response make a single physical-feeling strike, not a pure beep.
    modes = [
        (0.50, 0.13, body_decay * 0.90, 0.29),
        (1.0, 1.0, body_decay, 0.0),
        (1.008, 0.13, body_decay * 0.79, 0.63),
        (2.43, 0.34, body_decay * 0.59, 0.31),
        (3.77, 0.17, body_decay * 0.40, 0.83),
        (4.92, 0.071, body_decay * 0.25, 0.17),
        (6.14, 0.026, body_decay * 0.14, 0.53),
    ]
    dry = []
    for i in range(n):
        t = i / RATE
        attack = (1 - math.exp(-t / (0.0045 / softness))) ** 2
        noise = 0.88 * noise + 0.12 * rng.uniform(-1, 1)
        impulse = 0.043 * softness * noise * math.exp(-t / 0.018)
        value = sum(
            amplitude * (softness if ratio > 2 else 1.0) * math.exp(-t / decay) * math.sin(TAU * frequency * ratio * t + phase)
            for ratio, amplitude, decay, phase in modes
        )
        dry.append(attack * (value + impulse))
    reflections = [(round(0.019*RATE),0.065),(round(0.037*RATE),0.035),(round(0.061*RATE),0.015)]
    for i, value in enumerate(dry):
        t = i / RATE
        tail = min(1.0, max(0.0, (duration - t) / 0.36))
        tail = tail * tail * (3 - 2 * tail)
        value += sum(gain * dry[i-delay] for delay,gain in reflections if i>=delay)
        samples.append(value * tail)
    maximum = max(abs(x) for x in samples)
    pcm = [round(x / maximum * peak * 32767) for x in samples]
    with wave.open(str(OUT / (name + ".wav")), "wb") as target:
        target.setnchannels(1)
        target.setsampwidth(2)
        target.setframerate(RATE)
        target.writeframes(struct.pack("<" + "h" * n, *pcm))
    rms = math.sqrt(sum((x / 32767) ** 2 for x in pcm) / n)
    print(f"{name}: {n/RATE:.2f} s, peak {20*math.log10(peak):.1f} dBFS, RMS {20*math.log10(rms):.1f} dBFS")

OUT.mkdir(parents=True, exist_ok=True)
# Both are the same modal bell, with a gentler and longer rest cue.
cue("Focuselle-Return", frequency=493.88, duration=1.50, body_decay=0.41, peak=0.23, seed=291)
cue("Focuselle-Rest", frequency=440, duration=1.65, body_decay=0.48, peak=0.18, seed=291, softness=0.76)
