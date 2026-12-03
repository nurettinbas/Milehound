#!/usr/bin/env python3
"""Turn a recorded drive (DEBUG build, Documents/route-traces/*.jsonl) into a replay fixture.

Get the trace:
  Simulator: xcrun simctl get_app_container booted com.milehound.app data
             → <container>/Documents/route-traces/trace-YYYYMMDD-HHMMSS.jsonl
  Device:    Xcode → Window → Devices and Simulators → Milehound → Download Container…
             → AppData/Documents/route-traces/

Usage:
  python3 scripts/trace_to_fixture.py trace.jsonl --name kadikoy-fork \\
      [--from 120 --to 300] [--expect 210-236:right] [--shift 0.0123,-0.0456] [--print-timeline]

--expect FROM-TO:SIDE   seconds (trace time) where the card should have shown SIDE (left/right/none);
                        repeatable. Use --print-timeline to find the seconds.
--shift DLAT,DLON       moves every coordinate by a fixed offset so the fixture does not reveal where
                        you drove. Geometry, distances and turns are unchanged at city scale.
Writes MilehoundTests/Fixtures/RouteTraces/<name>.json. The replay test picks it up automatically.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "MilehoundTests" / "Fixtures" / "RouteTraces"


def load(path: Path):
    destination = None
    routes = []
    fixes = []
    for number, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not raw.strip():
            continue
        try:
            line = json.loads(raw)
        except json.JSONDecodeError:
            print(f"line {number}: not JSON, skipped (the app may have been stopped mid-write)", file=sys.stderr)
            continue
        kind = line.get("type")
        if kind == "destination":
            destination = line["coordinate"]
        elif kind == "route":
            routes.append(line)
        elif kind == "fix":
            fixes.append(line)
    return destination, routes, fixes


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("trace", type=Path)
    parser.add_argument("--name", help="fixture name (file name without .json)")
    parser.add_argument("--from", dest="start", type=float, default=None, help="first second to keep")
    parser.add_argument("--to", dest="end", type=float, default=None, help="last second to keep")
    parser.add_argument("--expect", action="append", default=[], help="FROM-TO:SIDE, repeatable")
    parser.add_argument("--shift", default=None, help="DLAT,DLON added to every coordinate")
    parser.add_argument("--print-timeline", action="store_true", help="print what the card showed per fix and exit")
    args = parser.parse_args()

    destination, routes, fixes = load(args.trace)
    if not destination or not routes or not fixes:
        print("trace has no destination, route or fixes", file=sys.stderr)
        return 1

    if args.print_timeline:
        last = None
        for index, fix in enumerate(fixes):
            shown = (fix.get("shownStep"), fix.get("shownSide"), fix.get("dist"))
            flag = " MISSED" if fix.get("missed") else ""
            if shown != last or flag:
                print(f"t={fix['t']:7.1f}s  step={shown[0]}  side={shown[1]}  dist={shown[2]}  "
                      f"off={fix.get('off')}  phase={fix.get('phase')}{flag}")
                last = shown
        for route in routes:
            print(f"route from fix {route['fromFix']}: {len(route['steps'])} steps")
        return 0

    if not args.name:
        print("--name is required", file=sys.stderr)
        return 2

    start = args.start if args.start is not None else fixes[0]["t"]
    end = args.end if args.end is not None else fixes[-1]["t"]
    kept_index = [i for i, fix in enumerate(fixes) if start <= fix["t"] <= end]
    if not kept_index:
        print("no fixes in that time range", file=sys.stderr)
        return 1
    first_kept = kept_index[0]

    dlat, dlon = 0.0, 0.0
    if args.shift:
        dlat, dlon = (float(part) for part in args.shift.split(","))

    def move(pair):
        return [round(pair[0] + dlat, 7), round(pair[1] + dlon, 7)]

    # The route in use when the kept range starts, and every reroute inside it.
    active = [r for r in routes if r["fromFix"] <= first_kept][-1:] + [r for r in routes if r["fromFix"] > first_kept
                                                                        and r["fromFix"] <= kept_index[-1]]
    out_routes = []
    for route in active:
        steps = []
        raw = route["steps"]
        legacy = any("start" in step for step in raw) and not any("at" in step for step in raw)
        for index, step in enumerate(raw):
            item = {"instruction": step["instruction"], "distanceMeters": step["distanceMeters"]}
            if legacy:
                # Older builds stored where each step's line starts and the bend into it. The instruction
                # belongs to the end of the line: the next step's start and the next step's bend.
                following = raw[index + 1] if index + 1 < len(raw) else None
                at = following.get("start") if following else route["coordinates"][-1]
                angle = following.get("turnAngle") if following else None
            else:
                at = step.get("at")
                angle = step.get("turnAngle")
            if at:
                item["at"] = move(at)
            if angle is not None:
                item["turnAngle"] = angle
            steps.append(item)
        out_routes.append({
            "fromFix": max(0, route["fromFix"] - first_kept),
            "coordinates": [move(c) for c in route["coordinates"]],
            "distanceMeters": route["distanceMeters"],
            "expectedTravelTime": route["expectedTravelTime"],
            "steps": steps,
        })

    t0 = fixes[first_kept]["t"]
    out_fixes = []
    for i in kept_index:
        fix = fixes[i]
        lat, lon = move([fix["lat"], fix["lon"]])
        item = {"t": round(fix["t"] - t0, 1), "lat": lat, "lon": lon,
                "course": fix.get("course", -1), "speed": fix.get("speed", -1)}
        if "shownStep" in fix:
            item["shownStep"] = fix["shownStep"]
            item["shownSide"] = fix.get("shownSide")
        out_fixes.append(item)

    expectations = []
    for spec in args.expect:
        try:
            span, side = spec.split(":")
            a, b = span.split("-")
            expectations.append({"from": float(a) - t0, "to": float(b) - t0, "side": side.strip()})
        except ValueError:
            print(f"bad --expect '{spec}', use FROM-TO:SIDE", file=sys.stderr)
            return 2

    fixture = {
        "destination": move(destination),
        "routes": out_routes,
        "fixes": out_fixes,
        "expectations": expectations,
    }
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    target = OUT_DIR / f"{args.name}.json"
    target.write_text(json.dumps(fixture, indent=1, ensure_ascii=False))
    print(f"wrote {target.relative_to(ROOT)}: {len(out_fixes)} fixes, {len(out_routes)} route(s), "
          f"{len(expectations)} expectation(s)")
    if not args.shift:
        print("note: real coordinates; add --shift before committing if the place is private")
    return 0


if __name__ == "__main__":
    sys.exit(main())
