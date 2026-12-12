#!/bin/bash
# Turns on Spindle Bridge in Safari and gives it access to every website, so the island can read the
# playing track and send play/pause/next/previous to the browser.
#
# No developer switch is used: the extension is signed, so it appears in Safari Settings > Extensions
# like any other extension.
#
# macOS needs Accessibility permission for the app that runs this script (System Settings >
# Privacy & Security > Accessibility). Approve it once, then run again.
set -euo pipefail

osascript <<'APPLESCRIPT'
tell application "Safari" to activate
delay 1
tell application "System Events"
  tell process "Safari"
    keystroke "," using command down
    delay 1.5
    set w to front window

    -- Extensions: tick every Spindle Bridge row
    try
      click button "Extensions" of toolbar 1 of w
      delay 1.5
      set t to table 1 of scroll area 1 of group 2 of group 1 of group 1 of w
      repeat with r in rows of t
        try
          if (name of UI element 1 of r) contains "Spindle Bridge" then
            set cb to checkbox 1 of UI element 1 of r
            if value of cb is 0 then click cb
          end if
        end try
      end repeat
    end try

    -- Websites: give Spindle Bridge access to every site, otherwise its content script does not
    -- run on YouTube and the island can read the page but cannot send next/previous to it.
    delay 0.8
    try
      click button "Websites" of toolbar 1 of w
      delay 1.5
      set w2 to front window
      set t2 to table 1 of scroll area 1 of group 1 of group 1 of group 1 of w2
      repeat with r in rows of t2
        try
          if (description of UI element 1 of r) contains "Spindle Bridge" then select r
        end try
      end repeat
      delay 0.8
      set p to pop up button 1 of group 2 of group 1 of group 1 of w2
      if (value of p) is not "Allow" then
        click p
        delay 0.4
        key code 125
        key code 125
        key code 36
      end if
      delay 0.5
    end try

    delay 0.5
    keystroke "w" using command down
  end tell
end tell
APPLESCRIPT
