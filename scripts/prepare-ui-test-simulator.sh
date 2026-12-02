#!/bin/bash
# Prepares a simulator for the UI tests of typing text: gives it the Japanese kana keyboard and an English one, turns on
# autocorrection, and disconnects the hardware keyboard of the Mac from it, which would hide the keyboard of the screen.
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
  'ja_JP-Kana@sw=Kana;hw=Automatic' 'en_JP@sw=QWERTY;hw=Automatic'
xcrun simctl spawn "$udid" defaults write -g AppleKeyboardsExpanded -int 1

# Autocorrection, and the keyboards that were used last. The keyboard offers no autocorrection in the apps while these
# name an English keyboard that the list doesn't have.
english='en_JP@sw=QWERTY;hw=Automatic'
kana='ja_JP-Kana@sw=Kana;hw=Automatic'
xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences KeyboardAutocorrection -bool true
xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences KeyboardLastUsed "$english"
xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences KeyboardLastUsedForLanguage -dict \
  ASCIICapable "$english" en_JP "$english" ja_JP "$kana" NonASCII "$kana"
xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences KeyboardsCurrentAndNext -array \
  "$english" "$english" "$kana"
# The introduction of sliding across the letters, which covers the English keyboard when it shows for the first time.
xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
xcrun simctl shutdown "$udid"

# The setting of Connect Hardware Keyboard of the simulator, for this simulator only. A simulator that Device Hub has
# shown already has settings, which are left as they are.
if ! defaults read com.apple.iphonesimulator DevicePreferences 2>/dev/null | grep -qF "\"$udid\""; then
  defaults write com.apple.iphonesimulator DevicePreferences -dict-add "$udid" \
    '<dict><key>ConnectHardwareKeyboard</key><false/></dict>'
fi

echo "The simulator has the kana keyboard and autocorrection. If the UI tests still find no keyboard on the screen,"
echo "turn off Connect Hardware Keyboard for the simulator in Device Hub."
