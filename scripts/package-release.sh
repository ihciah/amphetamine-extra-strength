#!/bin/zsh
# Packages the app already built (and, for releases, notarized) in dist/ into
# the release ZIP and its SHA-256 checksum.
set -euo pipefail

project_root="${0:A:h:h}"
cd "$project_root"

app_bundle="$project_root/dist/Amphetamine Extra Strength.app"
[[ -d "$app_bundle" ]] || { echo "error: build the app first: $app_bundle" >&2; exit 1; }

bundle_version() {
    /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$1"
}
version="$(bundle_version "$app_bundle/Contents/Info.plist")"
source_version="$(bundle_version "$project_root/Config/Info.plist")"
[[ "$version" == "$source_version" ]] || {
    echo "error: the built app is $version but Config/Info.plist is $source_version; rebuild first" >&2
    exit 1
}

archive_name="Amphetamine-Extra-Strength-$version-macOS.zip"
archive_path="$project_root/dist/$archive_name"
checksum_path="$archive_path.sha256"

rm -f "$archive_path" "$checksum_path"
ditto -c -k --sequesterRsrc --keepParent "$app_bundle" "$archive_path"

(
    cd "$project_root/dist"
    shasum -a 256 "$archive_name" > "$archive_name.sha256"
)

echo "Packaged: $archive_path"
echo "Checksum: $checksum_path"
