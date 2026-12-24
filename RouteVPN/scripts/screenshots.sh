#!/bin/bash
# Screenshots of the debug app in its demo mode (App/Demo.swift), in English and Bengali.
# Usage: screenshots.sh <RouteVPN.app> <output folder>
set -euo pipefail
app=$1
out=$2
id=com.rtlbd.ios
mkdir -p "$out"

phone=$(xcrun simctl list devices available | sed -nE 's/^ +iPhone [0-9]+ Pro \(([0-9A-F-]{36})\).*/\1/p' | tail -1)
[ -n "$phone" ] || { xcrun simctl list devices available; echo "no iPhone simulator"; exit 1; }
xcrun simctl bootstatus "$phone" -b >/dev/null
xcrun simctl install "$phone" "$app"

for language in en bn; do
    for screen in login register password code reset home connected expired locations menu; do
        xcrun simctl launch --terminate-running-process "$phone" $id -demo $screen -AppleLanguages "($language)" >/dev/null
        sleep 4
        # Still running, not crashed.
        xcrun simctl spawn "$phone" launchctl list | grep -q "$id" || { echo "$screen ($language): the app is not running"; exit 1; }
        xcrun simctl io "$phone" screenshot "$out/$screen-$language.png" 2>/dev/null
    done
done
ls "$out"
