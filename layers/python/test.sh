#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
check version python3 --version
check uv-version uv --version
same modules ok python3 -c 'import ssl,sqlite3,ctypes,zlib,lzma,bz2,hashlib,curses,readline,multiprocessing,decimal;print("ok")'
same sqlite 3 python3 -c 'import sqlite3;print(sqlite3.connect(":memory:").execute("select 1+2").fetchone()[0])'
same ctypes 5 python3 -c 'import ctypes;print(ctypes.CDLL(None).strlen(b"abcde"))'
cat > pool.py <<'PY'
import multiprocessing, os, pwd
if __name__ == "__main__":
    with multiprocessing.Pool(3) as p:
        print(sum(p.map(abs, range(-10, 0))))
PY
same processes 55 python3 pool.py
check user python3 -c 'import pwd,os;print(pwd.getpwuid(os.getuid()).pw_name)'
check venv python3 -m venv --without-pip v1
if [ "${NET:-1}" = 1 ]; then
  same https 200 python3 -c 'import urllib.request as u;print(u.urlopen("https://pypi.org/simple/six/").status)'
  check uv-venv uv venv v2
  check uv-install uv pip install --python v2/bin/python six==1.16.0 numpy
  same numpy 4950 v2/bin/python -c 'import numpy;print(int(numpy.arange(100).sum()))'
  check uv-tool uv tool run ruff@0.8.0 --version
  check uv-python uv run --no-project --python 3.12 python -c 'import sys;print(sys.version)'
fi
finish
