# Spindle Privacy

Spindle runs on your Mac. It has no analytics and no ads.

## What leaves your Mac

| Feature | Data sent | Destination |
|---------|-----------|-------------|
| Licence check | Hardware ID, Mac name, app version, macOS version, licence key and email (when licensed) | `spindle-panel.abheeekeshriii.workers.dev` (HTTPS) |
| Weather | Approximate IP location (when Location is off or slow) | `ipwho.is` (HTTPS) |
| Weather | Latitude and longitude, rounded to 2 decimal places | `api.met.no` (HTTPS) |
| Lyrics | Track title and artist | `lrclib.net` (HTTPS) |
| Wallpapers | Nothing is sent; pictures are downloaded from the manifest URLs | Cloudinary (HTTPS) |
| Updates | Nothing is sent; the app reads the public GitHub release | `api.github.com` (HTTPS) |

## What stays on your Mac

- Clipboard history is kept in memory only and is lost when Spindle quits. Items marked concealed by a password manager are skipped.
- Face Unlock feature prints are stored in `~/Library/Application Support/Spindle/face-prints.plist`, readable by your user only (0600). You can remove them in Settings > Face Unlock.
- Licence data is stored in `~/Library/Application Support/Spindle/spindle-license.plist`, readable by your user only (0600).
- Lyrics cache and wallpapers are stored in Application Support.
- Audio from the system is analysed on the Mac for the equalizer and Beat Glow. It is not recorded and not sent.

## Permissions

Spindle asks for camera (mirror, Face Unlock), audio capture (equalizer, Beat Glow), Automation (Spotify, Music, browsers), Location (weather) and Calendar (calendar page). Each feature works only after you allow it in macOS.
