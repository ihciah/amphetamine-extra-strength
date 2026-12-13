#!/bin/zsh
# Bumps the app version and promotes CHANGELOG.md's Unreleased section to it.
#
# Usage: prepare-release.sh <patch|minor|major> <release-notes-output>
#
# Writes the promoted section to <release-notes-output> and prints the new
# version. GITHUB_REPOSITORY (owner/name) is used for the changelog link.
set -euo pipefail

project_root="${0:A:h:h}"
info_plist="$project_root/Config/Info.plist"
changelog="$project_root/CHANGELOG.md"
usage="Usage: prepare-release.sh <patch|minor|major> <release-notes-output>"
bump="${1:?$usage}"
notes_path="${2:?$usage}"
repository="${GITHUB_REPOSITORY:?Set GITHUB_REPOSITORY to owner/name}"

fail() {
    echo "error: $*" >&2
    exit 1
}

plist_value() {
    /usr/libexec/PlistBuddy -c "Print :$1" "$info_plist"
}

current_version="$(plist_value CFBundleShortVersionString)"
current_build="$(plist_value CFBundleVersion)"
[[ "$current_version" =~ '^([0-9]+)\.([0-9]+)\.([0-9]+)$' ]] \
    || fail "CFBundleShortVersionString '$current_version' is not MAJOR.MINOR.PATCH"
major=$match[1] minor=$match[2] patch=$match[3]
[[ "$current_build" =~ '^[0-9]+$' ]] \
    || fail "CFBundleVersion '$current_build' is not an integer"

case "$bump" in
    patch) patch=$(( patch + 1 )) ;;
    minor) minor=$(( minor + 1 )) patch=0 ;;
    major) major=$(( major + 1 )) minor=0 patch=0 ;;
    *) fail "$usage" ;;
esac
version="$major.$minor.$patch"

notes="$(awk '
    /^## \[Unreleased\]/ { in_section = 1; next }
    /^## \[/ { if (in_section) exit }
    in_section && (NF || started) { started = 1; print }
' "$changelog")"
[[ -n "${notes//[[:space:]]/}" ]] \
    || fail "CHANGELOG.md has no entries under '## [Unreleased]'; describe the release first"

release_date="$(date -u +%Y-%m-%d)"
release_link="[$version]: https://github.com/$repository/releases/tag/v$version"
updated_changelog="$(mktemp)"
trap 'rm -f "$updated_changelog"' EXIT
awk -v heading="## [$version] - $release_date" -v link="$release_link" '
    /^## \[Unreleased\]/ && !promoted { print; print ""; print heading; promoted = 1; next }
    /^\[[^]]+\]: / && !linked { print link; linked = 1 }
    { print }
    END { if (!linked) { print ""; print link } }
' "$changelog" > "$updated_changelog"
mv "$updated_changelog" "$changelog"

/usr/libexec/PlistBuddy \
    -c "Set :CFBundleShortVersionString $version" \
    -c "Set :CFBundleVersion $(( current_build + 1 ))" \
    "$info_plist"

printf '%s\n' "$notes" > "$notes_path"
echo "$version"
