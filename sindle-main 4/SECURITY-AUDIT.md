# Spindle Security Audit

- Date: 2026-12-18
- Target: Spindle macOS app (`sindle-main 4`, commit `044ff82`), installed at `/Applications/Spindle.app`
- Scope: source review, app bundle and code-signing checks, licence/trial storage, local bridge server, updater, network calls, update pipeline
- Method: manual source audit plus live end-to-end tests on the running app

## 0. About Decepticon

The request was to use [BitterSecurity/Decepticon](https://github.com/BitterSecurity/Decepticon).
Decepticon could **not** be run in this environment:

- `decepticon` is not installed (`~/.decepticon` does not exist).
- The Docker daemon is not running (`colima is not running`). Decepticon needs Docker and Docker Compose.
- Decepticon needs an LLM provider credential (`decepticon onboard`), and no provider key is set in the environment.

To run Decepticon later: start Docker (`colima start`), run `curl -fsSL https://decepticon.red/install | bash`, then `decepticon onboard` with your API key.
This report therefore comes from a manual audit and live tests of the app.

## Summary

| # | Severity | Finding |
|---|----------|---------|
| 1 | High | Licence server address can be overridden in UserDefaults (`spindle.api`), so a fake server can grant a licence |
| 2 | High | Licence key, email and trial dates are stored in plain files; shared trial file is world-writable (`0666`) |
| 3 | High | Updater opens a downloaded DMG without signature or hash check; release DMG is unsigned and app is not notarised |
| 4 | Medium | Local bridge server has no real authentication; any local process can inject tracks and spoof extension origins |
| 5 | Medium | Hardcoded licence HMAC secret is still in the repo and its git history |
| 6 | Medium | App runs without the App Sandbox and requests broad permissions |
| 7 | Medium | CI stores the signing identity in the Actions cache, has `contents: write`, and runs on every branch push |
| 8 | Low | Privacy: several identifiers and track data go to third parties; face templates stored unencrypted in UserDefaults |

---

## 1. High — Licence server can be redirected from UserDefaults

**Where:** `Sources/Licensing.swift`, `Licensing.apiBase`

```swift
static var apiBase: String {
    UserDefaults.standard.string(forKey: "spindle.api") ?? "https://spindle-panel.abheeekeshriii.workers.dev"
}
```

**Issue:** Any local process can run `defaults write com.example.spindle spindle.api http://attacker.example` (CWE-15 / CWE-494).
The app then sends activation, validation and ping requests to that server. The code trusts the answers:

- `ping()`: `licensed == true` sets `state = .licensed`; if the response includes `key` that looks like `SPDL...`, it is saved.
- `activate()`: `status == 200` and `valid == true` saves the licence.
- `validate()`: `valid == true` keeps the licence.

A fake server can return `valid: true` / `licensed: true` for any code, so the licence check is bypassed.
HTTP is also accepted (no HTTPS-only check).

**Fix:** Remove the `spindle.api` override from release builds (or require a debug build / signed config). Force `https` and reject any non-HTTPS URL. Also check the server identity (for example certificate pinning or an app-level signature on responses).

## 2. High — Licence and trial data are in tamperable files

**Where:** `Sources/Licensing.swift`, `Keychain` enum

- `~/Library/Application Support/Spindle/spindle-license.plist` has mode **`-rw-r--r--` (0644)**.
  - It contains the licence `key`, `email`, `licensed = 1`, `trialEnds`, `lastSeen` in plain text.
  - Other local users can read the licence key and email.
  - The same user (or any process as that user) can edit `licensed = 1` and any key-like value to pass `refresh()`:
    `if Keychain.text(account: "licensed") == "1", !key.isEmpty { state = .licensed }`.
- `/Users/Shared/.com.spindle.trial.plist` has mode **`-rw-rw-rw-` (0666)** — world-readable and **world-writable** (CWE-732).
  - Any local user can change `firstRun` / `trialEnds`, reset or extend the trial, or break another user's trial.
  - The app sets `posixPermissions: 0o666` itself on every write.
- The "clock turn back" protection (`lastSeen`) lives in the same editable plist, so it can be changed too.
- A backup copy is also mirrored to UserDefaults (`spindle.lic.*`), which is easy to edit with `defaults write`.

**Impact:** Licence bypass, trial reset, and disclosure of licence keys and emails to other local users.

**Fix:** Do not store the trusted licence state on disk in a user-writable file. Keep a server-signed token (signed with a key only the panel has) and verify the signature on each launch; store it in the Keychain with an access-control list. Create `/Users/Shared` files with mode `0644` (read-only for others) or drop the shared plist and rely on the server + hardware UUID. Do not mirror licence values into UserDefaults.

## 3. High — Updater has no integrity check; build is not signed for distribution

**Where:** `Sources/Updater.swift`; installed app and `build/Spindle.dmg`

- `Updater` reads `browser_download_url` from the GitHub release JSON, downloads the DMG, moves it to `tmp/Spindle-<time>.dmg`, and calls `NSWorkspace.shared.open(dest)`.
- The app does **not** verify the DMG signature, notarisation, Team ID, or a hash before opening it (CWE-494).
- Files downloaded with `URLSession` do not get the `com.apple.quarantine` attribute, so opening the DMG skips the Gatekeeper "downloaded from internet" prompt.
- Release artifact is **unsigned**: `codesign -dv build/Spindle.dmg` → `code object is not signed at all`; `spctl` → `rejected`.
- Installed app is signed with an **Apple Development** certificate (not Developer ID), and `spctl -a -vv /Applications/Spindle.app` → `rejected` (not notarised).

**Impact:** If the GitHub repo/token or release asset is compromised, or the download is redirected, the app downloads and opens an attacker DMG with no check. Because the app itself is not notarised, users are also told to bypass Gatekeeper.

**Fix:** Sign and notarise the DMG with a Developer ID certificate. In `Updater`, verify the downloaded DMG with `SecStaticCodeCheckValidity` / `codesign --verify` against the expected Team ID and/or a pinned SHA-256 from the signed release notes; refuse to open on mismatch. Use the Sparkle framework or an equivalent signed-update design if possible.

## 4. Medium — Local bridge server can be spoofed by any local process

**Where:** `Sources/BrowserBridge.swift`; port `127.0.0.1:38917`

Authentication is only the static header `X-Spindle: 1`. Any local process can read that value from the extension source and send requests.

Live tests:

- `POST /report` with `X-Spindle: 1` and a fake track body → `{"cmd":[],"ok":true}`. The app accepted the fake track. A web page or local program can therefore put fake "now playing" data into the island, diary, and lock screen.
- Any extension-like origin passed: `OPTIONS` with `Origin: chrome-extension://aaaa...` returned `Access-Control-Allow-Origin: chrome-extension://aaaa...`, `200 OK`, and allowed headers. Any installed extension, or any local process that sends that Origin, can call the bridge.
- The request key `k` is chosen by the caller. A caller can use an existing key (for example `Safari:1`, `Firefox:1`) to receive the queued command (`cmd`) that Spindle sends to that tab.
- `entries` and `waiters` have no size limit; many unique keys or many open `/wait` connections can grow memory for 20 s or longer (local DoS).
- `X-Spindle` is not a secret and there is no per-connection token or extension-ID allowlist.

What is OK:

- The listener is loopback-only in practice. `lsof` shows `*:38917` (IPv6 dual-stack), but a test from the LAN IP (`10.24.161.114:38917`) failed to connect (`000`). The firewall is off on this Mac, so this is due to the `.loopback` interface setting.
- Requests without `X-Spindle` get `404`.

**Fix:** Generate a random token at launch (or use a Unix-domain socket in `~/Library/Application Support/Spindle` with `0600` permissions). Share the token only with the bundled extension. Restrict CORS to your own extension IDs. Validate and cap the number of entries and waiters per connection.

## 5. Medium — Hardcoded licence secret in repo and git history

**Where:** `scripts/make-license-code.sh` (tracked)

```bash
SECRET="spindle-licence-v1-c1f4b8a2e79d"
```

- The comment says this secret must match `Sources/Licensing.swift (Licensing.secret)`, but current `Licensing.swift` has no HMAC code. The old local HMAC check no longer exists in `Sources/`.
- The secret is in the current tree and in 3 commits in history (`177658c`, `fd31d2a`, `e3f20ec`).
- Any build that still uses the local HMAC scheme can be given a valid code by anyone with this repo. The script should be removed or rotated.

**Fix:** Delete the script and the secret from history (rewrite history or rotate the secret), and do not ship code-generation scripts in the product repo. Keep code generation on the server only.

## 6. Medium — No App Sandbox; broad entitlements

**Where:** `Spindle.entitlements`, `Info.plist`, installed app

- The app is not sandboxed (`com.apple.security.app-sandbox` is absent).
- It has camera, microphone/audio capture, Apple Events (automation of Spotify, Music, Safari, Chrome, Brave, Edge), location and calendar permissions.
- It has no `NSAppTransportSecurity` exception, so all `https://` URLs use App Transport Security (good).
- It uses a private framework (`DisplayServices` via `dlopen`) for brightness.

**Risk:** Any bug in parsing network data (LRCLIB lyrics, MET weather, Cloudinary images, GitHub release JSON, bridge JSON) gives access to the user's files and other apps, not only the app container.

**Fix:** Turn on App Sandbox if the feature set allows it. Keep only needed entitlements. Prefer public APIs over the private brightness framework.

## 7. Medium — CI workflow hardening

**Where:** `.github/workflows/swift.yml`

- It runs on `push` to **all branches** and has `permissions: contents: write`.
- The signing identity (p12) is stored in the GitHub `actions/cache` (`spindle-signing-identity-v1`). A malicious change on any branch can use the workflow and secrets/cache to extract or misuse the signing certificate.
- Actions are pinned by tag (`actions/checkout@v4`, `actions/cache@v4`, `actions/upload-artifact@v4`), not by commit SHA.
- If no certificate secrets exist, the workflow creates a **self-signed** certificate and signs the DMG with it. That build will always fail Gatekeeper on other Macs.
- The licence code secret and release upload both come from the same repo permissions.

**Fix:** Run build+sign only on `main` or protected tags. Pin actions to commit SHAs. Do not store the signing key in the Actions cache; import it per job from secrets and delete the temporary keychain at the end (`if: always()`). Set `permissions: contents: read` by default and `contents: write` only on the publish job. Do not fall back to a self-signed certificate for release builds.

## 8. Low — Privacy and data handling

- The app sends to `spindle-panel.abheeekeshriii.workers.dev`: hardware UUID (`deviceID`), device name, OS version, app version, and licence email during activation/ping.
- Weather: the IP address goes to `ipwho.is` (when Location is denied/slow), and coordinates go to `api.met.no`.
- Lyrics: track title and artist go to `lrclib.net`.
- Face Unlock: face feature prints are saved as `Data` in `UserDefaults` (`s.facePrints`). The preference file is `0600` for the current user, but the prints are not encrypted and survive app removal. The UI says it is a convenience lock, not strong security, which is good.
- Clipboard history is memory-only and skips pasteboard items marked concealed/transient (good).
- No hardcoded API tokens for third-party services were found in `Sources/`.

**Fix:** Document these network destinations in a privacy policy. Store face prints in the Keychain (or drop the persistent option). Add a way to clear them from Settings (it already exists).

## Positive controls observed

- `codesign --verify --deep --strict` on `/Applications/Spindle.app`: valid on disk and satisfies its designated requirement (development signature only).
- All network endpoints use HTTPS; there are no ATS exceptions.
- Bridge listens on loopback only in practice (LAN connection refused).
- Bridge rejects requests without `X-Spindle` (`404`).
- Wallpaper import validates extension, size, image/video dimensions and duplicates before copying.
- Wallpaper files are fixed-name downloads from a bundled manifest; no path traversal found.
- Clipboard store does not write history to disk and ignores concealed items.
- Build scripts have no `eval` of untrusted data.

## Test log (live)

| Test | Command / action | Result |
|------|------------------|--------|
| Local bridge ping | `curl -H 'X-Spindle: 1' http://127.0.0.1:38917/ping` | `200` |
| Bridge without header | `curl http://127.0.0.1:38917/ping` | `404` `{"ok":false}` |
| Bridge from LAN | `curl -H 'X-Spindle: 1' http://10.24.161.114:38917/ping` | connection failed (`000`) |
| Fake track injection | `POST /report` with `X-Spindle: 1` and fake track JSON | `{"cmd":[],"ok":true}` (accepted) |
| Fake extension origin | `OPTIONS /report` with `Origin: chrome-extension://aaaa...` | `200`, `Access-Control-Allow-Origin` echoed |
| Licence file perms | `stat` on `spindle-license.plist` | `-rw-r--r--` (0644), contains `key`, `email`, `licensed=1` |
| Shared trial file perms | `stat` on `/Users/Shared/.com.spindle.trial.plist` | `-rw-rw-rw-` (0666) |
| App signature | `codesign -dv` / `codesign --verify --deep --strict` | Apple Development cert, valid locally, not notarised |
| Gatekeeper app | `spctl -a -vv /Applications/Spindle.app` | `rejected` |
| Gatekeeper DMG | `spctl -a -t open --context ... build/Spindle.dmg` / `codesign -dv` | `rejected`, code object is not signed at all |
| Secret in repo | `git grep 'spindle-licence-v1' HEAD` / `git log -S` | found in script + 3 commits |
| Sandbox entitlement | `codesign -d --entitlements :-` | no sandbox entitlement |
| Bridge listener | `lsof -nP -iTCP -sTCP:LISTEN` | `TCP *:38917` (but LAN test refused) |

Note: the fake track injected during testing expired after 6 seconds and no persistent data was changed.

---

# Second audit pass (2026-12-18)

Deeper review after the first round of fixes. All items below are fixed in the working tree.

| # | Severity | File | Issue | Fix |
|---|----------|------|-------|-----|
| 9 | High | `Sources/WallpaperLibrary.swift` | `library.json` imported file names and item ids were used directly in paths. A hand-edited or corrupted file could delete or write files outside `Application Support/Spindle/Wallpapers` (`../`). | Stored names must be plain `UUID.ext` style names; tags used for rendered files are sanitised to letters, digits and dashes. |
| 10 | Medium | `Sources/BrowserBridge.swift` | Negative `Content-Length` could trap the app (crash) and huge lengths made the parser keep buffering. Pending commands were never pruned for tabs that stopped reporting. | Length must be 0..100000 or the request is dropped. Pending commands are pruned with their entries. Open wait connections are cancelled on stop. |
| 11 | Medium | `Sources/NowPlaying.swift`, `Sources/LockMist.swift` | Artwork URLs from browser tabs or page metadata were trusted. A `file://` link could make the app read local files. | Only `http`/`https` web artwork is accepted. Local files are read only when they are Apple Music covers inside the app cache. YouTube ids are checked (11 safe characters, real host suffix). |
| 12 | Medium | `Sources/Updater.swift` | The release JSON download URL was used without checking its host, and `codesign` was run on any path. | Download URL must be HTTPS `github.com/Keshriji/sindle/releases/download/...`. Verification runs only on the temp DMG file. |
| 13 | Medium | `scripts/package.sh`, `.github/workflows/swift.yml` | A failed identity signing fell back to an ad-hoc signature, and the workflow could publish that build. | CI sets `SPINDLE_REQUIRE_SIGNING=1`: no fallback, build fails. The publish job also refuses any build whose kind is not `identity`. |
| 14 | Low | `Extension/background.js` | `msg.data` could override the computed tab key `k` in `Object.assign`. | The key is now written last. |
| 15 | Low | `Sources/Licensing.swift` | `trial.ends` / `seconds_left` from the panel were accepted without a finite or range check. | Values must be finite; `ends` must be in 0..2100. |
| 16 | Bug | `scripts/safari-extension.sh` | Bundle id patch edited `project.xcproj` (wrong file name), so it never ran. | Uses `project.pbxproj`. |

## Checks

- `bash -n` on all scripts: pass.
- `node --check` on extension JS: pass.
- `swift build`: pass.
- `scripts/package.sh`: pass, DMG signed with identity, `codesign --verify --strict build/Spindle.dmg`: pass.
- Installed to `/Applications/Spindle.app` and launched. Bridge ping returns `{"ok":true,"app":"Spindle"}` after a request with `Content-Length: -1`; app stays running.

## Pairing (fixes finding 4)

- The app makes a random 128-bit code at launch and saves it in `~/Library/Application Support/Spindle/bridge-token` (mode `0600`). Settings > Now Playing > Browser extension shows the code and has Copy and New code buttons.
- The extension popup (click the extension icon) takes the code once and stores it in extension storage. Every `/report`, `/wait` and `/ping` request must send `X-Spindle-Token` with the code. A missing or wrong code gets `401`.
- The extension's `/wait` loop now waits at least 1 second after an instant reply, so a full waiter table cannot make it spin.
- Tested live: no token -> 401, wrong token -> 401, right token -> 200; token file is `-rw-------`; token stays the same across restarts; background.js mock test confirms the token header is sent.
