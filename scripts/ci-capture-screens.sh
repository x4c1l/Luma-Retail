#!/usr/bin/env bash
# Capture the app's screens on a simulator for comparison with the Khazana
# references in docs/v1/references (all 1179x2556).
#
# The app must be built with the DEBUG screenshot hook: launch argument
# -lumaScreenshot <kode> opens that screen on deterministic seed data.
# Contract: docs/v1/planning/screenshot-reference-map.md
#
# Usage: ci-capture-screens.sh <udid> <app-path> <out-dir> [bundle-id]

set -euo pipefail

UDID="${1:-}"
APP="${2:-}"
OUT="${3:-}"
BUNDLE="${4:-com.lumaretail.local}"

if [ -z "$UDID" ] || [ -z "$APP" ] || [ -z "$OUT" ]; then
  echo "usage: $0 <udid> <app-path> <out-dir> [bundle-id]" >&2
  exit 2
fi

SCREENS=(welcome onboarding-shop onboarding-step D03 D03-keyboard D04 D04-empty D04-first-sale D04-healthy D05 D06 D07 D14 D15 D16 D17 D20 D22 D12)

# D03-keyboard is the same Pengaturan awal screen as D03 (PPN ON, 11%) with
# the tariff field focused so the software keyboard is up. The field uses a
# decimal pad, so the first-run QuickPath panel that covers D02 cannot appear.
# The extra wait covers focus scheduling plus the keyboard slide-in.
#
# D12 is captured last on purpose. Opening the scanner asks for camera access,
# and that system dialog outlives the app process: captured in the middle of
# the list it floats over every later screenshot (D14, D15, D16, D17, D20,
# D22). Running it last keeps the prompt inside the screen that owns it. The
# D12 frame is therefore a camera-permission *system state*, not a visual
# parity reference; compare the scan chrome after granting access.

mkdir -p "$OUT"
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" "$APP"

FAILED=()
for screen in "${SCREENS[@]}"; do
  xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
  if ! xcrun simctl launch "$UDID" "$BUNDLE" -lumaScreenshot "$screen" >/dev/null; then
    FAILED+=("$screen:launch")
    continue
  fi
  sleep 2
  # The keyboard route needs focus scheduling plus the slide-in animation to
  # finish before the frame is taken.
  if [ "$screen" = "D03-keyboard" ]; then
    sleep 2
  fi
  if ! xcrun simctl io "$UDID" screenshot "$OUT/$screen.png" >/dev/null 2>&1; then
    FAILED+=("$screen:capture")
  fi
done

python3 - "$OUT" "${FAILED[@]:-}" <<'PY'
import glob, os, struct, sys

out = sys.argv[1]
failed = [a for a in sys.argv[2:] if a]
index = os.path.join(out, "index.txt")
rows, sizes, broken = [], set(), []

for p in sorted(glob.glob(os.path.join(out, "*.png"))):
    with open(p, "rb") as fh:
        head = fh.read(24)
    if head[:8] != b"\x89PNG\r\n\x1a\n":
        broken.append(os.path.basename(p))
        continue
    w, h = struct.unpack(">II", head[16:24])
    sizes.add((w, h))
    size = os.path.getsize(p)
    rows.append("%-22s %dx%d  %7d bytes" % (os.path.basename(p), w, h, size))
    # A near-blank simulator frame is a few KB; that is not a screenshot of a screen.
    if size < 20000 and not os.path.basename(p).startswith("D12"):
        broken.append(os.path.basename(p) + ":too-small")

with open(index, "w") as fh:
    fh.write("captured screens\n")
    fh.write("\n".join(rows) + "\n")
    fh.write("sizes: %s\n" % ", ".join("%dx%d" % s for s in sorted(sizes)))
    if failed:
        fh.write("failed: %s\n" % " ".join(failed))
    if broken:
        fh.write("suspect: %s\n" % " ".join(broken))
    fh.write("reference: 1179x2556\n")

print(open(index).read())
if broken or failed:
    sys.exit(6)
PY

xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
echo "screens: $OUT"
