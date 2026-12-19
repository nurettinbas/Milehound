#!/usr/bin/env python3
"""Register new Swift files from flat app folders in the Milehound app target.

Only top-level files in the folders below are handled. Existing references are left alone.
Run with --dry-run to list what would be added.
"""

from __future__ import annotations

import re
import sys
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PBX = ROOT / "Milehound.xcodeproj" / "project.pbxproj"

APP_GROUP = "A50000000000000000000002"
APP_SOURCES_PHASE = "A70000000000000000000001"
INTELLIGENCE_GROUP = "A5INTELLIGENCE0000000001"

FOLDER_GROUPS = {
    "Intelligence": INTELLIGENCE_GROUP,
    "Intents": "A5000000000000000000000A",
    "Services": "A50000000000000000000006",
    "Models": "A50000000000000000000005",
    "ViewModels": "A50000000000000000000007",
    "Views": "A50000000000000000000008",
    "Utilities": "A50000000000000000000009",
    "Views/VehicleCare": "A5VCAREGRP000000000001",
}


def new_id() -> str:
    return uuid.uuid4().hex[:24].upper()


def insert_after(text: str, anchor: str, block: str) -> str:
    index = text.index(anchor) + len(anchor)
    return text[:index] + block + text[index:]


def definition_start(text: str, object_id: str) -> int:
    match = re.search(rf"\n\t\t{object_id} /\* [^*]+ \*/ = \{{", text)
    if match is None:
        raise SystemExit(f"missing definition for {object_id}")
    return match.start()


def insert_into_children(text: str, group_id: str, line: str) -> str:
    start = definition_start(text, group_id)
    children = text.index("children = (\n", start) + len("children = (\n")
    return text[:children] + line + text[children:]


def insert_into_phase(text: str, phase_id: str, line: str) -> str:
    start = definition_start(text, phase_id)
    files = text.index("files = (\n", start) + len("files = (\n")
    return text[:files] + line + text[files:]


def main() -> int:
    dry_run = "--dry-run" in sys.argv
    text = PBX.read_text()
    added: list[str] = []

    if f"\t\t{INTELLIGENCE_GROUP} /* Intelligence */ = {{" not in text:
        intelligence_dir = ROOT / "Milehound" / "Intelligence"
        if intelligence_dir.exists() and not dry_run:
            group = (
                f"\t\t{INTELLIGENCE_GROUP} /* Intelligence */ = {{\n"
                "\t\t\tisa = PBXGroup;\n"
                "\t\t\tchildren = (\n"
                "\t\t\t);\n"
                "\t\t\tpath = Intelligence;\n"
                "\t\t\tsourceTree = \"<group>\";\n"
                "\t\t};\n"
            )
            text = insert_after(text, "/* Begin PBXGroup section */\n", group)
            text = insert_into_children(text, APP_GROUP, f"\t\t\t\t{INTELLIGENCE_GROUP} /* Intelligence */,\n")

    for folder, group_id in FOLDER_GROUPS.items():
        directory = ROOT / "Milehound" / folder
        if not directory.exists():
            continue
        for path in sorted(directory.glob("*.swift")):
            name = path.name
            if f"/* {name} in Sources */" in text or f"path = {name};" in text:
                continue
            added.append(path.relative_to(ROOT).as_posix())
            if dry_run:
                continue
            file_id, build_id = new_id(), new_id()
            text = insert_after(
                text,
                "/* Begin PBXFileReference section */\n",
                f"\t\t{file_id} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {name}; sourceTree = \"<group>\"; }};\n",
            )
            text = insert_after(
                text,
                "/* Begin PBXBuildFile section */\n",
                f"\t\t{build_id} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {file_id} /* {name} */; }};\n",
            )
            text = insert_into_children(text, group_id, f"\t\t\t\t{file_id} /* {name} */,\n")
            text = insert_into_phase(text, APP_SOURCES_PHASE, f"\t\t\t\t{build_id} /* {name} in Sources */,\n")

    if not dry_run:
        PBX.write_text(text)
    for item in added:
        print(("would add " if dry_run else "added ") + item)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
