#!/usr/bin/env python3
"""Speak Russian with the installed local model. Stays loaded, so a reply starts without a delay.

stdin: one JSON object per line: {"id": 1, "text": "...", "voice": "Aiden"} or {"cancel": true}
stdout: one JSON line per event; {"id": 1, "bytes": n} is followed by n bytes of float32 sound, {"id": 1, "end": true}
ends a text. The process leaves when stdin closes or after ten idle minutes.
"""
import json
import os
import queue
import sys
import threading
from pathlib import Path

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["TRANSFORMERS_OFFLINE"] = "1"
out = os.fdopen(os.dup(1), "wb")  # libraries print to stdout; only frames may reach the app
os.dup2(2, 1)

IDLE_SECONDS = 600
# The model changes the pitch of one voice from phrase to phrase by up to two times, as if another person spoke.
# Usual pitch in Hz, measured on this Mac; a start far from it is replaced by another variant.
PITCH = {"aiden": 155, "dylan": 162, "eric": 215, "ono_anna": 283, "ryan": 131, "serena": 257, "sohee": 238,
         "uncle_fu": 112, "vivian": 258}
CHECKED_SECONDS, TRIES, TOLERANCE = 2.5, 4, 0.18
jobs, generation = queue.Queue(), 0


def listen():
    global generation
    for line in sys.stdin:
        request = json.loads(line)
        if request.get("cancel"):
            generation += 1
        else:
            jobs.put((generation, request))
    os._exit(0)


def emit(header, data=b""):
    out.write(json.dumps(header).encode() + b"\n" + data)
    out.flush()


def pitch(np, sound, rate):
    step, found = rate // 20, []
    for start in range(0, len(sound) - step, step):
        part = sound[start:start + step]
        if float(np.sqrt(np.mean(part ** 2))) < 0.03:
            continue
        wave = np.correlate(part, part, "full")[step - 1:]
        low = rate // 350
        best = low + int(np.argmax(wave[low:rate // 70]))
        if wave[best] > 0.45 * wave[0]:
            found.append(rate / best)
    return float(np.median(found)) if found else None


def limited(np, model, text, voice):
    """Sound of one variant; the length limit stops a variant that never ends (seen: 20 s for one word)."""
    left = int((3 + len(text) / 5) * model.sample_rate)
    for result in model.generate_custom_voice(text=text, speaker=voice, language="Russian", stream=True,
                                              streaming_interval=0.5):
        sound = np.asarray(result.audio, dtype="<f4").reshape(-1)[:left]
        left -= len(sound)
        yield sound
        if left <= 0:
            return


def speak(np, mx, model, text, voice, wanted):
    """Chunks of the first variant whose beginning has the usual pitch, or of the closest one."""
    usual, best = PITCH.get(voice.lower()), None
    for seed in range(TRIES):
        if not wanted():
            return
        mx.random.seed(seed)  # the same phrase always sounds the same
        stream, start, size = limited(np, model, text, voice), [], 0
        for sound in stream:
            start.append(sound)
            size += len(sound)
            if size >= CHECKED_SECONDS * model.sample_rate:
                break
        else:
            stream = iter(())
        heard = pitch(np, np.concatenate(start), model.sample_rate) if start else None
        distance = abs(heard / usual - 1) if heard and usual else 1.0
        if usual is None or distance <= TOLERANCE:
            yield from start
            yield from stream
            return
        if best is None or distance < best[0]:
            best = (distance, seed)
    mx.random.seed(best[1])
    yield from limited(np, model, text, voice)


def main():
    threading.Thread(target=listen, daemon=True).start()
    import mlx.core as mx
    import numpy as np
    from mlx_audio.tts.utils import load_model
    path = Path.home() / "Library/Application Support/Mini Jarvis/qwen-tts-model"
    if not (path / "model.safetensors").is_file():
        raise RuntimeError("Qwen TTS model is not installed")
    model = load_model(str(path))
    speakers = {name.lower() for name in model.get_supported_speakers()}
    emit({"ready": model.sample_rate})
    while True:
        try:
            mine, request = jobs.get(timeout=IDLE_SECONDS)
        except queue.Empty:
            return
        if mine != generation:
            continue
        number = request["id"]
        try:
            if request["voice"].lower() not in speakers:
                raise ValueError("Unknown Qwen voice")
            for sound in speak(np, mx, model, request["text"][:4000], request["voice"], lambda: mine == generation):
                if mine != generation:
                    break
                data = sound.tobytes()
                if data:
                    emit({"id": number, "bytes": len(data)}, data)
            emit({"id": number, "end": True})
        except (ValueError, RuntimeError) as exc:
            emit({"id": number, "error": type(exc).__name__})


main()
os._exit(0)
