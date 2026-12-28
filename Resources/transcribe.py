import argparse
import os
import wave
from pathlib import Path

import numpy as np

RATE = 16_000
SENTENCE_ENDS = (".", "?", "!")


def speech_spans(source, detector):
    if source.getparams()[:3] != (1, 2, RATE):
        raise ValueError("Expected mono 16-bit PCM at 16 kHz")
    while source.tell() < source.getnframes():
        offset = source.tell()
        count = min(60 * RATE, source.getnframes() - offset)
        raw = source.readframes(count)
        if len(raw) != 2 * count:
            raise ValueError("Incomplete recording")
        samples = np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768
        if source.tell() < source.getnframes():
            tail = samples[-5 * RATE:].reshape(-1, RATE // 10)
            quiet = int(np.argmin(np.mean(tail**2, axis=1)))
            cut = count - tail.size + quiet * tail.shape[1] + tail.shape[1] // 2
            source.setpos(offset + cut)
            samples = samples[:cut]
        if not samples.any():
            continue
        spans = detector.get_speech_timestamps(
            samples,
            threshold=0.4,
            min_speech_duration_ms=128,
            min_silence_duration_ms=1300,
            speech_pad_ms=360,
        )
        for span in spans:
            start, end = span["start"], span["end"]
            yield (offset + start) / RATE, samples[start:end]


def captions(segment):
    words = segment["words"]
    if [w["word"] for w in words] != segment["text"].split():
        yield segment["start"], segment["end"], segment["text"].strip()
        return
    start = words[0]["start"]
    end = words[0]["end"]
    line = words[0]["word"]
    for word in words[1:]:
        if (
            line.endswith(SENTENCE_ENDS)
            or len(line) + 1 + len(word["word"]) > 30
            or word["start"] - end > 0.8
            or word["end"] - start > 6
        ):
            yield start, end, line
            line = word["word"]
            start = word["start"]
        else:
            line += " " + word["word"]
        end = word["end"]
    yield start, end, line


def timestamp(seconds):
    whole, ms = divmod(round(seconds * 1000), 1000)
    minutes, second = divmod(whole, 60)
    hour, minute = divmod(minutes, 60)
    return f"{hour:02}:{minute:02}:{second:02},{ms:03}"


def convert(audio, detector, load_model, subtitles):
    lines, cues = [], []
    model = None
    previous_end = 0
    with wave.open(str(audio), "rb") as source:
        for offset, samples in speech_spans(source, detector):
            if model is None:
                model = load_model()
            result = model.generate(
                samples, language="ko", transcript_mode="clean", word_timestamps=subtitles
            )
            for segment in result.segments:
                text = segment["text"].strip()
                if not text:
                    continue
                if lines and offset - previous_end < 0.5 and not lines[-1].endswith(SENTENCE_ENDS):
                    lines[-1] += " " + text
                else:
                    lines.append(text)
                previous_end = offset + len(samples) / RATE
                if not subtitles:
                    continue
                for start, end, line in captions(segment):
                    times = f"{timestamp(offset + start)} --> {timestamp(offset + end)}"
                    cues.append(f"{len(cues) + 1}\n{times}\n{line}\n")
    if not lines:
        return 3
    if subtitles:
        audio.with_name("result.srt").write_text("\n".join(cues), encoding="utf-8")
    audio.with_name("result.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    return 0


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("model", type=Path)
    parser.add_argument("audio", type=Path)
    parser.add_argument("--srt", action="store_true")
    args = parser.parse_args()

    os.environ["HF_HUB_OFFLINE"] = "1"
    from mlx_audio import stt, vad

    detector = vad.load(args.model / "vad", strict=True)
    return convert(args.audio, detector, lambda: stt.load(args.model, strict=True), args.srt)


if __name__ == "__main__":
    raise SystemExit(main())
