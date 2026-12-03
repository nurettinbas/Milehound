#!/usr/bin/env python3
"""Focused unit-test runner with live progress, hang detection and resume.

Usage:
  python3 scripts/test_focus.py                 # turn-guidance suite
  python3 scripts/test_focus.py --suite all     # every MilehoundTests class
  python3 scripts/test_focus.py --only RouteMatcherTests[/testName]
  python3 scripts/test_focus.py --resume        # unfinished + failed tests of the last run
  python3 scripts/test_focus.py --failed        # only the failures of the last run
  python3 scripts/test_focus.py --no-build      # skip build-for-testing

Environment: DESTINATION overrides the simulator (xcodebuild -destination value).
State lives in build/test-focus/: last-run.json (per-test results, written as tests finish),
run.log (full xcodebuild output), hang-*.txt (stack samples of tests that stopped moving).
"""

from __future__ import annotations

import argparse
import json
import os
import re
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
STATE_DIR = ROOT / "build" / "test-focus"
STATE_FILE = STATE_DIR / "last-run.json"
LOG_FILE = STATE_DIR / "run.log"
DERIVED = ROOT / "build" / "DerivedData"
TEST_ROOT = ROOT / "MilehoundTests"
TARGET = "MilehoundTests"

SUITES = {
    "turn": [
        "RouteMatcherTests",
        "PlannedRouteProgressTests",
        "PlannedRouteStoreTests",
        "TurnApproachTests",
        "TurnScenarioReplayTests",
        "RouteMatcherPerformanceTests",
        "TurnApproachSnapshotTests",
        "LiveFollowPlannedRouteSnapshotTests",
    ],
}

PER_TEST_ALLOWANCE = 60
MAX_TEST_ALLOWANCE = 180
# Below the per-test allowance, so the stack is sampled before xcodebuild kills the test.
HANG_WARN_SECONDS = 45

CASE_RE = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' (started|passed|failed|skipped)(?: \((\d+\.\d+) seconds\))?")
TIMEOUT_RE = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' exceeded execution time allowance")
ERROR_RE = re.compile(r"error: -\[(\w+)\.(\w+) (\w+)\] : (.*)")
PNG_RE = re.compile(r"file://(\S+?\.png)")
RESTART_RE = re.compile(r"Restarting after unexpected exit, crash, or test timeout")
COMPILE_RE = re.compile(r"^(SwiftCompile|CompileSwift|CompileC) ")

IS_TTY = sys.stdout.isatty()
BAR_WIDTH = 20


def say(text: str = "") -> None:
    if IS_TTY:
        sys.stdout.write("\r\033[K")
    print(text, flush=True)


def live(text: str) -> None:
    if IS_TTY:
        sys.stdout.write("\r\033[K" + text[: max(20, os.get_terminal_size().columns - 1)])
        sys.stdout.flush()


def clock(seconds: float) -> str:
    seconds = int(seconds)
    return f"{seconds // 60:02d}:{seconds % 60:02d}"


# ---------------------------------------------------------------- selection

def class_files() -> dict[str, Path]:
    found: dict[str, Path] = {}
    pattern = re.compile(r"^\s*(?:final\s+)?class\s+(\w+)\s*:\s*XCTestCase", re.M)
    for path in TEST_ROOT.rglob("*.swift"):
        for name in pattern.findall(path.read_text(encoding="utf-8", errors="ignore")):
            found[name] = path
    return found


def static_tests(classes: list[str], files: dict[str, Path]) -> list[str]:
    """Fallback count: `func test…` per class file (one class per file in this repo)."""
    tests: list[str] = []
    for name in classes:
        text = files[name].read_text(encoding="utf-8", errors="ignore")
        for test in re.findall(r"^\s*(?:@MainActor\s+)?func (test\w*)\s*\(", text, re.M):
            tests.append(f"{name}/{test}")
    return tests


def enumerate_tests(destination: str, only: list[str]) -> list[str] | None:
    out = STATE_DIR / "enumeration.json"
    out.unlink(missing_ok=True)
    cmd = base_cmd("test-without-building", destination) + [
        "-enumerate-tests",
        "-test-enumeration-style", "flat",
        "-test-enumeration-format", "json",
        "-test-enumeration-output-path", str(out),
    ] + [f"-only-testing:{TARGET}/{item}" for item in only]
    try:
        subprocess.run(cmd, cwd=ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=240)
        data = json.loads(out.read_text())
    except Exception:
        return None
    tests: list[str] = []

    def walk(node):
        if isinstance(node, dict):
            node = {key: value for key, value in node.items() if key != "disabledTests"}
            ident = node.get("identifier") or node.get("name")
            if isinstance(ident, str) and ident.count("/") >= 1 and "test" in ident.split("/")[-1]:
                parts = ident.strip("/").split("/")
                if len(parts) >= 2:
                    tests.append(f"{parts[-2]}/{parts[-1].rstrip('()')}")
            for value in node.values():
                walk(value)
        elif isinstance(node, list):
            for item in node:
                walk(item)

    walk(data)
    return sorted(set(tests)) or None


# ---------------------------------------------------------------- xcodebuild

def pick_destination() -> str:
    if os.environ.get("DESTINATION"):
        return os.environ["DESTINATION"]
    listing = subprocess.run(["xcrun", "simctl", "list", "devices", "booted"], capture_output=True, text=True).stdout
    for line in listing.splitlines():
        match = re.search(r"^\s+(iPhone[^(]*)\(([0-9A-F-]{36})\) \(Booted\)", line)
        if match and "Duo" not in match.group(1):
            return f"platform=iOS Simulator,id={match.group(2)}"
    return subprocess.run([str(ROOT / "scripts/ci_pick_simulator.sh")], capture_output=True, text=True).stdout.strip()


def sim_id(destination: str) -> str | None:
    match = re.search(r"id=([0-9A-Fa-f-]{36})", destination)
    return match.group(1) if match else None


def prepare_simulator(destination: str) -> None:
    ident = sim_id(destination)
    if not ident:
        return
    subprocess.run(["xcrun", "simctl", "boot", ident], capture_output=True)
    # Same as run_tests.sh: repeating animations keep XCTest from reaching quiescence.
    subprocess.run(["xcrun", "simctl", "spawn", ident, "defaults", "write", "com.apple.Accessibility",
                    "ReduceMotionEnabled", "-int", "1"], capture_output=True)


def base_cmd(action: str, destination: str) -> list[str]:
    return [
        "xcodebuild", action,
        "-project", "Milehound.xcodeproj",
        "-scheme", "Milehound",
        "-destination", destination,
        "-derivedDataPath", str(DERIVED),
    ]


def build(destination: str, log) -> bool:
    say("▸ Derleme (build-for-testing)…")
    started = time.time()
    compiled = 0
    proc = subprocess.Popen(base_cmd("build-for-testing", destination), cwd=ROOT,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
    errors: list[str] = []
    spinner = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"
    tick = 0
    for line in proc.stdout:
        log.write(line)
        if COMPILE_RE.match(line):
            compiled += 1
        if " error: " in line and len(errors) < 15:
            errors.append(line.strip())
        tick += 1
        live(f"  {spinner[tick % len(spinner)]} derleniyor  {clock(time.time() - started)}  {compiled} adım")
    proc.wait()
    if proc.returncode != 0:
        say(f"✗ Derleme başarısız ({clock(time.time() - started)})")
        for line in errors:
            say("  " + line[:220])
        return False
    detail = f"{compiled} derleme adımı" if compiled else "kaynaklar güncel"
    say(f"✓ Derleme tamam ({clock(time.time() - started)}, {detail})")
    return True


# ---------------------------------------------------------------- state

def load_state() -> dict | None:
    try:
        return json.loads(STATE_FILE.read_text())
    except Exception:
        return None


def save_state(state: dict) -> None:
    tmp = STATE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, indent=1, ensure_ascii=False))
    tmp.replace(STATE_FILE)


# ---------------------------------------------------------------- hang watch

def host_pid(destination: str) -> str | None:
    ident = sim_id(destination)
    if not ident:
        return None
    out = subprocess.run(["pgrep", "-f", f"Devices/{ident}/.*Milehound.app/Milehound"],
                         capture_output=True, text=True).stdout.split()
    return out[-1] if out else None


def sample_hang(destination: str, test: str) -> Path | None:
    pid = host_pid(destination)
    if not pid:
        return None
    raw = subprocess.run(["sample", pid, "2", "-mayDie"], capture_output=True, text=True).stdout
    keep = [re.sub(r"^[\s+!:|]*", "", line) for line in raw.splitlines()
            if re.search(r"MilehoundTests|Milehound\.debug|XCTWaiter|swift_task|await", line)]
    path = STATE_DIR / f"hang-{test.replace('/', '.')}.txt"
    path.write_text("\n".join(dict.fromkeys(keep)) or raw)
    return path


# ---------------------------------------------------------------- run

def run_tests(destination: str, selection: list[str], expected: list[str], state: dict, log) -> int:
    total = len(expected)
    results = state["tests"]
    for test in expected:
        results.setdefault(test, {"status": "pending"})
        if results[test]["status"] != "passed":
            results[test] = {"status": "pending"}
    save_state(state)

    cmd = base_cmd("test-without-building", destination) + [
        "-parallel-testing-enabled", "NO",
        "-test-timeouts-enabled", "YES",
        "-default-test-execution-time-allowance", str(PER_TEST_ALLOWANCE),
        "-maximum-test-execution-time-allowance", str(MAX_TEST_ALLOWANCE),
    ] + [f"-only-testing:{TARGET}/{item}" for item in selection]

    started = time.time()
    done = passed = failed = 0
    current: list[str | None] = [None]
    last_move = [time.time()]
    warned: set[str] = set()
    next_marker = [10]
    stop = threading.Event()

    def line_text() -> str:
        share = done / total if total else 1
        filled = int(share * BAR_WIDTH)
        bar = "█" * filled + "░" * (BAR_WIDTH - filled)
        now = f"  ▶ {current[0]}" if current[0] else ""
        return f"[{bar}] {int(share * 100):3d}%  {done}/{total}  ✓{passed} ✗{failed}  {clock(time.time() - started)}{now}"

    def watchdog():
        while not stop.wait(1):
            live(line_text())
            test = current[0]
            if test and test not in warned and time.time() - last_move[0] > HANG_WARN_SECONDS:
                warned.add(test)
                path = sample_hang(destination, test)
                say(f"⚠ {test} {HANG_WARN_SECONDS} sn'dir ilerlemiyor (süre sınırı {PER_TEST_ALLOWANCE} sn)."
                    + (f" Yığın örneği: {path}" if path else ""))
                results.setdefault(test, {})["hangSample"] = str(path) if path else None

    watcher = threading.Thread(target=watchdog, daemon=True)
    watcher.start()

    proc = subprocess.Popen(cmd, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, bufsize=1, start_new_session=True)

    def interrupt(*_):
        stop.set()
        try:
            os.killpg(proc.pid, signal.SIGTERM)
        except Exception:
            pass
        save_state(state)
        say("\n■ Durduruldu. Kaldığı yerden sürdürmek için: python3 scripts/test_focus.py --resume")
        sys.exit(130)

    signal.signal(signal.SIGINT, interrupt)
    signal.signal(signal.SIGTERM, interrupt)

    for line in proc.stdout:
        log.write(line)
        timeout = TIMEOUT_RE.search(line)
        if timeout or (RESTART_RE.search(line) and current[0]):
            # xcodebuild kills the test host here and prints no "failed" line for this test.
            test = f"{timeout.group(2)}/{timeout.group(3)}" if timeout else current[0]
            entry = results.setdefault(test, {})
            if entry.get("status") in ("passed", "failed", "skipped"):
                continue
            entry["timedOut" if timeout else "crashed"] = True
            entry["status"] = "failed"
            entry["seconds"] = round(time.time() - last_move[0], 1)
            current[0] = None
            last_move[0] = time.time()
            done += 1
            failed += 1
            say(f"{'⏱' if timeout else '💥'} {test} ({'süre aşımı' if timeout else 'çöktü'})")
            save_state(state)
            continue
        error = ERROR_RE.search(line)
        if error:
            test = f"{error.group(2)}/{error.group(3)}"
            messages = results.setdefault(test, {}).setdefault("messages", [])
            if len(messages) < 6:
                messages.append(error.group(4).strip()[:300])
            continue
        png = PNG_RE.search(line)
        if png and current[0]:
            images = results.setdefault(current[0], {}).setdefault("images", [])
            if png.group(1) not in images:
                images.append(png.group(1))
            continue
        case = CASE_RE.search(line)
        if not case:
            continue
        test = f"{case.group(2)}/{case.group(3)}"
        verb = case.group(4)
        last_move[0] = time.time()
        entry = results.setdefault(test, {})
        if verb == "started":
            current[0] = test
            entry["status"] = "running"
            save_state(state)
            continue
        entry["status"] = verb
        entry["seconds"] = float(case.group(5) or 0)
        current[0] = None
        done += 1
        if verb == "failed":
            failed += 1
            mark = "⏱" if entry.get("timedOut") else "✗"
            say(f"{mark} {test} ({entry['seconds']:.1f} sn)")
            for message in entry.get("messages", [])[:2]:
                say(f"    {message[:200]}")
        else:
            passed += 1
            if not IS_TTY and entry["seconds"] >= 5:
                say(f"✓ {test} ({entry['seconds']:.1f} sn)")
        save_state(state)
        if not IS_TTY and total and done * 100 // total >= next_marker[0]:
            say(line_text())
            next_marker[0] = (done * 100 // total) // 10 * 10 + 10

    proc.wait()
    stop.set()
    say(line_text())
    state["finishedAt"] = time.strftime("%Y-%m-%d %H:%M:%S")
    state["exitCode"] = proc.returncode
    save_state(state)
    return proc.returncode


def summary(state: dict, expected: list[str]) -> int:
    results = state["tests"]
    rows = {key: results.get(key, {}) for key in expected}
    passed = [k for k, v in rows.items() if v.get("status") == "passed"]
    skipped = [k for k, v in rows.items() if v.get("status") == "skipped"]
    failed = [k for k, v in rows.items() if v.get("status") == "failed"]
    unfinished = [k for k, v in rows.items() if v.get("status") in ("pending", "running", None)]
    timed = [k for k in failed if rows[k].get("timedOut")]
    crashed = [k for k in failed if rows[k].get("crashed")]
    say("")
    say("=== Özet ===")
    say(f"  Geçen        {len(passed)}")
    if skipped:
        say(f"  Atlanan      {len(skipped)}  ({', '.join(skipped[:3])})")
    notes = ", ".join(x for x in [f"süre aşımı: {len(timed)}" if timed else "", f"çökme: {len(crashed)}" if crashed else ""] if x)
    say(f"  Başarısız    {len(failed)}" + (f"  ({notes})" if notes else ""))
    say(f"  Çalışmayan   {len(unfinished)}")
    slow = sorted(((v.get("seconds", 0), k) for k, v in rows.items() if v.get("seconds")), reverse=True)[:5]
    if slow:
        say("  En yavaş:")
        for seconds, key in slow:
            say(f"    {seconds:6.1f} sn  {key}")
    for key in failed:
        say(f"  ✗ {key}")
        for message in rows[key].get("messages", [])[:3]:
            say(f"      {message[:200]}")
        for image in rows[key].get("images", [])[:4]:
            say(f"      görüntü: {image}")
        if rows[key].get("hangSample"):
            say(f"      yığın: {rows[key]['hangSample']}")
    if unfinished:
        say("  Çalışmayanlar: " + ", ".join(unfinished[:8]) + (" …" if len(unfinished) > 8 else ""))
    say(f"  Kayıt: {LOG_FILE}")
    if failed or unfinished:
        say("  Sürdür: python3 scripts/test_focus.py --resume   ·   Yalnız hatalar: --failed")
        return 1
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--suite", default="turn", help="turn (default) or all")
    parser.add_argument("--only", action="append", default=[], help="Class or Class/testName; repeatable")
    parser.add_argument("--resume", action="store_true", help="run unfinished and failed tests of the last run")
    parser.add_argument("--failed", action="store_true", help="run only the failures of the last run")
    parser.add_argument("--no-build", action="store_true", help="skip build-for-testing")
    args = parser.parse_args()

    STATE_DIR.mkdir(parents=True, exist_ok=True)
    os.chdir(ROOT)
    files = class_files()
    previous = load_state()

    if args.resume or args.failed:
        if not previous:
            say("Önceki çalışma kaydı yok; önce normal çalıştırın.")
            return 2
        wanted = ("failed",) if args.failed else ("failed", "pending", "running")
        selection = sorted(k for k, v in previous["tests"].items() if v.get("status") in wanted)
        if not selection:
            say("Tekrar çalışacak test yok: önceki çalışma tamamen geçmiş.")
            return 0
        expected = selection
        state = previous
        label = "hatalar" if args.failed else "sürdürme"
    else:
        if args.only:
            selection = args.only
        elif args.suite == "all":
            selection = sorted(files)
        elif args.suite in SUITES:
            selection = [name for name in SUITES[args.suite] if name in files]
            missing = [name for name in SUITES[args.suite] if name not in files]
            if missing:
                say("ℹ Henüz olmayan sınıflar atlandı: " + ", ".join(missing))
        else:
            say(f"Bilinmeyen paket: {args.suite}")
            return 2
        expected = []
        state = {"suite": args.suite, "selection": selection, "startedAt": time.strftime("%Y-%m-%d %H:%M:%S"),
                 "tests": {}}
        label = args.suite if not args.only else "seçili"

    destination = pick_destination()
    say(f"▸ Simülatör: {destination}")
    prepare_simulator(destination)

    with LOG_FILE.open("w", encoding="utf-8") as log:
        if not args.no_build and not build(destination, log):
            return 1
        if not expected:
            live("  testler listeleniyor…")
            expected = enumerate_tests(destination, selection) or []
            if not expected:
                classes = [item.split("/")[0] for item in selection]
                plain = [c for c in classes if c in files]
                expected = static_tests(plain, files) + [i for i in selection if "/" in i]
            # Keep only tests that belong to the selection.
            expected = [t for t in expected if any(t == s or t.startswith(s + "/") for s in selection)]
        say(f"▸ Test ({label}): {len(expected)} test")
        run_tests(destination, selection, expected, state, log)

    return summary(state, expected)


if __name__ == "__main__":
    sys.exit(main())
