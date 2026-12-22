#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if xcrun --find swift-format >/dev/null 2>&1; then
    xcrun swift-format lint --strict -r Sources Tests Scripts/UpdateRehearsal.swift Package.swift
fi
swift build
swift test
node --test Distribution/test.cjs

if [[ ${1:-} == --ui ]]; then
    swift run TokenReceipt --demo --language zh-Hans --scenario standard --at '2026-12-22T17:02:18+08:00' \
        --seed 42 --render-dir .build/proof
    for language in zh-Hans en; do
        output=".build/proof/plans/$language"
        swift run TokenReceipt --demo --plans --language "$language" --render-dir "$output"
        test -s "$output/Plans.png"
        test -s "$output/FirstRun.png"
        test -s "$output/Reconnect.png"
        test -s "$output/Grouping.png"
        test -s "$output/Combined.png"
        test -s "$output/Agents.png"
        test -s "$output/Gateway.png"
        test -s "$output/Activity.png"
        test -s "$output/Sections.png"
    done
    swift run TokenReceipt --smoke-test --language zh-Hans --settings-proofs .build/proof/settings
    # The renderers use independent clocks. Run both even if a display is
    # unavailable, and preserve any failed check in the script's exit status.
    result=0
    swift run TokenReceipt --demo --smoke-test --language zh-Hans || result=1
    swift run TokenReceipt --demo --smoke-test --cpu --language en || result=1
    exit "$result"
fi
