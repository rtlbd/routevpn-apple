#!/usr/bin/env python3
"""The reason and the crashed thread's frames of an .ips crash report."""
import json
import sys

report = json.loads(open(sys.argv[1]).read().split("\n", 1)[1])
print(json.dumps({key: report.get(key) for key in ("exception", "termination", "asi")}, indent=1))
images = report["usedImages"]
for frame in report["threads"][report["faultingThread"]]["frames"][:40]:
    place = f"{frame.get('sourceFile', '')}:{frame.get('sourceLine', '')}".strip(":")
    print(images[frame["imageIndex"]].get("name"), frame.get("symbol", hex(frame["imageOffset"])), place)
