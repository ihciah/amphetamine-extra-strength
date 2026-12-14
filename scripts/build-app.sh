#!/bin/zsh
# Builds the universal app bundle in dist/ and signs it with the hardened runtime.
#
# Environment:
#   CODESIGN_IDENTITY     Signing identity (name or SHA-1). Default: "-" (ad hoc).
#   CODESIGN_KEYCHAIN     Keychain that holds the identity. Optional.
#   PROVISIONING_PROFILE  Developer ID provisioning profile to embed. Optional;
#                         grants the Communication Notifications entitlement that
#                         macOS requires before it reports Focus status.
set -euo pipefail

project_root="${0:A:h:h}"
cd "$project_root"

signing_identity="${CODESIGN_IDENTITY:--}"
signing_keychain="${CODESIGN_KEYCHAIN:-}"
provisioning_profile="${PROVISIONING_PROFILE:-}"
info_plist="$project_root/Config/Info.plist"
base_entitlements="$project_root/Config/AmphetamineExtraStrength.entitlements"
icon_source="$project_root/Config/AppIcon.svg"
communication_entitlement="com.apple.developer.usernotifications.communication"

fail() {
    echo "error: $*" >&2
    exit 1
}

if [[ -n "$provisioning_profile" && "$signing_identity" == "-" ]]; then
    fail "PROVISIONING_PROFILE requires a Developer ID CODESIGN_IDENTITY"
fi

sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
architectures=(arm64 x86_64)
release_binaries=()

for architecture in "${architectures[@]}"; do
    scratch_directory="$project_root/.build/release-$architecture"
    target_triple="$architecture-apple-macosx13.0"

    swift build \
        -c release \
        --scratch-path "$scratch_directory" \
        --triple "$target_triple" \
        --sdk "$sdk_path"

    binary_directory="$(swift build \
        -c release \
        --scratch-path "$scratch_directory" \
        --triple "$target_triple" \
        --sdk "$sdk_path" \
        --show-bin-path)"
    release_binaries+=("$binary_directory/AmphetamineExtraStrength")
done

app_bundle="$project_root/dist/Amphetamine Extra Strength.app"
contents_directory="$app_bundle/Contents"
build_temp="$(mktemp -d)"
trap 'rm -rf "$build_temp"' EXIT

rm -rf "$app_bundle"
mkdir -p "$contents_directory/MacOS"
mkdir -p "$contents_directory/Resources"

ditto "$info_plist" "$contents_directory/Info.plist"
lipo -create "${release_binaries[@]}" \
    -output "$contents_directory/MacOS/AmphetamineExtraStrength"
chmod 755 "$contents_directory/MacOS/AmphetamineExtraStrength"

# The SVG is the icon's only source; render every size the icon format expects.
iconset="$build_temp/AppIcon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -s format png -z "$size" "$size" "$icon_source" \
        --out "$iconset/icon_${size}x${size}.png" > /dev/null
    sips -s format png -z "$((size * 2))" "$((size * 2))" "$icon_source" \
        --out "$iconset/icon_${size}x${size}@2x.png" > /dev/null
done
iconutil --convert icns --output "$contents_directory/Resources/AppIcon.icns" "$iconset"

entitlements="$base_entitlements"
if [[ -n "$provisioning_profile" ]]; then
    # Restricted entitlements are honored only when an embedded profile grants
    # them to this exact team and bundle identifier.
    profile_plist="$build_temp/profile.plist"
    security cms -D -i "$provisioning_profile" > "$profile_plist"
    team_id="$(/usr/libexec/PlistBuddy -c "Print :TeamIdentifier:0" "$profile_plist")"
    profile_app_id="$(/usr/libexec/PlistBuddy \
        -c "Print :Entitlements:com.apple.application-identifier" "$profile_plist")"
    bundle_id="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$info_plist")"
    [[ "$profile_app_id" == "$team_id.$bundle_id" ]] \
        || fail "the provisioning profile is for $profile_app_id, not $team_id.$bundle_id"
    [[ "$(/usr/libexec/PlistBuddy -c "Print :Entitlements:$communication_entitlement" \
        "$profile_plist" 2>/dev/null)" == "true" ]] \
        || fail "the provisioning profile does not grant Communication Notifications"

    entitlements="$build_temp/entitlements.plist"
    cp "$base_entitlements" "$entitlements"
    /usr/libexec/PlistBuddy \
        -c "Add :com.apple.application-identifier string $profile_app_id" \
        -c "Add :com.apple.developer.team-identifier string $team_id" \
        -c "Add :$communication_entitlement bool true" \
        "$entitlements"
    ditto "$provisioning_profile" "$contents_directory/embedded.provisionprofile"
fi

codesign_arguments=(
    --force
    --options runtime
    --entitlements "$entitlements"
    --sign "$signing_identity"
)
if [[ "$signing_identity" == "-" ]]; then
    codesign_arguments+=(--timestamp=none)
else
    codesign_arguments+=(--timestamp)
fi
if [[ -n "$signing_keychain" ]]; then
    codesign_arguments+=(--keychain "$signing_keychain")
fi

codesign "${codesign_arguments[@]}" "$app_bundle"

echo "Built: $app_bundle"
