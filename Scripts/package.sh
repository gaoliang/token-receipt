#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:---dry-run}" in
    --dry-run) node Distribution/pack.cjs --dry-run ;;
    --source) node Distribution/pack.cjs --release ;;
    --universal)
        env -u RECEIPT_SIGNING_KEY Scripts/build-universal.sh
        node Distribution/pack.cjs --release --universal ;;
    --notarized)
        : "${NOTARY_PROFILE:?}" "${DEVELOPER_ID:?}"
        d=$(mktemp -d)
        trap 'rm -rf "$d"' EXIT
        env -u RECEIPT_SIGNING_KEY Scripts/build-local.sh notarized "$d"
        name="Token Receipt.app"
        version=$(plutil -extract version raw Release.json)
        ditto -c -k --keepParent "$d/$name" "$d/submission.zip"
        xcrun notarytool submit "$d/submission.zip" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$d/submission.json"
        [[ $(plutil -extract status raw "$d/submission.json") == Accepted ]]
        xcrun stapler staple "$d/$name"
        xcrun stapler validate "$d/$name"
        mkdir -p dist/notarized
        archive="dist/notarized/TokenReceipt-$version-universal.zip"
        ditto -c -k --norsrc --keepParent "$d/$name" "$archive"
        ditto -x -k "$archive" "$d/check"
        codesign --verify --deep --strict --all-architectures "$d/check/$name"
        spctl --assess --type execute "$d/check/$name"
        xcrun stapler validate "$d/check/$name"
        node Distribution/pack.cjs --release --universal --notarized ;;
    *) echo 'usage: package.sh [--dry-run|--source|--universal|--notarized]' >&2; exit 2 ;;
esac
