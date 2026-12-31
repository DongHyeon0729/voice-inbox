import argparse
import os
import re
import wave
from pathlib import Path

import numpy as np

RATE = 16_000
SENTENCE_ENDS = (".", "?", "!", "。", "？", "！", "؟")
# Chinese characters, kana and their punctuation, which are written without spaces.
UNSPACED = re.compile("[\u3000-\u30ff\u31f0-\u31ff\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\uff00-\uff9f\U00020000-\U0003ffff]")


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


def word_starts(text, words):
    starts, position = [], 0
    for word in words:
        found = text.find(word["word"], position)
        # A letter or digit that no word covers belongs to a word without a time.
        if found < 0 or any(map(str.isalnum, text[position:found])):
            return None
        starts.append(found)
        position = found + len(word["word"])
    return None if any(map(str.isalnum, text[position:])) else starts


def captions(segment):
    text, words = segment["text"], segment["words"]
    starts = word_starts(text, words)
    if not starts:
        yield segment["start"], segment["end"], text.strip()
        return
    begin = 0
    start = words[0]["start"]
    end = words[0]["end"]
    for word, here, following in zip(words[1:], starts[1:], starts[2:] + [len(text)]):
        line = text[begin:here].strip()
        # In Japanese and Chinese the model splits 36.8 into two words.
        decimal = re.match(r"\.[0-9A-Za-z]", text[here - 1:])
        if (
            line.endswith(SENTENCE_ENDS) and not decimal
            or len(text[begin:following].strip()) > 30
            or word["start"] - end > 0.8
            or word["end"] - start > 6
        ):
            yield start, end, line
            begin = here
            start = word["start"]
        end = word["end"]
    yield start, end, text[begin:].strip()


def timestamp(seconds):
    whole, ms = divmod(round(seconds * 1000), 1000)
    minutes, second = divmod(whole, 60)
    hour, minute = divmod(minutes, 60)
    return f"{hour:02}:{minute:02}:{second:02},{ms:03}"


def convert(audio, detector, load_model, subtitles, language):
    lines, cues = [], []
    model = None
    previous_end = 0
    with wave.open(str(audio), "rb") as source:
        for offset, samples in speech_spans(source, detector):
            if model is None:
                model = load_model()
            result = model.generate(
                samples, language=language, transcript_mode="clean", word_timestamps=subtitles
            )
            for segment in result.segments:
                text = segment["text"].strip()
                if not text:
                    continue
                if lines and offset - previous_end < 0.5 and not lines[-1].endswith(SENTENCE_ENDS):
                    # The model also writes ASCII commas in Chinese.
                    unspaced = UNSPACED.match(lines[-1].rstrip(",:;")[-1:]) and UNSPACED.match(text[0])
                    lines[-1] += ("" if unspaced else " ") + text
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
    parser.add_argument("--language", required=True)
    parser.add_argument("--srt", action="store_true")
    args = parser.parse_args()

    os.environ["HF_HUB_OFFLINE"] = "1"
    from mlx_audio import stt, vad

    detector = vad.load(args.model / "vad", strict=True)
    return convert(args.audio, detector, lambda: stt.load(args.model, strict=True), args.srt, args.language)


if __name__ == "__main__":
    raise SystemExit(main())
