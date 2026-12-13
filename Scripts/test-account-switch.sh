#!/bin/bash
# Exercise actual account rows in an invisible AppKit panel. Use a dedicated
# defaults domain and change only temporary copies. Never let the test panel become key.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
{
    echo 'let testDomain = "Perch-test-" + UUID().uuidString'
    echo 'let testDefaults = UserDefaults(suiteName: testDomain)!'
    sed -e 's/UserDefaults.standard/testDefaults/g' \
        -e 's/private(set) var accounts:/var accounts:/' Perch/Services/LimitsMonitor.swift
} > "$tmp/LimitsMonitor.swift"
sed 's/override var canBecomeKey: Bool { true }/override var canBecomeKey: Bool { false }/' \
    Perch/App/MenuBarController.swift > "$tmp/MenuBarController.swift"
sources=("$tmp/MenuBarController.swift")
while IFS= read -r -d '' file; do sources+=("$file"); done < <(
    find Perch -name '*.swift' ! -name PerchApp.swift ! -name LimitsMonitor.swift ! -name MenuBarController.swift -print0
)
xcrun swiftc -j 2 -D DEBUG -parse-as-library "$tmp/LimitsMonitor.swift" \
    "${sources[@]}" Scripts/AccountSwitch.swift -o "$tmp/AccountSwitch"
"$tmp/AccountSwitch"
