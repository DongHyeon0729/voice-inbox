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
        self.assertEqual(convert(self.audio, self.vad, lambda: model, True, "en"), 0)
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
        self.assertEqual(convert(self.audio, self.vad, lambda: model, True, "en"), 0)
        self.assertIn("00:00:00,000 --> 00:00:01,000\nKeep this.", self.srt.read_text())

    def test_only_text_by_default(self):
        self.record([2000] * RATE)
        model = Mock()
        model.generate.return_value = SimpleNamespace(segments=[{"text": "Only"}, {"text": "text."}])
        self.assertEqual(convert(self.audio, self.vad, lambda: model, False, "en"), 0)
        self.assertEqual(self.text.read_text(), "Only text.\n")
        self.assertFalse(self.srt.exists())

    def test_the_model_is_asked_for_the_chosen_language(self):
        self.record([2000] * RATE)
        model = Mock()
        model.generate.return_value = SimpleNamespace(segments=[{"text": "Hallo."}])
        convert(self.audio, self.vad, lambda: model, False, "de")
        self.assertEqual(model.generate.call_args.kwargs["language"], "de")

    def test_noise_is_not_a_transcript(self):
        self.record([15] * RATE)
        self.vad.get_speech_timestamps.side_effect = lambda *args, **kwargs: []
        self.assertEqual(convert(self.audio, self.vad, self.fail, True, "en"), 3)
        self.assertFalse(self.text.exists())
        self.assertFalse(self.srt.exists())

    def test_wrong_sample_rate_and_truncation_are_errors(self):
        self.record([0] * RATE, rate=8000)
        with self.assertRaises(ValueError):
            convert(self.audio, self.vad, self.fail, False, "en")
        self.record([0] * RATE)
        self.audio.write_bytes(self.audio.read_bytes()[:-1024])
        with self.assertRaises(ValueError):
            convert(self.audio, self.vad, self.fail, False, "en")

    def transcript(self, *segments, spans=1, subtitles=True):
        self.record([2000] * RATE)
        self.vad.get_speech_timestamps.side_effect = lambda data, **_: [{"start": 0, "end": len(data)}] * spans
        model = Mock()
        model.generate.side_effect = [SimpleNamespace(segments=[s]) for s in segments]
        self.assertEqual(convert(self.audio, self.vad, lambda: model, subtitles, "en"), 0)
        if subtitles:
            return [cue.split("\n", 2)[2].strip() for cue in self.srt.read_text().split("\n\n")]
        return self.text.read_text()

    def segment(self, text, words):
        timed = [{"word": w, "start": i * 0.1, "end": i * 0.1 + 0.1} for i, w in enumerate(words)]
        return {"text": text, "start": 0, "end": len(words) * 0.1, "words": timed}

    def test_japanese_captions_split_at_sentences_and_keep_punctuation(self):
        segment = self.segment(
            "作業中、気になった。保存します。",
            ["作", "業", "中", "気", "にな", "った", "保存", "し", "ます"],
        )
        self.assertEqual(self.transcript(segment), ["作業中、気になった。", "保存します。"])

    def test_chinese_and_arabic_sentence_marks_end_a_caption(self):
        for text, words, expected in [
            ("好吗？好！走。", ["好", "吗", "好", "走"], ["好吗？", "好！", "走。"]),
            ("هل هذا؟ نعم", ["هل", "هذا", "نعم"], ["هل هذا؟", "نعم"]),
        ]:
            with self.subTest(text=text):
                self.assertEqual(self.transcript(self.segment(text, words)), expected)

    def test_a_decimal_point_does_not_end_a_caption(self):
        segment = self.segment("体温は36.8度でした。元気.です", ["体温", "は", "36.", "8度", "でした", "元気.", "です"])
        self.assertEqual(self.transcript(segment), ["体温は36.8度でした。", "元気.", "です"])

    def test_french_spaced_punctuation_stays_with_its_words(self):
        segment = self.segment(
            "Comment voulez-vous l'agrandir ? Je ne sais pas.",
            ["Comment", "voulez-vous", "l'agrandir", "Je", "ne", "sais", "pas."],
        )
        self.assertEqual(
            self.transcript(segment),
            ["Comment voulez-vous", "l'agrandir ?", "Je ne sais pas."],
        )

    def test_long_japanese_captions_stay_within_thirty_characters(self):
        captions = self.transcript(self.segment("あ" * 70, ["あ"] * 70))
        self.assertEqual([len(line) for line in captions], [30, 30, 10])

    def test_chinese_and_japanese_pieces_are_joined_without_a_space(self):
        for first, second, expected in [
            ("今日は", "雨です", "今日は雨です\n"),
            ("今天，", "下雨", "今天，下雨\n"),
            ("今天,", "下雨", "今天,下雨\n"),
            ("오늘은", "비가 와요", "오늘은 비가 와요\n"),
            ("I use", "日本語", "I use 日本語\n"),
        ]:
            with self.subTest(first=first):
                text = self.transcript({"text": first}, {"text": second}, spans=2, subtitles=False)
                self.assertEqual(text, expected)

    def test_full_width_sentence_marks_start_a_new_line(self):
        for mark in "。？！؟":
            with self.subTest(mark=mark):
                text = self.transcript({"text": "一" + mark}, {"text": "二"}, spans=2, subtitles=False)
                self.assertEqual(text, f"一{mark}\n二\n")
