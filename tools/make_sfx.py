#!/usr/bin/env python3
"""Synthesize every sound effect used by the game into game/assets/sfx/.

No binary audio is committed by hand: run this script to (re)generate the lot.
Everything is mono 44.1 kHz 16-bit PCM, normalised, with a tiny fade-out so
loops never click.

    python3 tools/make_sfx.py
"""
import os
import wave

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SFX = os.path.join(ROOT, "game", "assets", "sfx")
SR = 44100
rng = np.random.default_rng(1234)


# --------------------------------------------------------------------------
# building blocks
# --------------------------------------------------------------------------
def t_axis(seconds):
    return np.linspace(0, seconds, int(SR * seconds), endpoint=False)


def noise(seconds):
    return rng.normal(0, 1, int(SR * seconds))


def env_exp(seconds, decay, attack=0.002):
    t = t_axis(seconds)
    a = np.clip(t / max(attack, 1e-6), 0, 1)
    return a * np.exp(-t * decay)


def lowpass(x, cutoff):
    """One-pole low pass; cutoff in Hz."""
    a = np.exp(-2 * np.pi * cutoff / SR)
    y = np.empty_like(x)
    acc = 0.0
    for i, v in enumerate(x):
        acc = (1 - a) * v + a * acc
        y[i] = acc
    return y


def highpass(x, cutoff):
    return x - lowpass(x, cutoff)


def bandpass(x, low, high):
    return highpass(lowpass(x, high), low)


def sine(freq, seconds, phase=0.0):
    return np.sin(2 * np.pi * freq * t_axis(seconds) + phase)


def sweep(f0, f1, seconds):
    t = t_axis(seconds)
    f = np.linspace(f0, f1, t.size)
    return np.sin(2 * np.pi * np.cumsum(f) / SR)


def normalize(x, peak=0.85):
    m = np.max(np.abs(x)) or 1.0
    return x / m * peak


def save(name, x):
    x = normalize(x)
    x = np.concatenate([x, np.zeros(int(SR * 0.02))])
    # short fade in/out
    n = min(64, x.size)
    x[:n] *= np.linspace(0, 1, n)
    x[-n:] *= np.linspace(1, 0, n)
    pcm = np.clip(x * 32767, -32768, 32767).astype("<i2")
    os.makedirs(SFX, exist_ok=True)
    path = os.path.join(SFX, f"{name}.wav")
    with wave.open(path, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(SR)
        wf.writeframes(pcm.tobytes())
    return path


# --------------------------------------------------------------------------
# the sounds
# --------------------------------------------------------------------------
def gunshot(name, length, body_freq, bright, thump, tail=0.0):
    n = noise(length)
    crack = bandpass(n, bright * 0.5, bright) * env_exp(length, 1 / (length * 0.35))
    body = sine(body_freq, length) * env_exp(length, 1 / (length * 0.22), 0.001)
    click = highpass(noise(0.012), 2500) * env_exp(0.012, 120)
    mix = crack * 0.8 + body * thump + np.pad(click, (0, max(0, len(crack) - len(click))))[: len(crack)]
    if tail > 0:
        r = bandpass(noise(length + tail), 300, 2200)
        e = np.concatenate([env_exp(length, 3) * 0.5, np.zeros(r.size - env_exp(length, 3).size)])
        r *= e[: r.size]
        mix = np.pad(mix, (0, r.size))[: r.size] + r * 0.5
    return save(name, mix)


def build():
    made = []

    # --- weapons: pistol crack, rifle snap, smg tick, sniper boom -----------
    made.append(gunshot("shot_pistol", 0.20, 150, 3200, 0.55))
    made.append(gunshot("shot_rifle", 0.26, 105, 2600, 0.75, tail=0.10))
    made.append(gunshot("shot_smg", 0.13, 210, 4200, 0.35))
    made.append(gunshot("shot_sniper", 0.55, 70, 2000, 0.95, tail=0.35))
    made.append(gunshot("shot_heavy", 0.35, 60, 1500, 1.0, tail=0.20))

    # dry fire: dull mechanical click
    d = highpass(noise(0.05), 1800) * env_exp(0.05, 90)
    d += sine(320, 0.05) * env_exp(0.05, 120) * 0.3
    made.append(save("dry_fire", d))

    # reload: mag out / mag in / bolt
    def click(freq, gain, ln=0.03):
        c = highpass(noise(ln), freq) * env_exp(ln, 60) * gain
        c += sine(freq * 0.35, ln) * env_exp(ln, 90) * 0.25 * gain
        return c

    parts = [click(2500, 0.6, 0.05), np.zeros(int(SR * 0.10)), click(1800, 0.9, 0.06),
             np.zeros(int(SR * 0.08)), click(3200, 0.5, 0.04)]
    made.append(save("reload", np.concatenate(parts)))

    # --- impacts ------------------------------------------------------------
    flesh = lowpass(noise(0.16), 900) * env_exp(0.16, 34)
    flesh += sine(90, 0.16) * env_exp(0.16, 40) * 0.5
    made.append(save("hit_flesh", flesh))

    wall = bandpass(noise(0.09), 900, 6000) * env_exp(0.09, 70)
    wall += sine(2200, 0.09) * env_exp(0.09, 60) * 0.15
    made.append(save("hit_wall", wall))

    metal = bandpass(noise(0.12), 1500, 7000) * env_exp(0.12, 50)
    metal += sine(3100, 0.12) * env_exp(0.12, 45) * 0.35
    metal += sine(1750, 0.12) * env_exp(0.12, 35) * 0.2
    made.append(save("hit_metal", metal))

    # headshot: bright ding on top of a crack
    hs = np.zeros(int(SR * 0.30))
    crack = bandpass(noise(0.10), 1200, 7000) * env_exp(0.10, 55)
    hs[: crack.size] += crack
    hs += (sine(1750, 0.30) * 0.35 + sine(2630, 0.30) * 0.22) * env_exp(0.30, 16)
    made.append(save("headshot", hs))

    # gib: wet splat with a downward squelch
    g = lowpass(noise(0.35), 700) * env_exp(0.35, 18)
    g += sweep(420, 60, 0.35) * env_exp(0.35, 14) * 0.45
    made.append(save("gib", g))

    # death: descending groan + noise
    dth = sweep(240, 55, 0.7) * env_exp(0.7, 6) * 0.6
    dth += lowpass(noise(0.7), 500) * env_exp(0.7, 10) * 0.35
    made.append(save("death", dth))

    # --- movement ----------------------------------------------------------
    jump = sweep(360, 620, 0.12) * env_exp(0.12, 26) * 0.5
    jump += lowpass(noise(0.12), 1800) * env_exp(0.12, 40) * 0.25
    made.append(save("jump", jump))

    land = lowpass(noise(0.18), 380) * env_exp(0.18, 30)
    land += sine(70, 0.18) * env_exp(0.18, 26) * 0.7
    made.append(save("land", land))

    step = lowpass(noise(0.06), 700) * env_exp(0.06, 90) * 0.5
    made.append(save("step", step))

    # --- ui / misc ---------------------------------------------------------
    made.append(save("click", highpass(noise(0.02), 3000) * env_exp(0.02, 160)))
    made.append(save("spawn", sweep(180, 900, 0.28) * env_exp(0.28, 9) * 0.6
                     + sine(900, 0.28) * env_exp(0.28, 12) * 0.2))
    made.append(save("pickup", sweep(500, 1200, 0.14) * env_exp(0.14, 20) * 0.6))

    # bullet whiz (plays when a bullet passes close by)
    whiz = bandpass(noise(0.16), 1200, 5000)
    whiz *= np.sin(np.linspace(0, np.pi, whiz.size)) ** 2
    made.append(save("whiz", whiz * 0.5))

    for m in made:
        print("  ", os.path.basename(m))


if __name__ == "__main__":
    build()
    print(f"wrote {len(os.listdir(SFX))} files to game/assets/sfx")
