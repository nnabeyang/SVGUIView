#!/bin/bash
# Prepares a simulator for the UI tests of typing text: gives it the Japanese kana keyboard and an English one, and
# disconnects the hardware keyboard of the Mac from it, which would hide the keyboard of the screen.
#
#   scripts/prepare-ui-test-simulator.sh <UDID>
#
# Use a simulator of its own for the UI tests, since a person can't type into it with the keyboard of the Mac
# afterwards. The simulator reads its keyboards when it boots, so it's shut down at the end.
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <UDID>" >&2
  exit 64
fi
udid=$1

if ! xcrun simctl list devices | grep -qF "($udid)"; then
  echo "No simulator has the UDID $udid." >&2
  exit 66
fi
xcrun simctl bootstatus "$udid" -b >/dev/null

# The keyboards that a person adds in Settings, which the list of keyboards shows when it's expanded.
xcrun simctl spawn "$udid" defaults write -g AppleKeyboards -array \
  'ja_JP-Kana@sw=Kana;hw=Automatic' 'en_US@sw=QWERTY;hw=Automatic'
xcrun simctl spawn "$udid" defaults write -g AppleKeyboardsExpanded -int 1
xcrun simctl shutdown "$udid"

# The setting of Connect Hardware Keyboard of the simulator, for this simulator only. A simulator that Device Hub has
# shown already has settings, which are left as they are.
if ! defaults read com.apple.iphonesimulator DevicePreferences 2>/dev/null | grep -qF "\"$udid\""; then
  defaults write com.apple.iphonesimulator DevicePreferences -dict-add "$udid" \
    '<dict><key>ConnectHardwareKeyboard</key><false/></dict>'
fi

echo "The simulator has the kana keyboard. If the UI tests still find no keyboard on the screen, turn off"
echo "Connect Hardware Keyboard for the simulator in Device Hub."
