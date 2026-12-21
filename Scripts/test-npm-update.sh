#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/token-receipt-rehearsal-XXXXXXXX")
work=$(cd "$work" && pwd -P)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/tmp" "$work/Applications" "$work/Downloads" "$work/Library/Preferences"
export HOME="$work" CFFIXED_USER_HOME="$work" TMPDIR="$work/tmp/"
node Distribution/rehearsal.cjs "$@"
