#!/usr/bin/env python3
"""Checks the App Store text in docs/APP_STORE.md against Apple's length limits."""
import pathlib, re, sys

LIMITS = {"name": 30, "subtitle": 30, "promo": 170, "keywords": 100, "description": 4000, "notes": 4000}
text = (pathlib.Path(__file__).parent.parent / "docs/APP_STORE.md").read_text()
found = dict(re.findall(r"```(\w+)\n(.*?)\n```", text, re.S))
bad = [k for k in LIMITS if k not in found]
for key, limit in LIMITS.items():
    if key in found:
        size = len(found[key].encode()) if key == "keywords" else len(found[key])
        print(f"{key}: {size} of {limit}")
        if size > limit:
            bad.append(key)
sys.exit(f"Missing or too long: {', '.join(bad)}" if bad else 0)
