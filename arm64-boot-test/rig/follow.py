"""follow.py NAME FILE: prints FILE's lines as they come, with NAME in front, until "[NAME ended]"."""
import os, sys, time

name, file = sys.argv[1:]
while not os.path.exists(file): time.sleep(1)
with open(file, errors="replace") as f:
    left = ""
    while True:
        left += f.readline()
        if not left.endswith("\n"): time.sleep(1); continue
        print(f"[{name}] {left}", end="", flush=True)
        if left == f"[{name} ended]\n": break
        left = ""
