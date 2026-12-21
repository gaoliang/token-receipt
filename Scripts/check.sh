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
    done
    swift run TokenReceipt --demo --smoke-test --language zh-Hans
    swift run TokenReceipt --demo --smoke-test --cpu --language en
fi
