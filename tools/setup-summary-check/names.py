#!/usr/bin/env python3
"""Checks that SetupSummary.swift knows every console, VDP, disk controller, card and drive the app has.

SetupSummary keeps its own names, because the Quick Look extension can't use the app's types.
A new "...Enabled" setting has to be described there, or listed in NOT_DESCRIBED here.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2] / "TiMac"
SUMMARY = (ROOT / "Emulator/HFDC/SetupSummary.swift").read_text()
NOT_DESCRIBED = {
    "CassetteAudioEnabled", "SpeechEnabled",    # sound, not what's fitted
    "HFDCEnabled",                              # older versions' setting, replaced by DiskController
}
errors = []


def body(path, start):
    """The source from `start` to the end of its block."""
    text = (ROOT / path).read_text()
    at = text.index(start)
    depth = 0
    for i in range(text.index("{", at), len(text)):
        depth += {"{": 1, "}": -1}.get(text[i], 0)
        if depth == 0:
            return text[at:i]
    sys.exit(f"{path}: no end to {start}")


def names(table):
    """One of SetupSummary's dictionaries."""
    found = re.search(rf"let {table}\b[^=]*= \[(.*?)\]", SUMMARY, re.S)
    return dict(re.findall(r'"([^"]+)": "([^"]*)"', found[1])) if found else {}


def compare(path, enum, table, suffix=""):
    title = body(path, f"enum {enum}:")
    title = title[title.index("var title: String"):]
    title = title[:title.index("\n    }\n")]
    app = {case: name.removesuffix(suffix) for case, name in re.findall(r'case \.(\w+):\s*return "([^"]*)"', title)}
    if len(app) < 3:
        sys.exit(f"{path}: can't read {enum}'s titles")
    known = names(table)
    for case, name in app.items():
        if known.get(case) != name:
            errors.append(f'{enum}.{case} is "{name}", but {table} has {known.get(case)!r}')


compare("Emulator/ConsoleModel.swift", "ConsoleModel", "consoleTitles")
compare("Emulator/VideoDisplayProcessor.swift", "VDPType", "vdpTitles", " (pico9918-core)")
compare("Models/SettingsModel.swift", "DiskController", "controllerTitles")

adapters = re.search(r"enum Adapter: String.*?\n\s*case ([^\n]*)", (ROOT / "Emulator/CF7Card.swift").read_text(), re.S)[1]
for raw in re.findall(r'"([^"]+)"', adapters):
    if raw not in names("adapterTitles"):
        errors.append(f"CF7Card.Adapter {raw} isn't in adapterTitles")

source = "\n".join(f.read_text() for f in ROOT.rglob("*.swift") if f.name != "SetupSummary.swift")
settings = set(re.findall(r'static let \w+ = "(\w+Enabled)"', source))
for keys in re.findall(r"static let enabledKeys = \[([^\]]*)\]", source):
    settings |= set(re.findall(r'"(\w+)"', keys))
if len(settings) < 10:
    sys.exit("can't find the cards' settings")
for key in sorted(settings - NOT_DESCRIBED):
    if f'"{key}"' not in SUMMARY:
        errors.append(f"{key} isn't described (or listed in NOT_DESCRIBED)")

media = body("Models/EmulatorStateModel.swift", "static var mediaKeys")
drives = re.findall(r'"(\w+Bookmark)', media)
for name in re.findall(r"DiskDrivesModel\.(\w+)", media):
    drives.append(re.search(rf'(?:let|func) {name}\b.*?"(\w+Bookmark)', source, re.S)[1])
if len(drives) != media.count("[\"") + media.count(".map") + media.count("[DiskDrivesModel"):
    sys.exit("can't read every line of mediaKeys")
for key in drives:
    if f'"{key}' not in SUMMARY:
        errors.append(f"what's in {key} isn't described")

for error in errors:
    print(f"error: SetupSummary.swift: {error}")
sys.exit(1 if errors else 0)
