#!/bin/bash
# Clicks every subscription row of the real app, off screen, on each golden fixture, and checks the
# menu bar title follows. Never touches an installed Perch: a test bundle id and its own build folder.
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DD="${PERCH_DERIVED:-/tmp/perch-switch-dd}"
xcodebuild -project "$ROOT/Perch.xcodeproj" -scheme Perch -configuration Debug -derivedDataPath "$DD" \
  PRODUCT_BUNDLE_IDENTIFIER=com.abhaymettu.perch.probe build 2>&1 | grep -E "error:|BUILD" || true
APP="$DD/Build/Products/Debug/Perch.app/Contents/MacOS/Perch"
fail=0
for f in N1 N3 N4 N6 N9 ag-dry stale; do
  line=$(PERCH_FIXTURE=$f PERCH_PROBE=switch "$APP" 2>&1 | grep -E "^PROBE (PASS|FAIL)" || echo "PROBE FAIL no result")
  echo "$f: $line"
  case "$line" in "PROBE PASS"*) ;; *) fail=1 ;; esac
done
exit $fail
