#!/bin/bash
# Build without access to the release key. Sign the archive digest in a separate step.
set -euo pipefail
cd "$(dirname "$0")/.."
unset RECEIPT_SIGNING_KEY
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
version=$(plutil -extract version raw Release.json)
name="Token Receipt.app"
Scripts/build-local.sh universal "$stage"
archive="$stage/TokenReceipt-$version-universal.zip"
ditto -c -k --norsrc --keepParent "$stage/$name" "$archive"
ditto -x -k "$archive" "$stage/check"
app="$stage/check/$name"
codesign --verify --deep --strict --all-architectures "$app"
for arch in arm64 x86_64; do
    lipo "$app/Contents/MacOS/TokenReceipt" -verify_arch "$arch"
    codesign --display --arch "$arch" --verbose=2 "$app" 2>&1 | grep -x 'Signature=adhoc'
done
cmp Release.json "$app/Contents/Resources/Release.json"
mkdir -p dist/universal
mv "$archive" dist/universal/
