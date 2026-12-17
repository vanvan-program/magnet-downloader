#!/usr/bin/env bash
# Collects release artifacts into dist/, renames them with the version, and
# generates latest.json + SHA256SUMS.txt for the in-app updater.
#
# Usage: build/collect_release.sh <version-tag>   (e.g. v1.0.0)
# Env:   GITHUB_REPOSITORY (owner/repo) for download URLs, GITHUB_REF_NAME optional
set -euo pipefail

RAW_VERSION="${1:?usage: collect_release.sh <version-tag>}"
VERSION="${RAW_VERSION#v}"
TAG="v${VERSION}"
REPO="${GITHUB_REPOSITORY:-vanvan-program/magnet-downloader}"
DIST="dist"
mkdir -p "$DIST"

# --- Android APK -----------------------------------------------------------
APK_NAME="YukiDL-Android-v${VERSION}-arm64-v8a.apk"
for candidate in "$DIST/$APK_NAME" "$DIST/app-release.apk" "app/build/app/outputs/flutter-apk/app-release.apk"; do
  if [ -f "$candidate" ]; then
    if [ "$candidate" != "$DIST/$APK_NAME" ]; then
      mv -f "$candidate" "$DIST/$APK_NAME"
    fi
    break
  fi
done

# --- Windows: prefer the installer, fall back to a zip of the release folder -
SETUP_NAME="YukiDL-Windows-Setup-v${VERSION}-x64.exe"
WIN_ASSET=""
for candidate in "$DIST/$SETUP_NAME" "$DIST/YukiDL-Windows-Setup-x64.exe" "$DIST/Setup.exe"; do
  if [ -f "$candidate" ]; then
    if [ "$candidate" != "$DIST/$SETUP_NAME" ]; then
      mv -f "$candidate" "$DIST/$SETUP_NAME"
    fi
    WIN_ASSET="$SETUP_NAME"
    break
  fi
done
if [ -z "$WIN_ASSET" ] && [ -d "app/build/windows/x64/runner/Release" ]; then
  WIN_ASSET="YukiDL-Windows-v${VERSION}-x64.zip"
  if command -v zip >/dev/null 2>&1; then
    (cd app/build/windows/x64/runner/Release && zip -qr - . -x seedhelper.exe) > "$DIST/$WIN_ASSET"
  else
    python3 - "$DIST/$WIN_ASSET" "app/build/windows/x64/runner/Release" <<'PY'
import os, sys, zipfile
out, root = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for base, _, files in os.walk(root):
        for name in files:
            if name == "seedhelper.exe":
                continue
            full = os.path.join(base, name)
            z.write(full, os.path.relpath(full, root))
PY
  fi
fi

# --- Checksums + latest.json -------------------------------------------------
python3 - "$VERSION" "$TAG" "$REPO" "$DIST" "$WIN_ASSET" "$APK_NAME" <<'PY'
import hashlib, json, os, sys, datetime

version, tag, repo, dist, win_asset, apk_name = sys.argv[1:7]

def digest(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def asset_url(name):
    return f"https://github.com/{repo}/releases/download/{tag}/{name}"

platforms = {}
if win_asset and os.path.isfile(os.path.join(dist, win_asset)):
    platforms["windows"] = {
        "file": win_asset,
        "url": asset_url(win_asset),
        "sha256": digest(os.path.join(dist, win_asset)),
        "arch": "x64",
    }
apk_path = os.path.join(dist, apk_name)
if os.path.isfile(apk_path):
    platforms["android"] = {
        "file": apk_name,
        "url": asset_url(apk_name),
        "sha256": digest(apk_path),
        "abi": "arm64-v8a",
    }

manifest = {
    "version": version,
    "tag": tag,
    "publishedAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "notes": f"See the {tag} release notes on GitHub.",
    "platforms": platforms,
}
with open(os.path.join(dist, "latest.json"), "w", encoding="utf-8") as f:
    json.dump(manifest, f, ensure_ascii=False, indent=2)
    f.write("\n")

lines = []
for name in sorted(os.listdir(dist)):
    if name in ("SHA256SUMS.txt", "latest.json"):
        continue
    p = os.path.join(dist, name)
    if os.path.isfile(p):
        lines.append(f"{digest(p)}  {name}")
lines.append(f"{digest(os.path.join(dist, 'latest.json'))}  latest.json")
with open(os.path.join(dist, "SHA256SUMS.txt"), "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")

print(json.dumps(manifest, ensure_ascii=False, indent=2))
PY

echo "Release assets in $DIST:"
ls -lh "$DIST"
