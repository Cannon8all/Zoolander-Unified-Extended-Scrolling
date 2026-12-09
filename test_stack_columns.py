#!/usr/bin/env python3
"""Offline functional tests for stack_columns.lua against a stubbed zl.

Complements test_harness.py: exercises push/tag/prune/eject/cycle
behavior that the geometry harness cannot reach. Requires lupa.
Run: python3 test_stack_columns.py
"""
import pathlib
import sys

try:
    import lupa
except ImportError:
    print("lupa not installed (pip install lupa)")
    sys.exit(2)

HERE = pathlib.Path(__file__).resolve().parent
lua = lupa.LuaRuntime()
lua.execute('STACK_MOD = "' + str(HERE / "stack_columns.lua") + '"')
lua.execute((HERE / "test_stack_columns.lua").read_text(encoding="utf-8"))
out = lua.eval("RUN()")
print(out)
fails = out.count("FAIL")
print("---")
print("RESULT:", "ALL PASS" if fails == 0 else str(fails) + " FAILURES")
sys.exit(1 if fails else 0)
