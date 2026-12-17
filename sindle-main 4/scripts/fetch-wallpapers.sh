#!/bin/bash
# Downloads the bundled wallpapers from Cloudinary into Resources/Wallpapers.
# Uses Resources/wallpaper-urls.json. Skips files that are already there.
set -euo pipefail
cd "$(dirname "$0")/.."

MANIFEST="Resources/wallpaper-urls.json"
DEST="Resources/Wallpapers"
mkdir -p "$DEST"

python3 - "$MANIFEST" "$DEST" <<'PY'
import json, sys, os, urllib.request
manifest, dest = sys.argv[1], sys.argv[2]
data = json.load(open(manifest))
for name, url in data.items():
    out = os.path.join(dest, name)
    if os.path.exists(out) and os.path.getsize(out) > 0:
        print("skip", name)
        continue
    print("download", name)
    urllib.request.urlretrieve(url, out)
print("done", len(data))
PY
