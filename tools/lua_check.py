# -*- coding: utf-8 -*-
"""Compile every addon .lua with Lua 5.1 (lupa) to catch syntax errors."""
import glob
import os
import sys

from lupa.lua51 import LuaRuntime

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

lua = LuaRuntime(unpack_returned_tuples=True)
check = lua.eval(
    "function(code, name)"
    "  local f, err = loadstring(code, name)"
    "  if f then return true, '' end"
    "  return false, tostring(err)"
    "end"
)

errors = 0
files = sorted(glob.glob(os.path.join(ROOT, "*.lua")))
for path in files:
    code = open(path, encoding="utf-8").read()
    ok, err = check(code, os.path.basename(path))
    if not ok:
        errors += 1
        print("SYNTAX ERROR %s: %s" % (os.path.basename(path), err))
    else:
        print("ok   %s" % os.path.basename(path))

print("%d files, %d errors" % (len(files), errors))
sys.exit(1 if errors else 0)
