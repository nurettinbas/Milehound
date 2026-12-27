#!/usr/bin/env python3
"""Canlı ekran: her türlü iş için tek toplam çubuk, altında adımların detayı.

  live.py plan "Hız ölçümü:1800|8 açılış" "Testler:2400|iPhone + iPad"   adım:tahmini saniye|ne yapacağı; ekranı açar
  live.py set "Hız ölçümü" --pct 40 --left 900 --what "..." --note "..." [--fail "..."] [--state done|failed]
  live.py watch [--stage "Testler"]                test_focus.py koşusunu izler, TEST_EXIT gelince kapanır

Planda olmayan bir adım açık plana eklenir; açık plan yoksa yeni plan başlar.
"""
import argparse
import fcntl
import json
import os
import re
import shutil
import subprocess
import time
from pathlib import Path

STALL = 600          # skill §2: bu kadar sessizlik takılma sayılır
GIVE_UP = 3600       # koşu öldürüldüyse izleyici sonsuza kadar kalmasın
LINE = re.compile(r"^Testler: %(\d+) · (\d+)/(\d+) test.*?(✓\d+ ✗\d+ ↷\d+)")


def seconds(text):
    total = 0
    for part in text.split(":"):
        total = total * 60 + int(part)
    return total


def read(path, since=0.0):
    try:
        if path.stat().st_mtime < since:
            return ""
        return path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""


def snapshot(log, status, quiet):
    exit_code = re.search(r"^TEST_EXIT=(\d+)", log, re.M)
    lines = log.splitlines()
    fails = [l.strip()[:200] for l in lines
             if re.match(r"\s*(✗|⏱|💥)", l) or re.search(r"\berror:", l)]
    fails = list(dict.fromkeys(fails))[-8:]
    current = status.strip() if status.startswith("Testler:") else next(
        (l for l in reversed(lines) if l.startswith("Testler:")), "")
    match = LINE.match(current)
    pct, left, note, what = 0, None, "", "Derleniyor"
    if match:
        pct = int(match[1])
        note = f"{match[2]}/{match[3]} test · {match[4]}"
        eta = re.search(r"~([\d:]+) kaldı", current)
        left = seconds(eta[1]) if eta else None
        running = re.search(r"▶ (.+)$", current)
        device = re.search(r"· (iPhone|iPad|legacy)", current)
        what = " · ".join(x[1] for x in (device, running) if x) or "Testler çalışıyor"
    elif any(l.startswith("▸ Toplam:") for l in lines):
        what = "Testler başlıyor"
    state = "bad" if fails else "run"
    if exit_code:
        ok = exit_code[1] == "0"
        state, left = ("done", 0) if ok else ("failed", 0)
        pct = 100 if ok else pct
        what = "Hepsi geçti" if ok else "Geçmeyen test ya da hata var"
    elif quiet > STALL:
        state, what = "bad", f"Takılmış olabilir: {int(quiet // 60)} dakikadır çıktı yok"
    return dict(pct=pct, left=left, what=what, note=note, state=state, fails=fails), bool(exit_code)


ENDED = ("done", "failed")


def stage(name, est=600, about=""):
    return dict(name=name, est=est, about=about, state="wait", pct=0, left=None, what="", note="", fails=[], start=None, end=None)


def total(plan, now):
    left = 0
    for item in plan["stages"]:
        if item["state"] == "wait":
            left += item["est"]
        elif item["state"] not in ENDED:
            known = item["left"]
            left += known if known is not None else max(30, item["est"] - (now - item["start"]))
    elapsed = now - plan["start"]
    finished = all(x["state"] in ENDED for x in plan["stages"])
    pct = 100 if finished else min(99, 100 * elapsed / max(1, elapsed + left))
    state = "run"
    if finished:
        state = plan["stages"][-1]["state"]
    elif any(x["state"] == "bad" for x in plan["stages"]):
        state = "bad"
    return dict(pct=pct, left=left, el=elapsed, state=state, at=now,
                active=any(x["state"] in ("run", "bad") for x in plan["stages"]), stages=plan["stages"])


def update(base, change, fresh=False, show=True):
    """Planı kilit altında değiştirir ve ekranı yeniler. Birden çok iş aynı anda yazabilir."""
    out = base / "live"
    out.mkdir(parents=True, exist_ok=True)
    with open(out / "lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        now = time.time()
        path = out / "plan.json"
        plan = None if fresh or not path.exists() else json.loads(path.read_text())
        plan = plan or dict(start=now, stages=[], opened=False)
        plan = change(plan, now) or plan
        opening = show and not plan["opened"]
        plan["opened"] = plan["opened"] or opening
        for name, text in (("plan.json", json.dumps(plan)), ("status.js", "set(" + json.dumps(total(plan, now)) + ")")):
            temp = out / (name + ".tmp")
            temp.write_text(text, encoding="utf-8")
            os.replace(temp, out / name)
        shutil.copyfile(Path(__file__).with_name("live.html"), out / "index.html")
    if opening:
        subprocess.run(["open", str(out / "index.html")], check=False)


def write_stage(name, data, begin=False):
    def change(plan, now):
        # Biten bir adım yeniden başlıyorsa bu yeni bir koşudur; eski sonucu ezme.
        match = next((x for x in reversed(plan["stages"]) if x["name"] == name), None)
        if match is None or (begin and match["state"] in ENDED):
            if plan["stages"] and all(x["state"] in ENDED for x in plan["stages"]) and plan["stages"][-1]["state"] == "done":
                plan = dict(start=now, stages=[], opened=False)
            match = stage(name)
            plan["stages"].append(match)
        match["start"] = match["start"] or now
        match.update({k: v for k, v in data.items() if v is not None or k == "left"})
        if match["state"] == "wait":
            match["state"] = "run"
        if match["state"] in ENDED:
            match["end"] = match["end"] or now
        return plan
    return change


def watch(base, name, show, logs):
    started = time.time()
    begin = True
    while True:
        now = time.time()
        log_path = logs / "progress.log"
        files = (log_path, logs / "status.txt", logs / "run.log")
        newest = max([started] + [p.stat().st_mtime for p in files if p.exists()])
        data, finished = snapshot(read(log_path), read(logs / "status.txt", started), now - newest)
        if not finished and now - newest > GIVE_UP:
            data.update(state="failed", what="Koşu yarıda kaldı")
            finished = True
        update(base, write_stage(name, data, begin), show=show)
        begin = False
        if finished:
            return
        time.sleep(2)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dir", default="build/test-focus")
    parser.add_argument("--no-open", action="store_true")
    commands = parser.add_subparsers(dest="command", required=True)
    make = commands.add_parser("plan")
    make.add_argument("stages", nargs="+")
    make.add_argument("--start", type=float)
    put = commands.add_parser("set")
    put.add_argument("name")
    put.add_argument("--pct", type=float)
    put.add_argument("--left", type=float)
    put.add_argument("--what")
    put.add_argument("--note")
    put.add_argument("--fail", action="append")
    put.add_argument("--state", choices=("run", "bad") + ENDED)
    look = commands.add_parser("watch")
    look.add_argument("--stage", default="Testler")
    look.add_argument("--logs", help="koşunun günlük klasörü (paralel kopyalar için; varsayılan --dir)")
    args = parser.parse_args()
    base = Path(args.dir)
    show = not args.no_open
    if args.command == "plan":
        def change(plan, now):
            plan["start"] = args.start or now
            for text in args.stages:
                head, _, about = text.partition("|")
                name, _, est = head.rpartition(":")
                plan["stages"].append(stage(name, float(est), about) if name else stage(head, about=about))
        update(base, change, fresh=True, show=show)
    elif args.command == "set":
        update(base, write_stage(args.name, dict(
            pct=100 if args.state == "done" else args.pct, left=args.left, what=args.what,
            note=args.note, fails=args.fail, state=args.state)), show=show)
    else:
        watch(base, args.stage, show, Path(args.logs) if args.logs else base)


if __name__ == "__main__":
    main()
