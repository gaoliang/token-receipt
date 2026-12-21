#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/token-receipt-update-XXXXXXXX")
trap 'rm -rf "$work"' EXIT
export HOME="$work" CFFIXED_USER_HOME="$work"
export RECEIPT_OUTPUT="$work/release"
export RECEIPT_FIXTURES="$RECEIPT_OUTPUT"
export RECEIPT_INSTALL_TEST=1
Scripts/package.sh --dry-run
node --test Distribution/test.cjs
swift test --scratch-path "$work/swift" --filter localRelease
