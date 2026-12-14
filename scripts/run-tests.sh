#!/bin/zsh
set -euo pipefail

project_root="${0:A:h:h}"
test_temp_directory="$(mktemp -d)"
trap 'rm -rf "$test_temp_directory"' EXIT

swiftc \
    "$project_root/Sources/AmphetamineExtraStrength/Logging.swift" \
    "$project_root/Sources/AmphetamineExtraStrength/Models.swift" \
    "$project_root/Sources/AmphetamineExtraStrength/Services/BrightnessService.swift" \
    "$project_root/Sources/AmphetamineExtraStrength/Services/LevelGuard.swift" \
    "$project_root/Tests/AmphetamineExtraStrengthTests/LevelGuardTests.swift" \
    -o "$test_temp_directory/LevelGuardTests"

"$test_temp_directory/LevelGuardTests"
