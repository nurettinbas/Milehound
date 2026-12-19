#!/usr/bin/env python3
"""Test runner with live progress, time-left estimate, hang detection and resume.

Usage:
  python3 scripts/test_focus.py                         # turn-guidance suite (unit)
  python3 scripts/test_focus.py --suite all             # every MilehoundTests class
  python3 scripts/test_focus.py --suite all --target all  # unit + UI tests (what run_tests.sh uses)
  python3 scripts/test_focus.py --suite recap --target all
  python3 scripts/test_focus.py --only RouteMatcherTests[/testName]
  python3 scripts/test_focus.py --resume                # unfinished + failed tests of the last run
  python3 scripts/test_focus.py --failed                # only the failures of the last run
  python3 scripts/test_focus.py --no-build              # skip build-for-testing

Live line (one updating line in a terminal; a new line every 5 % or 15 s when piped):
  Testler: %41 · 552/1344 test · çalışan 1 · ✓548 ✗2 ↷2 · 06:12 geçti · ~08:40 kaldı · iPhone · ▶ Class/testName
Percent, done/total, elapsed and time left always cover the WHOLE run (every device pass),
never just the current pass. Elapsed counts from the runner's start, build included.
The same sentence is written to build/test-focus/status.txt on every update.

Environment: DESTINATION overrides the simulator (xcodebuild -destination value);
PAD_DESTINATION adds an iPad pass after the iPhone pass.
State lives in build/test-focus/: last-run.json (per-test results, written as tests finish),
durations.json (per-test seconds across runs, feeds the time-left estimate),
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
DURATIONS_FILE = STATE_DIR / "durations.json"
LOG_FILE = STATE_DIR / "run.log"
STATUS_FILE = STATE_DIR / "status.txt"
DERIVED = ROOT / "build" / "DerivedData"
TARGETS = {
    "unit": ("MilehoundTests", ROOT / "MilehoundTests"),
    "ui": ("MilehoundUITests", ROOT / "MilehoundUITests"),
}

SUITES = {
    "turn": [
        "RouteMatcherTests",
        "PlannedRouteProgressTests",
        "PlannedRouteStoreTests",
        "TurnApproachTests",
        "ManeuverMergeTests",
        "TurnScenarioReplayTests",
        "RouteMatcherPerformanceTests",
        "TurnApproachSnapshotTests",
        "LiveFollowPlannedRouteSnapshotTests",
    ],
    "recap": [
        "YearRecapSnapshotTests",
        "YearRecapLayoutSnapshotTests",
        "TabSelectionTests",
        "AppNotificationStoreTests",
        "RecapSeasonUITests",
        "RecapSeasonDuoUITests",
        "RecapOffSeasonUITests",
    ],
}

# Unit tests finish in seconds; a UI test launches the app, so it gets a longer leash.
ALLOWANCE = {"unit": (60, 180, 45), "ui": (240, 600, 180)}  # default, maximum, hang warning
FALLBACK_SECONDS = {"unit": 0.5, "ui": 25.0}

CASE_RE = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' (started|passed|failed|skipped)(?: \((\d+\.\d+) seconds\))?")
TIMEOUT_RE = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' exceeded execution time allowance")
ERROR_RE = re.compile(r"error: -\[(\w+)\.(\w+) (\w+)\] : (.*)")
PNG_RE = re.compile(r"file://(\S+?\.png)")
RESTART_RE = re.compile(r"Restarting after unexpected exit, crash, or test timeout")
COMPILE_RE = re.compile(r"^(SwiftCompile|CompileSwift|CompileC) ")
CLASS_RE = re.compile(r"^\s*(?:final\s+|open\s+)?class\s+(\w+)\s*:\s*(\w+)", re.M)
FUNC_RE = re.compile(r"^\s*(?:@MainActor\s+)?(?:override\s+)?func (test\w*)\s*\(", re.M)

IS_TTY = sys.stdout.isatty()
PIPED_EVERY_PERCENT = 5
PIPED_EVERY_SECONDS = 15
PIPED_MIN_GAP_SECONDS = 3


def write_status(text: str) -> None:
    """Latest one-line progress for agents. Always the whole-run totals, never a phase fraction."""
    try:
        STATUS_FILE.write_text(text.rstrip() + "\n", encoding="utf-8")
    except OSError:
        pass


def say(text: str = "") -> None:
    if IS_TTY:
        sys.stdout.write("\r\033[K")
    print(text, flush=True)
    if text.startswith(("Testler:", "▸ Toplam:", "▸ Derleme", "Derleme:", "✓ Derleme", "✗ Derleme",
                        "▸ Testler sayılıyor", "▸ Derleme bekleniyor")):
        write_status(text)


def live(text: str) -> None:
    write_status(text)
    if IS_TTY:
        try:
            width = os.get_terminal_size().columns - 1
        except OSError:
            width = 160
        sys.stdout.write("\r\033[K" + text[: max(20, width)])
        sys.stdout.flush()


def clock(seconds: float) -> str:
    seconds = int(max(0, seconds))
    if seconds >= 3600:
        return f"{seconds // 3600}:{seconds % 3600 // 60:02d}:{seconds % 60:02d}"
    return f"{seconds // 60:02d}:{seconds % 60:02d}"


# ---------------------------------------------------------------- selection

class Catalog:
    """Test classes in the chosen targets, with inheritance (UI cases subclass a base case)."""

    def __init__(self, kinds: list[str]):
        self.target_of: dict[str, str] = {}
        self.kind_of: dict[str, str] = {}
        self.parent: dict[str, str] = {}
        self.own_tests: dict[str, list[str]] = {}
        for kind in kinds:
            target, folder = TARGETS[kind]
            for path in folder.rglob("*.swift"):
                text = path.read_text(encoding="utf-8", errors="ignore")
                matches = list(CLASS_RE.finditer(text))
                for index, match in enumerate(matches):
                    end = matches[index + 1].start() if index + 1 < len(matches) else len(text)
                    name, parent = match.group(1), match.group(2)
                    self.parent[name] = parent
                    self.target_of[name] = target
                    self.kind_of[name] = kind
                    self.own_tests[name] = FUNC_RE.findall(text[match.start():end])
        self.classes = sorted(name for name in self.parent if self._is_test_case(name))

    def _is_test_case(self, name: str) -> bool:
        seen = set()
        while name in self.parent and name not in seen:
            seen.add(name)
            name = self.parent[name]
        return name == "XCTestCase"

    def static_tests(self, name: str) -> list[str]:
        """Fallback count: own `func test…` plus inherited ones."""
        names: list[str] = []
        cursor, seen = name, set()
        while cursor in self.own_tests and cursor not in seen:
            seen.add(cursor)
            names.extend(self.own_tests[cursor])
            cursor = self.parent.get(cursor, "")
        return [f"{name}/{test}" for test in dict.fromkeys(names)]

    def kind(self, test: str) -> str:
        return self.kind_of.get(test.split("/")[0], "unit")

    def only_args(self, selection: list[str], whole_targets: list[str] | None) -> list[str]:
        if whole_targets:
            return [f"-only-testing:{target}" for target in whole_targets]
        args = []
        for item in selection:
            target = self.target_of.get(item.split("/")[0])
            if target:
                args.append(f"-only-testing:{target}/{item}")
        return args


def enumerate_tests(destination: str, only: list[str]) -> list[str] | None:
    out = STATE_DIR / "enumeration.json"
    out.unlink(missing_ok=True)
    cmd = base_cmd("test-without-building", destination) + [
        "-enumerate-tests",
        "-test-enumeration-style", "flat",
        "-test-enumeration-format", "json",
        "-test-enumeration-output-path", str(out),
    ] + only
    try:
        subprocess.run(cmd, cwd=ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=300)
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

def pick_destination(explicit: str | None) -> str:
    if explicit:
        return explicit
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
    last_piped = time.time()
    for line in proc.stdout:
        log.write(line)
        if COMPILE_RE.match(line):
            compiled += 1
        if " error: " in line and len(errors) < 15:
            errors.append(line.strip())
        tick += 1
        text = (f"Derleme: {clock(time.time() - started)} geçti · {compiled} adım · "
                f"toplam test sayısı derlemeden sonra")
        live(f"  {spinner[tick % len(spinner)]} {text}")
        if not IS_TTY and time.time() - last_piped >= PIPED_EVERY_SECONDS:
            last_piped = time.time()
            say(text)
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

def load_json(path: Path) -> dict | None:
    try:
        return json.loads(path.read_text())
    except Exception:
        return None


def save_json(path: Path, value: dict) -> None:
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(value, indent=1, ensure_ascii=False))
    tmp.replace(path)


def state_file(device: str) -> Path:
    return STATE_FILE if device == "iphone" else STATE_DIR / f"last-run-{device}.json"


# ---------------------------------------------------------------- time left

class Estimator:
    """Seconds left = known per-test history, else this run's average for unit / UI, else a default."""

    def __init__(self, catalog: Catalog, history: dict[str, float]):
        self.catalog = catalog
        self.history = history
        self.run_totals = {"unit": [0.0, 0], "ui": [0.0, 0]}

    def note(self, test: str, seconds: float) -> None:
        if seconds <= 0:
            return
        bucket = self.run_totals[self.catalog.kind(test)]
        bucket[0] += seconds
        bucket[1] += 1
        self.history[test] = round(seconds, 2)

    def _kind_average(self, kind: str) -> float:
        total, count = self.run_totals[kind]
        if count >= 3:
            return total / count
        past = [value for key, value in self.history.items() if self.catalog.kind(key) == kind]
        if past:
            return sum(past) / len(past)
        return FALLBACK_SECONDS[kind]

    def seconds_left(self, remaining: list[str], running: str | None, running_for: float) -> float:
        averages = {kind: self._kind_average(kind) for kind in ("unit", "ui")}
        total = 0.0
        for test in remaining:
            expected = self.history.get(test) or averages[self.catalog.kind(test)]
            if test == running:
                expected = max(0.0, expected - running_for)
            total += expected
        return total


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
            if re.search(r"MilehoundTests|MilehoundUITests|Milehound\.debug|XCTWaiter|swift_task|await", line)]
    path = STATE_DIR / f"hang-{test.replace('/', '.')}.txt"
    path.write_text("\n".join(dict.fromkeys(keep)) or raw)
    return path


# ---------------------------------------------------------------- run

def run_tests(
    destination: str,
    only: list[str],
    expected: list[str],
    state: dict,
    device: str,
    catalog: Catalog,
    estimator: Estimator,
    result_bundle: str | None,
    log,
    overall: dict,
) -> int:
    total = len(expected)
    results = state["tests"]
    path = state_file(device)
    for test in expected:
        results.setdefault(test, {"status": "pending"})
        if results[test]["status"] != "passed":
            results[test] = {"status": "pending"}
    save_json(path, state)

    kinds = {catalog.kind(test) for test in expected} or {"unit"}
    default_allowance, max_allowance, _ = ALLOWANCE["ui" if "ui" in kinds else "unit"]
    cmd = base_cmd("test-without-building", destination) + [
        "-parallel-testing-enabled", "NO",
        "-test-timeouts-enabled", "YES",
        "-default-test-execution-time-allowance", str(default_allowance),
        "-maximum-test-execution-time-allowance", str(max_allowance),
    ] + only
    if result_bundle:
        subprocess.run(["rm", "-rf", result_bundle])
        cmd += ["-resultBundlePath", result_bundle]

    started = time.time()
    counts = {"done": 0, "passed": 0, "failed": 0, "skipped": 0}
    finished: set[str] = set()
    current: list[str | None] = [None]
    last_move = [time.time()]
    warned: set[str] = set()
    piped = {"percent": PIPED_EVERY_PERCENT, "at": time.time()}
    stop = threading.Event()

    def grand() -> tuple[int, int]:
        # Whole run: passes already finished + this pass + passes still to come.
        return overall["done_before"] + counts["done"], overall["done_before"] + total + overall["after_count"]

    def line_text() -> str:
        done, all_tests = grand()
        share = min(1.0, done / all_tests) if all_tests else 1.0
        remaining = [test for test in expected if test not in finished]
        left = estimator.seconds_left(remaining, current[0], time.time() - last_move[0]) + overall["after_seconds"]
        eta = f"~{clock(left)} kaldı" if done < all_tests else "bitti"
        running = 1 if current[0] else 0
        now = f" · ▶ {current[0]}" if current[0] else ""
        device = overall.get("pass_title") or ""
        device_bit = f" · {device}" if device else ""
        return (f"Testler: %{int(share * 100)} · {done}/{all_tests} test · çalışan {running} · "
                f"✓{overall['passed'] + counts['passed']} ✗{overall['failed'] + counts['failed']} "
                f"↷{overall['skipped'] + counts['skipped']} · "
                f"{clock(time.time() - overall['started'])} geçti · {eta}{device_bit}{now}")

    def maybe_pipe_line(force: bool = False) -> None:
        if IS_TTY:
            return
        done, all_tests = grand()
        percent = done * 100 // all_tests if all_tests else 100
        since = time.time() - piped["at"]
        due = (percent >= piped["percent"] and since >= PIPED_MIN_GAP_SECONDS) or since >= PIPED_EVERY_SECONDS
        if force or due:
            say(line_text())
            piped["at"] = time.time()
            piped["percent"] = (percent // PIPED_EVERY_PERCENT + 1) * PIPED_EVERY_PERCENT

    def finish(test: str, verb: str, seconds: float) -> None:
        entry = results.setdefault(test, {})
        entry["status"] = verb
        entry["seconds"] = round(seconds, 2)
        if test not in finished:
            finished.add(test)
            counts["done"] += 1
        counts[verb] += 1
        if verb == "passed":
            estimator.note(test, seconds)

    def watchdog():
        while not stop.wait(1):
            live(line_text())
            maybe_pipe_line()
            test = current[0]
            if not test or test in warned:
                continue
            hang_after = ALLOWANCE[catalog.kind(test)][2]
            if time.time() - last_move[0] > hang_after:
                warned.add(test)
                sample = sample_hang(destination, test)
                say(f"⚠ {test} {hang_after} sn'dir ilerlemiyor (süre sınırı {default_allowance} sn)."
                    + (f" Yığın örneği: {sample}" if sample else ""))
                results.setdefault(test, {})["hangSample"] = str(sample) if sample else None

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
        save_json(path, state)
        save_json(DURATIONS_FILE, estimator.history)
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
            finish(test, "failed", time.time() - last_move[0])
            current[0] = None
            last_move[0] = time.time()
            say(f"{'⏱' if timeout else '💥'} {test} ({'süre aşımı' if timeout else 'çöktü'})")
            save_json(path, state)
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
        if verb == "started":
            current[0] = test
            results.setdefault(test, {})["status"] = "running"
            if test not in expected:
                expected.append(test)
                total = len(expected)
            save_json(path, state)
            continue
        current[0] = None
        finish(test, verb, float(case.group(5) or 0))
        entry = results[test]
        if verb == "failed":
            mark = "⏱" if entry.get("timedOut") else "✗"
            say(f"{mark} {test} ({entry['seconds']:.1f} sn)")
            for message in entry.get("messages", [])[:2]:
                say(f"    {message[:200]}")
        elif verb == "passed" and not IS_TTY and entry["seconds"] >= 5:
            say(f"✓ {test} ({entry['seconds']:.1f} sn)")
        save_json(path, state)
        maybe_pipe_line()

    proc.wait()
    stop.set()
    say(line_text())
    state["finishedAt"] = time.strftime("%Y-%m-%d %H:%M:%S")
    state["exitCode"] = proc.returncode
    save_json(path, state)
    save_json(DURATIONS_FILE, estimator.history)
    overall["done_before"] += counts["done"]
    for key in ("passed", "failed", "skipped"):
        overall[key] += counts[key]
    return proc.returncode


def summary(state: dict, expected: list[str], label: str) -> int:
    results = state["tests"]
    rows = {key: results.get(key, {}) for key in expected}
    passed = [k for k, v in rows.items() if v.get("status") == "passed"]
    skipped = [k for k, v in rows.items() if v.get("status") == "skipped"]
    failed = [k for k, v in rows.items() if v.get("status") == "failed"]
    unfinished = [k for k, v in rows.items() if v.get("status") in ("pending", "running", None)]
    timed = [k for k in failed if rows[k].get("timedOut")]
    crashed = [k for k in failed if rows[k].get("crashed")]
    say("")
    say(f"=== Özet ({label}) ===")
    say(f"  Geçen        {len(passed)}")
    if skipped:
        say(f"  Atlanan      {len(skipped)}  ({', '.join(skipped[:3])}{' …' if len(skipped) > 3 else ''})")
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
    parser.add_argument("--suite", default="turn", help="turn (default), recap, or all")
    parser.add_argument("--target", default="unit", choices=["unit", "ui", "all"],
                        help="MilehoundTests, MilehoundUITests, or both")
    parser.add_argument("--only", action="append", default=[], help="Class or Class/testName; repeatable")
    parser.add_argument("--resume", action="store_true", help="run unfinished and failed tests of the last run")
    parser.add_argument("--failed", action="store_true", help="run only the failures of the last run")
    parser.add_argument("--no-build", action="store_true", help="skip build-for-testing")
    parser.add_argument("--destination", help="xcodebuild -destination (default: DESTINATION or a booted iPhone)")
    parser.add_argument("--pad-destination", default=os.environ.get("PAD_DESTINATION") or None,
                        help="second pass on an iPad simulator")
    parser.add_argument("--legacy-destination", default=os.environ.get("LEGACY_DESTINATION") or None,
                        help="extra pass on an iOS 17/18 simulator (no Apple Intelligence)")
    parser.add_argument("--result-bundle", help="xcresult path for the iPhone pass (iPad adds -ipad)")
    args = parser.parse_args()

    STATE_DIR.mkdir(parents=True, exist_ok=True)
    os.chdir(ROOT)
    kinds = ["unit", "ui"] if args.target == "all" else [args.target]
    catalog = Catalog(["unit", "ui"])
    previous = load_json(STATE_FILE)
    whole_targets: list[str] | None = None

    if args.resume or args.failed:
        if not previous:
            say("Önceki çalışma kaydı yok; önce normal çalıştırın.")
            return 2
        wanted = ("failed",) if args.failed else ("failed", "pending", "running")
        selection = sorted(k for k, v in previous["tests"].items() if v.get("status") in wanted)
        if not selection:
            say("Tekrar çalışacak test yok: önceki çalışma tamamen geçmiş.")
            return 0
        expected = list(selection)
        state = previous
        label = "hatalar" if args.failed else "sürdürme"
    else:
        in_targets = [name for name in catalog.classes if catalog.kind_of[name] in kinds]
        if args.only:
            selection = args.only
        elif args.suite == "all":
            selection = in_targets
            whole_targets = [TARGETS[kind][0] for kind in kinds]
        elif args.suite in SUITES:
            selection = [name for name in SUITES[args.suite] if name in in_targets]
            missing = [name for name in SUITES[args.suite]
                       if name not in catalog.target_of or (name in catalog.kind_of and catalog.kind_of[name] not in kinds)]
            if missing:
                say("ℹ Bu hedefte olmayan sınıflar atlandı: " + ", ".join(missing))
        else:
            say(f"Bilinmeyen paket: {args.suite}")
            return 2
        expected = []
        state = {"suite": args.suite, "target": args.target, "selection": selection,
                 "startedAt": time.strftime("%Y-%m-%d %H:%M:%S"), "tests": {}}
        label = args.suite if not args.only else "seçili"

    only = catalog.only_args(selection, whole_targets)
    destination = pick_destination(args.destination)
    devices = [("iphone", "iPhone", destination, args.result_bundle)]
    if args.pad_destination:
        pad_bundle = args.result_bundle.replace(".xcresult", "-ipad.xcresult") if args.result_bundle else None
        devices.append(("ipad", "iPad", args.pad_destination, pad_bundle))
    if args.legacy_destination:
        legacy_bundle = args.result_bundle.replace(".xcresult", "-legacy.xcresult") if args.result_bundle else None
        devices.append(("legacy", "Legacy iOS", args.legacy_destination, legacy_bundle))
    run_started = time.time()
    write_status("Derleme bekleniyor · toplam test sayısı henüz yok")
    say(f"▸ Simülatör: {destination}")
    prepare_simulator(destination)
    estimator = Estimator(catalog, load_json(DURATIONS_FILE) or {})
    status = 0

    with LOG_FILE.open("w", encoding="utf-8") as log:
        if not args.no_build and not build(destination, log):
            return 1
        if not expected:
            say("▸ Testler sayılıyor…")
            expected = enumerate_tests(destination, only) or []
            if not expected:
                expected = [test for name in selection if "/" not in name for test in catalog.static_tests(name)]
                expected += [item for item in selection if "/" in item]
            expected = [t for t in expected if any(t == s or t.startswith(s + "/") for s in selection)]
        else:
            say(f"▸ {len(expected)} test önceki çalışmadan alındı")
        per_pass = estimator.seconds_left(list(expected), None, 0)
        grand_total = len(expected) * len(devices)
        split = " + ".join(f"{title} {len(expected)}" for _, title, _, _ in devices)
        say(f"▸ Toplam: {grand_total} test ({split}) · tahmini test süresi ~{clock(per_pass * len(devices))}")
        overall = {"started": run_started, "done_before": 0, "passed": 0, "failed": 0, "skipped": 0}
        for index, (device, title, dest, bundle) in enumerate(devices):
            if device != "iphone":
                prepare_simulator(dest)
                state = {**state, "tests": {}}
            later = len(devices) - index - 1
            overall.update(after_count=len(expected) * later, after_seconds=per_pass * later,
                           pass_title=title)
            say(f"▸ {title} testleri ({label}): {len(expected)} test · koşu toplamı {grand_total}")
            run_tests(dest, only, list(expected), state, device, catalog, estimator, bundle, log, overall)
            status = max(status, summary(state, expected, title))
    return status


if __name__ == "__main__":
    sys.exit(main())
