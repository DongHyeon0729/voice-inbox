import json
import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LOCALIZED = re.compile(r'String\(\s*localized:\s*"((?:[^"\\]|\\.)*)"')
# Every interpolation in the app is an integer.
INTERPOLATION = re.compile(r"\\\((?:[^()]|\([^()]*\))*\)")


def read_plist(path):
    file = ROOT / "Resources" / path
    return json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", file]))


class StringsTests(unittest.TestCase):
    def test_korean_keeps_the_app_name_in_english(self):
        info = read_plist("Info.plist")
        info.update(read_plist("ko.lproj/InfoPlist.strings"))
        korean = read_plist("ko.lproj/Localizable.strings")
        self.assertEqual(info["CFBundleName"], "Voice Inbox")
        self.assertEqual(info["CFBundleDisplayName"], "Voice Inbox")
        self.assertEqual(korean["Voice Inbox"], "Voice Inbox")
        self.assertIn("Voice Inbox", korean["Quit Voice Inbox"])

    def test_korean_translates_exactly_the_strings_the_app_uses(self):
        used = {
            INTERPOLATION.sub("%lld", key)
            for source in (ROOT / "Sources").rglob("*.swift")
            for key in LOCALIZED.findall(source.read_text(encoding="utf-8"))
        }
        korean = read_plist("ko.lproj/Localizable.strings")
        self.assertEqual(sorted(used - korean.keys()), [], "no Korean translation")
        self.assertEqual(sorted(korean.keys() - used), [], "unused Korean translation")
