"""Prints the UDID of the newest available iOS simulator whose name starts with the given prefix (e.g. "iPhone", "iPad")."""
import json, re, subprocess, sys

prefix = sys.argv[1]
data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
best = None
for runtime, devices in data["devices"].items():
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not m:
        continue
    ver = (int(m.group(1)), int(m.group(2)))
    for d in devices:
        if d["name"].startswith(prefix) and d.get("isAvailable", True):
            # Prefer newest runtime, then plain models (e.g. "iPhone 16" over "iPhone 16 Pro Max").
            key = (ver, -len(d["name"]))
            if best is None or key > best[0]:
                best = (key, d["udid"], d["name"], runtime)
if not best:
    sys.exit(f"No {prefix} simulator available")
print(best[1])
print(f"Using {best[2]} ({best[3]})", file=sys.stderr)
