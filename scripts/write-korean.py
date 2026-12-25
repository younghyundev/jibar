#!/usr/bin/env python3
"""Writes ko.lproj into a folder: the words of en.lproj, each as itself.

The code has the Korean, but macOS takes a word that ko.lproj lacks from the English.
"""
import json
import plistlib
import subprocess
import sys
from pathlib import Path

ENGLISH = Path(__file__).resolve().parent.parent / "Resources/en.lproj"


def main() -> None:
    folder = Path(sys.argv[1]) / "ko.lproj"
    folder.mkdir(exist_ok=True)
    converted = subprocess.run(["plutil", "-convert", "json", "-o", "-", ENGLISH / "Localizable.strings"], capture_output=True, check=True)
    strings = {key: key for key in json.loads(converted.stdout)} | {"AppLanguage": "ko"}
    (folder / "Localizable.strings").write_bytes(plistlib.dumps(strings, fmt=plistlib.FMT_BINARY))
    counts = plistlib.loads((ENGLISH / "Localizable.stringsdict").read_bytes())
    korean = {key: entry | {"count": {name: value for name, value in entry["count"].items() if name != "one"} | {"other": key}} for key, entry in counts.items()}
    (folder / "Localizable.stringsdict").write_bytes(plistlib.dumps(korean, fmt=plistlib.FMT_BINARY))


if __name__ == "__main__":
    main()
