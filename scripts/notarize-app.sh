#!/bin/zsh
# Notarizes the signed app in dist/ with an App Store Connect API key and
# staples the ticket so Gatekeeper can verify it offline.
#
# Environment (all required):
#   NOTARY_API_KEY_PATH   Path to the AuthKey_<id>.p8 private key
#   NOTARY_API_KEY_ID     Key ID
#   NOTARY_API_ISSUER_ID  Issuer ID
set -euo pipefail

project_root="${0:A:h:h}"
app_bundle="$project_root/dist/Amphetamine Extra Strength.app"
notary_credentials=(
    --key "${NOTARY_API_KEY_PATH:?Set NOTARY_API_KEY_PATH}"
    --key-id "${NOTARY_API_KEY_ID:?Set NOTARY_API_KEY_ID}"
    --issuer "${NOTARY_API_ISSUER_ID:?Set NOTARY_API_ISSUER_ID}"
)

[[ -d "$app_bundle" ]] || { echo "error: build the app first: $app_bundle" >&2; exit 1; }

work_directory="$(mktemp -d)"
trap 'rm -rf "$work_directory"' EXIT
submission_archive="$work_directory/submission.zip"
submission_result="$work_directory/submission.json"

ditto -c -k --sequesterRsrc --keepParent "$app_bundle" "$submission_archive"

echo "Submitting for notarization; this usually takes a few minutes"
# Judge the outcome by the reported status rather than the exit code.
xcrun notarytool submit "$submission_archive" \
    "${notary_credentials[@]}" \
    --wait \
    --timeout 1h \
    --output-format json > "$submission_result" || true

submission_id="$(plutil -extract id raw -o - "$submission_result" 2>/dev/null || true)"
submission_status="$(plutil -extract status raw -o - "$submission_result" 2>/dev/null || true)"
echo "Notarization submission ${submission_id:-unknown}: ${submission_status:-no status}"

if [[ "$submission_status" != "Accepted" ]]; then
    cat "$submission_result" >&2
    if [[ -n "$submission_id" ]]; then
        xcrun notarytool log "$submission_id" "${notary_credentials[@]}" >&2 || true
    fi
    echo "error: notarization did not succeed" >&2
    exit 1
fi

xcrun stapler staple "$app_bundle"
xcrun stapler validate "$app_bundle"
spctl --assess --type execute --verbose=2 "$app_bundle"

echo "Notarized: $app_bundle"
