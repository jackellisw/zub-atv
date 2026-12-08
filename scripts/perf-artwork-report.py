#!/usr/bin/env python3
"""What scripts/perf-artwork.sh measured, per run and in total.

  perf-artwork-report.py OUT RUNS DELAY_MS
"""
import datetime, json, re, statistics, sys
out, runs, delay = sys.argv[1], int(sys.argv[2]), sys.argv[3]

def app_events(path):
    events = []
    for line in open(path):
        m = re.match(r"(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+) .*?:artwork\] (.*)$", line)
        if m:
            t = datetime.datetime.strptime(m.group(1)[:26], "%Y-%m-%d %H:%M:%S.%f").timestamp()
            events.append((t, m.group(2).strip()))
    return events

def ms(text, pattern):
    m = re.search(pattern, text)
    return float(m.group(1)) if m else None

rows = []
for run in range(1, runs + 1):
    events = app_events(f"{out}/app-{run}.log")
    proxy = [json.loads(line) for line in open(f"{out}/proxy-{run}.jsonl")]
    opened = next((t for t, e in events if e == "details-opened"), None)
    began = [t for t, e in events if e == "grid-scroll-began" and (opened is None or t < opened)]
    reports = [(t, e) for t, e in events if e.startswith("grid-artwork") and (opened is None or t < opened)]
    if len(began) < 2:
        print(f"run {run}: expected two scrolls before the details page, saw {len(began)}")
        continue
    first, second = began[-2], began[-1]
    grid = next((e for t, e in reports if first <= t < second), "")
    after = [e for t, e in events if opened and t >= opened]
    window = [p for p in proxy if first <= p["t"] < second]
    started = {p["path"] for p in window if p["event"] == "start"}
    ended = {p["path"]: p["event"] for p in proxy if p["path"] in started and p["event"] != "start"}
    rows.append({
        "grid": ms(grid, r"(\d+) ms after scroll") if "complete" in grid else None,
        "grid_text": grid,
        "backdrop": next((ms(e, r"(\d+) ms") for e in after if "backdrop" in e), None),
        "logo": next((ms(e, r"(\d+) ms") for e in after if "logo" in e), None),
        "started": len(started),
        "done": sum(v == "done" for v in ended.values()),
        "aborted": sum(v == "abort" for v in ended.values()),
    })

print(f"\nproxy delay {delay} ms per image request")
print("run | visible posters after scroll stops (ms) | details backdrop (ms) | details logo (ms) | image requests in scroll 1: started / completed / cancelled")
for n, r in enumerate(rows, 1):
    grid = f"{r['grid']:.0f}" if r["grid"] is not None else f"incomplete ({r['grid_text']})"
    show = lambda v: f"{v:.0f}" if v is not None else "never"
    print(f"{n} | {grid} | {show(r['backdrop'])} | {show(r['logo'])} | {r['started']} / {r['done']} / {r['aborted']}")
for key, label in (("grid", "visible posters"), ("backdrop", "backdrop"), ("logo", "logo")):
    values = [r[key] for r in rows if r[key] is not None]
    if values:
        print(f"{label}: median {statistics.median(values):.0f} ms, range {min(values):.0f}-{max(values):.0f} ms over {len(values)} of {len(rows)} runs")
