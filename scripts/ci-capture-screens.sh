#!/usr/bin/env bash
# Capture the app's screens on a simulator for comparison with the Khazana
# references in docs/v1/references (all 1179x2556).
#
# The app must be built with the DEBUG screenshot hook: launch argument
# -lumaScreenshot <kode> opens that screen on deterministic seed data.
# Contract: docs/v1/planning/screenshot-reference-map.md
#
# Every frame is validated by scripts/screenshot_content_check.py: the PNG
# must show real content below the status bar, so a frame that only carries
# the status bar on top of the launch screen is not accepted as a screenshot
# just because it is a well-formed PNG. An unusable frame is retried with a
# fresh launch, up to MAX_ATTEMPTS per screen. A screen that never produces
# a usable frame keeps its last frame as evidence and is written to
# index.txt as a `suspect:` line, so the evidence collector rejects the run
# instead of passing a blank PNG off as a screenshot.
#
# Usage: ci-capture-screens.sh <udid> <app-path> <out-dir> [bundle-id]
# Exit codes: 0 every screen content-verified; 2 usage error or missing
#             checker; 6 one or more screens failed or suspect.

set -euo pipefail

UDID="${1:-}"
APP="${2:-}"
OUT="${3:-}"
BUNDLE="${4:-com.lumaretail.local}"

if [ -z "$UDID" ] || [ -z "$APP" ] || [ -z "$OUT" ]; then
  echo "usage: $0 <udid> <app-path> <out-dir> [bundle-id]" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECKER="$SCRIPT_DIR/screenshot_content_check.py"
if [ ! -f "$CHECKER" ]; then
  echo "content checker missing: $CHECKER" >&2
  exit 2
fi

SCREENS=(welcome onboarding-shop onboarding-step D03 D03-keyboard D04 D04-empty D04-first-sale D04-healthy D05 D06 D07 D08 D09 D10 D11 D14 D15 D16 D17 D18 D19 D20 D21 D22 D23 D24 D25 D12)

# D03-keyboard is the same Pengaturan awal screen as D03 (PPN ON, 11%) with
# the tariff field focused so the software keyboard is up. The field uses a
# decimal pad, so the first-run QuickPath panel that covers D02 cannot appear.
# The extra wait covers focus scheduling plus the keyboard slide-in.
#
# D12 is captured last on purpose. Opening the scanner asks for camera access,
# and that system dialog outlives the app process: captured in the middle of
# the list it floats over every later screenshot (D14..D25). Running it last
# keeps the prompt inside the screen that owns it. The
# D12 frame is therefore a camera-permission *system state*, not a visual
# parity reference; compare the scan chrome after granting access.

MAX_ATTEMPTS=3

mkdir -p "$OUT"
trap 'rm -f "$OUT"/.tmp-*' EXIT

xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" "$APP"

FAILED=()
SUSPECT=()

for screen in "${SCREENS[@]}"; do
  tmp="$OUT/.tmp-$screen"
  rm -f "$tmp"
  captured=0
  detail=""
  for ((attempt = 1; attempt <= MAX_ATTEMPTS; attempt++)); do
    xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
    if ! xcrun simctl launch "$UDID" "$BUNDLE" -lumaScreenshot "$screen" >/dev/null; then
      detail="launch-failed"
      echo "$screen: attempt $attempt/$MAX_ATTEMPTS launch failed" >&2
      continue
    fi
    sleep 2
    # The keyboard route needs focus scheduling plus the slide-in animation to
    # finish before the frame is taken.
    if [ "$screen" = "D03-keyboard" ]; then
      sleep 2
    fi
    if ! xcrun simctl io "$UDID" screenshot "$tmp" >/dev/null 2>&1; then
      detail="capture-failed"
      echo "$screen: attempt $attempt/$MAX_ATTEMPTS screenshot failed" >&2
      continue
    fi
    captured=1
    check_out="$(python3 "$CHECKER" "$tmp" 2>&1)" && check_rc=0 || check_rc=$?
    if [ "$check_rc" -eq 0 ]; then
      detail=""
      break
    fi
    detail="$(printf '%s\n' "$check_out" | head -1 | cut -f1,2 | tr '\t' ' ')"
    echo "$screen: attempt $attempt/$MAX_ATTEMPTS frame not usable: $check_out" >&2
  done

  if [ "$captured" -eq 1 ] && [ -z "$detail" ]; then
    mv "$tmp" "$OUT/$screen.png"
    echo "$screen: content ok" >&2
  elif [ "$captured" -eq 1 ]; then
    # Keep the last frame as evidence of the failure and let the collector
    # reject the run through the suspect line below.
    mv "$tmp" "$OUT/$screen.png"
    SUSPECT+=("$screen $detail")
    echo "$screen: SUSPECT after $MAX_ATTEMPTS attempts ($detail)" >&2
  else
    FAILED+=("$screen:$detail")
    echo "$screen: FAILED ($detail)" >&2
  fi
done

rc=0
python3 - "$OUT" --failed "${FAILED[@]:-}" --suspect "${SUSPECT[@]:-}" <<'PY' || rc=$?
import glob, os, struct, sys

out = sys.argv[1]
failed, suspect, which = [], [], None
for a in sys.argv[2:]:
    if a == "--failed":
        which = failed
    elif a == "--suspect":
        which = suspect
    elif a and which is not None:
        which.append(a)

index = os.path.join(out, "index.txt")
rows, sizes, broken = [], set(), []

for p in sorted(glob.glob(os.path.join(out, "*.png"))):
    with open(p, "rb") as fh:
        head = fh.read(33)
    if len(head) < 24 or head[:8] != b"\x89PNG\r\n\x1a\n":
        broken.append(os.path.basename(p))
        continue
    w, h = struct.unpack(">II", head[16:24])
    sizes.add((w, h))
    rows.append("%-22s %dx%d  %7d bytes" % (os.path.basename(p), w, h, os.path.getsize(p)))

with open(index, "w") as fh:
    fh.write("captured screens\n")
    fh.write("\n".join(rows) + "\n")
    fh.write("sizes: %s\n" % ", ".join("%dx%d" % s for s in sorted(sizes)))
    if failed:
        fh.write("failed: %s\n" % " ".join(failed))
    for s in suspect:
        fh.write("suspect: %s\n" % s)
    if broken:
        fh.write("suspect: corrupt-png %s\n" % " ".join(broken))
    fh.write("reference: 1179x2556\n")

print(open(index).read())
if broken or failed or suspect:
    sys.exit(6)
PY

xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
echo "screens: $OUT"
exit "$rc"
