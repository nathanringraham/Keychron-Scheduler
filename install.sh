#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
project_dir="$PWD"
name=$(plutil -extract CFBundleName raw Info.plist)
bundle="$name.app"
destination="/Applications/$bundle"
executable="Contents/MacOS/$(plutil -extract CFBundleExecutable raw Info.plist)"
bundle_id=$(plutil -extract CFBundleIdentifier raw Info.plist)
legacy_bundle="K10 Lighting.app"
legacy_destination="/Applications/$legacy_bundle"
legacy_executable="Contents/MacOS/K10 Lighting"

for path in "$destination" "$legacy_destination"; do
    if [[ -e "$path" || -L "$path" ]]; then
        if [[ -L "$path" ]] || [[ "$(plutil -extract CFBundleIdentifier raw "$path/Contents/Info.plist")" != "$bundle_id" ]]; then
            echo "The destination belongs to a different app: $path" >&2
            exit 1
        fi
    fi
done

staging=$(mktemp -d "/Applications/.keychron-scheduler.XXXXXXXX")
cleanup() {
    if [[ -d "$staging/$bundle" ]]; then
        if [[ -d "$staging/previous.app" ]]; then
            mv "$staging/previous.app" "$destination" || return
        fi
        if [[ -d "$staging/$legacy_bundle" ]]; then
            mv "$staging/$legacy_bundle" "$legacy_destination" || return
        fi
    fi
    rm -rf "$staging"
}
trap cleanup EXIT

./build.sh "$staging/$bundle"
codesign --verify --strict "$staging/$bundle"

for path in "$project_dir/$bundle/$executable" "$destination/$executable" \
    "$project_dir/$legacy_bundle/$legacy_executable" "$legacy_destination/$legacy_executable"; do
    # Compare the full command line literally so an unrelated app is never stopped.
    pids=$(ps -axo pid=,command= | awk -v executable="$path" '{
        pid = $1
        sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "")
        if ($0 == executable) print pid
    }')
    for pid in $pids; do
        kill -TERM "$pid"
        for attempt in {1..30}; do
            if ! kill -0 "$pid" 2>/dev/null; then break; fi
            sleep 0.1
        done
        if kill -0 "$pid" 2>/dev/null; then
            echo "The app is still running (PID $pid): $path" >&2
            exit 1
        fi
    done
done

if [[ -d "$destination" ]]; then mv "$destination" "$staging/previous.app"; fi
if [[ -d "$legacy_destination" ]]; then mv "$legacy_destination" "$staging/$legacy_bundle"; fi
mv "$staging/$bundle" "$destination"
open -a "$destination"
