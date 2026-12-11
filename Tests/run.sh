#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
swiftc -module-cache-path "$work_dir/module-cache" \
    Sources/VIALighting.swift Tests/VIALightingTests.swift -o "$work_dir/via-tests"
"$work_dir/via-tests"
swiftc -module-cache-path "$work_dir/module-cache" \
    Sources/AppUpdate.swift Tests/AppUpdateTests.swift -o "$work_dir/update-tests"
"$work_dir/update-tests"
swiftc -module-cache-path "$work_dir/module-cache" \
    Sources/LoginLaunchAgent.swift Tests/LoginLaunchAgentTests.swift -o "$work_dir/login-tests"
"$work_dir/login-tests"
