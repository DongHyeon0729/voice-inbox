import sys
import tempfile
import unittest
import wave
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
from transcribe import RATE, convert


class TranscriptionTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.audio = Path(temp.name) / "audio.wav"
        self.text = self.audio.with_name("result.txt")
        self.srt = self.audio.with_name("result.srt")
        self.vad = Mock()
        self.vad.get_speech_timestamps.side_effect = lambda data, **_: [
            {"start": int(np.argmax(data)), "end": len(data)}
        ]

    def record(self, samples, rate=RATE):
        with wave.open(str(self.audio), "wb") as stream:
            stream.setparams((1, 2, rate, 0, "NONE", ""))
            stream.writeframes(np.asarray(samples, dtype="<i2").tobytes())

    def test_preserves_times_across_silence_and_splits_sentences(self):
        samples = np.zeros(70 * RATE)
        samples[RATE] = samples[65 * RATE] = 1000
        self.record(samples)
        result = SimpleNamespace(segments=[{
            "text": "One. Two.", "start": 0, "end": 2,
            "words": [
                {"word": "One.", "start": 0.25, "end": 0.75},
                {"word": "Two.", "start": 1, "end": 1.75},
            ],
        }])
        model = Mock()
        model.generate.return_value = result
        self.assertEqual(convert(self.audio, self.vad, lambda: model, True), 0)
        self.assertEqual(self.text.read_text().splitlines(), ["One. Two.", "One. Two."])
        self.assertIn("1\n00:00:01,250 --> 00:00:01,750\nOne.", self.srt.read_text())
        self.assertIn("4\n00:01:06,000 --> 00:01:06,750\nTwo.", self.srt.read_text())

    def test_incomplete_word_times_keep_full_caption(self):
        self.record([2000] * RATE)
        model = Mock()
        model.generate.return_value = SimpleNamespace(segments=[{
            "text": "Keep this.", "start": 0, "end": 1,
            "words": [{"word": "Keep", "start": 0, "end": 0.4}],
        }])
        self.assertEqual(convert(self.audio, self.vad, lambda: model, True), 0)
        self.assertIn("00:00:00,000 --> 00:00:01,000\nKeep this.", self.srt.read_text())

    def test_only_text_by_default(self):
        self.record([2000] * RATE)
        model = Mock()
        model.generate.return_value = SimpleNamespace(segments=[{"text": "Only"}, {"text": "text."}])
        self.assertEqual(convert(self.audio, self.vad, lambda: model, False), 0)
        self.assertEqual(self.text.read_text(), "Only text.\n")
        self.assertFalse(self.srt.exists())

    def test_noise_is_not_a_transcript(self):
        self.record([15] * RATE)
        self.vad.get_speech_timestamps.side_effect = lambda *args, **kwargs: []
        self.assertEqual(convert(self.audio, self.vad, self.fail, True), 3)
        self.assertFalse(self.text.exists())
        self.assertFalse(self.srt.exists())

    def test_wrong_sample_rate_and_truncation_are_errors(self):
        self.record([0] * RATE, rate=8000)
        with self.assertRaises(ValueError):
            convert(self.audio, self.vad, self.fail, False)
        self.record([0] * RATE)
        self.audio.write_bytes(self.audio.read_bytes()[:-1024])
        with self.assertRaises(ValueError):
            convert(self.audio, self.vad, self.fail, False)
