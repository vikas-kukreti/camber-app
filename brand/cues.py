"""Render Camber's timer cues as mono PCM for notifications and native playback."""
import math
import random
import struct
import wave
from pathlib import Path

RATE = 22050
OUTPUT = Path(__file__).resolve().parents[1] / "clients/shared/raw"


def strike(buffer, start, pitch, decay, strength, softness):
    """A felt tap, with a short wooden body under a longer ceramic resonance."""
    first = round(RATE * start)
    rng = random.Random(first)
    noise = 0
    # Inharmonic upper modes die away first. A softer mallet excites fewer of them.
    modes = ((0.5, 0.34, 0.54), (1, 1, 1), (2.03, 0.27, 0.56),
             (2.72, 0.22 / softness, 0.31), (4.17, 0.12 / softness, 0.15))
    for i in range(first, len(buffer)):
        t = (i - first) / RATE
        attack = 1 - math.exp(-t / (0.003 * softness))
        noise += 0.21 * (rng.uniform(-1, 1) - noise)
        body = 0.36 * noise * math.exp(-t / 0.023) / softness
        for ratio, level, sustain in modes:
            body += level * math.exp(-t / (decay * sustain)) * math.sin(math.tau * pitch * ratio * t)
        buffer[i] += strength * attack * body


def cue(name, length, rms_db, strikes):
    samples = [0.0] * round(length * RATE)
    for event in strikes:
        strike(samples, *event)
    # A short fade to digital silence even if the player stops on the last frame.
    fade = round(0.04 * RATE)
    for i in range(fade):
        samples[-1 - i] *= i / fade
    rms = math.sqrt(sum(x * x for x in samples) / len(samples))
    gain = min(10 ** (rms_db / 20) / rms, 0.21 / max(map(abs, samples)))
    pcm = [round(x * gain * 32767) for x in samples]
    with wave.open(str(OUTPUT / f"cue_{name}.wav"), "wb") as file:
        file.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        file.writeframes(struct.pack(f"<{len(pcm)}h", *pcm))


if __name__ == "__main__":
    # A single clear tap to start, a warm settling sound for rest, and a brighter
    # answering tap at the end. Keep the same identity across the three trails.
    cue("focus", 0.46, -29.5, [(0, 712, 0.086, 1, 1)])
    cue("break", 0.74, -30, [(0, 594, 0.12, 0.72, 2.2), (0.085, 396, 0.144, 1, 3)])
    cue("complete", 0.89, -28, [(0, 528, 0.13, 0.82, 1.4), (0.15, 792, 0.154, 1, 1.1)])
