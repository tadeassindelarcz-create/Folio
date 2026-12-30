#!/usr/bin/env python3
"""Explains what went wrong with a running Folio, for the log of a test run.

diagnose.py crash <seconds since 1970>   why Folio crashed after that moment, and where
diagnose.py busy <report from "sample">  what kept Folio busy
"""
import glob, json, os, re, sys, time


def crash(since):
    pattern = os.path.expanduser("~/Library/Logs/DiagnosticReports/Folio-*.ips")
    files = []
    for _ in range(20):
        files = [f for f in glob.glob(pattern) if os.path.getmtime(f) >= since]
        if files:
            break
        time.sleep(2)
    if not files:
        print("macOS wrote no crash report.")
        return
    time.sleep(1)
    with open(max(files, key=os.path.getmtime)) as file:
        file.readline()
        report = json.load(file)
    for name in ["exception", "termination", "asi", "lastExceptionBacktrace"]:
        if name in report:
            print(f"{name}: {json.dumps(report[name])[:1500]}")
    images = report["usedImages"]
    thread = report["threads"][report.get("faultingThread", 0)]
    print("thread:", thread.get("name") or thread.get("queue"), "with", len(thread["frames"]), "frames")
    last = None
    for index, frame in enumerate(thread["frames"][:150]):
        place = f'{frame["sourceFile"]}:{frame.get("sourceLine", "")}' if "sourceFile" in frame else ""
        line = f'{images[frame["imageIndex"]].get("name", "?")}  {frame.get("symbol", hex(frame["imageOffset"]))}  {place}'
        if line != last:
            print(f"{index:4}  {line[:230]}")
        last = line


def busy(path):
    tree = []
    with open(path, errors="replace") as file:
        for line in file:
            match = re.match(r"^([ +!:|]*)(\d+) (.*)$", line)
            if match:
                tree.append((len(match[1]), int(match[2]), match[3]))
            elif line.startswith("Total number"):
                break
    total = max((count for _, count, _ in tree), default=0)
    print(f"{total} samples of each thread. Shares of the main thread, without what lies inside a bigger part of the same kind:")
    main = tree[: next((i for i, node in enumerate(tree) if i > 0 and node[2].startswith("Thread_")), len(tree))]
    for name in ["(in Folio", "(in Charts)", "(in RenderBox)", "(in CoreText)", "NSTableView", "mach_msg2_trap"]:
        share, inside = 0, None
        for depth, count, text in main:
            if inside is not None and depth > inside:
                continue
            inside = None
            if name in text and "main" not in text:
                share, inside = share + count, depth
        print(f"{share:6}  {name}")
    print("Where the time goes, from the outside in:")
    parents = []
    for depth, count, text in main:
        while parents and parents[-1][0] >= depth:
            parents.pop()
        if count >= total * 0.015 and (not parents or count < parents[-1][1] * 0.95):
            print(f"{count:6} {' ' * min(depth // 4, 40)}{text[:170]}")
        parents.append((depth, count))


if sys.argv[1] == "crash":
    crash(float(sys.argv[2]))
else:
    busy(sys.argv[2])
