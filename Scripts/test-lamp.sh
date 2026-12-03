#!/bin/bash
#
# test-lamp.sh: the lamp bridge client end to end. Compiles LampBridge.swift on
# its own and drives it against a stand-in bridge on a free loopback port. Never
# touches the real bridge, its token or the lamp.
#
# Usage: Scripts/test-lamp.sh

set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
trap 'kill "$STUB" 2>/dev/null; wait "$STUB" 2>/dev/null; rm -rf "$WORK"' EXIT

xcrun swiftc -O "$ROOT/Perch/Services/LampBridge.swift" "$ROOT/Scripts/LampTests/main.swift" -o "$WORK/lamp-tests" \
    || exit 1

printf 'x' > "$WORK/token"; printf '{}' > "$WORK/state.json"; printf 'VERIFIED' > "$WORK/status"
python3 -I "$ROOT/Scripts/LampTests/stand_in_bridge.py" "$WORK" "$PORT" &
STUB=$!
for _ in $(seq 50); do nc -z 127.0.0.1 "$PORT" 2>/dev/null && break; sleep 0.1; done

"$WORK/lamp-tests" "$WORK" "$PORT"
