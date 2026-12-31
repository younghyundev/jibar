#!/usr/bin/env python3
"""Finds words of the app without English, and English that nothing uses.

The compiler lists what it takes as words to translate. A Korean literal it doesn't list would stay Korean.
"""
import json
import plistlib
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ENGLISH = ROOT / "Resources/en.lproj"
KOREAN = re.compile("[가-힣]")
# Compared with what Jira sends, or the language's own name.
NOT_WORDS = ('contains("할당")', '["시작 날짜", "Start date"]', 'Text(verbatim: "한국어")', '["다음을 사용하여 보냄", "Sent using"]', "/* \"대비 증가\"")


Place = tuple[str, int, int]


def compiled_keys(folder: Path) -> tuple[set[str], set[Place]]:
    # Its own build folder: files that need no compiling are not listed.
    command = ["swift", "build", "--package-path", ROOT, "--scratch-path", folder / "build",
               "-Xswiftc", "-emit-localized-strings", "-Xswiftc", "-emit-localized-strings-path", "-Xswiftc", folder]
    built = subprocess.run(command, capture_output=True, text=True)
    if built.returncode:
        sys.exit(built.stdout + built.stderr)
    keys, places = set(), set()
    for file in folder.glob("*.stringsdata"):
        data = json.loads(file.read_text())
        for entry in (entry for table in data["tables"].values() for entry in table):
            keys.add(entry["key"])
            places.add((Path(data["source"]).name, entry["location"]["startingLine"], entry["location"]["startingColumn"] - 1))
    return {key for key in keys if KOREAN.search(key)}, places


def read_literal(line: bytes, start: int) -> tuple[int, set[int]]:
    """Where the literal ends, and the places of its own text: without what stands inside \\(…)."""
    index, own = start + 1, set()
    while index < len(line) and line[index:index + 1] != b'"':
        if line[index:index + 2] == b"\\(":
            depth, index = 1, index + 2
            while depth and index < len(line):
                if line[index:index + 1] == b'"':
                    index, _ = read_literal(line, index)
                    continue
                depth += {b"(": 1, b")": -1}.get(line[index:index + 1], 0)
                index += 1
        else:
            own.add(index)
            index += 2 if line[index:index + 1] == b"\\" else 1
    return index + 1, own


def plain_literals(listed: set[Place]) -> list[str]:
    found = []
    for file in sorted(ROOT.glob("Sources/**/*.swift")):
        if file.name in ("DemoTransport.swift", "DemoStore.swift"):
            continue
        for number, line in enumerate(file.read_text().splitlines(), 1):
            if line.strip().startswith(("//", "/*")) or any(text in line for text in NOT_WORDS):
                continue
            code = line.encode()  # The compiler counts columns in bytes.
            words = [read_literal(code, start)[1] for name, at, start in listed if (name, at) == (file.name, number)]
            korean = (len(line[:match.start()].encode()) for match in KOREAN.finditer(line))
            if any(not any(place in word for word in words) for place in korean):
                found.append(f"{file.name}:{number}")
    return found


def main() -> None:
    converted = subprocess.run(["plutil", "-convert", "json", "-o", "-", ENGLISH / "Localizable.strings"], capture_output=True, check=True)
    strings = json.loads(converted.stdout)
    counts = plistlib.loads((ENGLISH / "Localizable.stringsdict").read_bytes())
    translations = {key: [text] for key, text in strings.items()} | {key: [entry["count"]["one"], entry["count"]["other"]] for key, entry in counts.items()}
    with tempfile.TemporaryDirectory() as folder:
        keys, places = compiled_keys(Path(folder))
    values = re.compile(r"%(?:\d+\$)?[-+0#]*\d*(?:\.\d+)?(?:hh|h|ll|l|q|z|t|j)?[@a-zA-Z%]")
    problems = {
        "without English": sorted(keys - translations.keys()),
        "not used": sorted(translations.keys() - keys - {"AppLanguage"}),
        "with other values than the Korean": sorted(key for key, texts in translations.items() if any(values.findall(text) != values.findall(key) for text in texts)),
        "not translatable": plain_literals(places),
    }
    for name, found in problems.items():
        for item in found:
            print(f"{name}: {item}", file=sys.stderr)
    if any(problems.values()):
        sys.exit(1)
    print(f"{len(keys)} words have English")


if __name__ == "__main__":
    main()
