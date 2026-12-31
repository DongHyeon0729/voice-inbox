import json
import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LOCALIZED = re.compile(r'String\(\s*localized:\s*"((?:[^"\\]|\\.)*)"')
# Every interpolation in the app is an integer.
INTERPOLATION = re.compile(r"\\\((?:[^()]|\([^()]*\))*\)")


class StringsTests(unittest.TestCase):
    def test_korean_translates_exactly_the_strings_the_app_uses(self):
        used = {
            INTERPOLATION.sub("%lld", key)
            for source in (ROOT / "Sources").rglob("*.swift")
            for key in LOCALIZED.findall(source.read_text(encoding="utf-8"))
        }
        table = ROOT / "Resources/ko.lproj/Localizable.strings"
        korean = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", table]))
        self.assertEqual(sorted(used - korean.keys()), [], "no Korean translation")
        self.assertEqual(sorted(korean.keys() - used), [], "unused Korean translation")
