# Mudra Web / Bridge

Remote BLE development console: a native Flutter gateway on computer A, Flutter Web in Chrome on computer B, and an authenticated Cloudflare Worker / Durable Object relay. This is a first generic GATT MVP, not the complete Mudra Link UI.

## Deployment

Cloudflare hosts everything: Flutter Web, authentication, persistent accounts, device registry and the WebSocket relay. No Firebase, Google OAuth, GitHub account or Cloudflare Access setup for users.

Users register with an email (used as an unverified login identifier) and a non-empty password (one character is accepted for the proof of concept; use strong passwords for any real device or public deployment). The site displays a high-entropy recovery code once; save it in a password manager. Forgot password accepts that code, sets a new password, generates a replacement recovery code, and revokes existing browser sessions and gateway credentials. The native bridge must be paired again afterward. No email is sent and no email ownership is asserted. If the user loses both password and recovery code, automatic account recovery is not possible.

Actual email verification and email-based password reset can be added using Cloudflare Email Service, which requires an onboarded sending domain and, for arbitrary recipients, Workers Paid. This initial configuration does not enable email sending. Do not use unverified email identifiers for invitations, identity proof or account linking.

Passwords are salted and hashed with scrypt (N=32768, r=8, p=3), recovery codes and session tokens are stored as hashes, and the edge enforces same-origin authentication requests and per-IP/per-account attempt limits. The implementation still needs integration, abuse-resistance, performance and security review before public or sensitive use; password hashing performance on the selected Workers plan must be tested.

### Option A — deploy from GitHub (no local Flutter installation needed)

In [repository secrets](https://github.com/alex00Pirotskyi/mudra_flutter_web/settings/secrets/actions), configure the following two Actions secrets (or configure them on the production environment):

| Secret | Value |
| --- | --- |
| CLOUDFLARE_ACCOUNT_ID | Target Cloudflare account ID |
| CLOUDFLARE_API_TOKEN | Cloudflare token scoped to the target account with permission to create/deploy Workers and Durable Objects |

Open [Actions → Deploy Mudra Web](https://github.com/alex00Pirotskyi/mudra_flutter_web/actions/workflows/deploy.yml), select **main**, and click **Run workflow**. The job tests the relay, builds Flutter Web, installs Wrangler, then deploys the assets and relay together. The Worker URL is printed in the deployment log. Configure production environment branch restrictions/approvals as appropriate. Deployments run manually, never from pull requests.

### Option B — one-command local deployment

Install Flutter, Node.js 22.9+, npm and Make (Linux/macOS or a suitable shell). Copy `relay/.deploy.env.example` to `relay/.deploy.env` and fill in the values. Do not commit that file. Authenticate via a Cloudflare token or run `cd relay && npm install && npx wrangler login` first (omit the empty Cloudflare environment variables when using Wrangler login).

From the repository root:

```sh
make deploy
```

This runs protocol tests and syntax checks, builds Flutter Web in release mode, installs Wrangler and deploys it with the relay and Durable Object migration. No other credentials or authentication setup are required.

For already-built assets, run `make deploy-only`. For a Windows native bridge build, run `make bridge-windows` on a Windows host with the Flutter Windows toolchain, or download the Windows build artifact from the CI workflow (keep the whole release directory together).

### Connect a device

1. On a developer PC, double-click `run_bridge.bat` (builds if necessary). Other users open [Mudra Web](https://mudra-web.alex-pirotskiy.workers.dev/) and click **Install Windows Bridge**, then run `MudraBridgeSetup.exe`. The website checks availability and streams the public GitHub Release asset as a same-origin download, published after successful CI, so no GitHub account or ZIP extraction is needed. Unpublished installers show an inline message instead of opening a GitHub 404 page. Setup installs per user, creates Start menu and desktop shortcuts, and offers to launch the bridge. The Windows demo uses standard Inno Setup without mandatory signing credentials. It is explicitly labeled unsigned and may receive browser or SmartScreen warnings. The signed release workflow remains optional.
2. Click Sign in with browser, sign in or register, match the confirmation code and click Link computer. The bridge connects automatically and remembers the account. The hosted relay URL is built in. Override for another environment at build time with `--dart-define=RELAY_URL=https://your-host`.
3. Select your nearby Mudra using Connect & allow control. This explicitly approves remote writes; you can disable writes locally at any time.
4. Open the website on any computer and sign in to the same account. Claim the gateway and select the connected device. Keep the bridge running on the Bluetooth host.
5. Stop the bridge locally or revoke its gateway on the website. Pairing expires after five minutes. Gateway credentials expire after 90 days; new browser sessions persist for up to 90 days by default. Existing 14-day sessions retain their original expiry. The legacy manual gateway creation route remains available for compatibility.

Verify login, account isolation and actual device communication before using real research data. macOS universal app builds are checked by CI. Only signed and notarized macOS DMGs will be publicly distributed. Real hardware testing remains required; mobile is not a release target.

## Design

- Account isolation by normalized email login identifier and one Durable Object per account. Email ownership is not verified. Server-side credentials stored as hashes; native storage uses OS secure storage. Browser sessions use secure HttpOnly cookies. Same-origin requests enforced. Gateway credentials sent only in TLS Authorization headers.
- Gateway connection and device approval are local. Writes are disabled until explicitly approved. One browser controller per gateway. Disconnect/revoke invalidates access. Gateway write operations are serialized and are never automatically retried by the application. GATT completion is not firmware confirmation.
- Generic operations: discover/read/write/subscribe/unsubscribe. No proprietary firmware commands or keys are shipped. Notifications retain characteristic/service identity, sequence, hex bytes, host receive time and plugin timestamp where available. Bounded preview buffers, batching and one outstanding batch with acknowledgment. Preview can drop frames and is NOT a dataset recorder.
- WebSocket transport uses JSON/hex initially for simplicity, not the final binary high-rate transport. Relay can see plaintext BLE payloads after TLS termination. Obtain device-user consent; do not use for sensitive recordings until a privacy review and end-to-end encryption are complete.
- No public listening port on the bridge; outgoing HTTPS and WSS only. Browser pairing uses a high-entropy expiring link, a separate native-only secret and explicit account confirmation. No credential copying.
- Existing private MudraFlutter is unchanged. Full feature migration, platform-specific BLE adapter parity, local durable recording, signed installers, offline buffering, remote BLE scan/connect, and hardware acceptance testing are separate milestones.

## Verification

`make test` installs relay dependencies and runs protocol validation and password hashing and authentication utility tests. GitHub CI also syntax-checks the relay, compiles Flutter Web and Windows bridge, builds an Inno Setup executable with the app-local Visual C++ runtime, and smoke-tests installation and uninstallation before publishing. Cloudflare integration tests, rate-limit hardening, credential rotation UX, hardware streaming tests, and independent security review are required before production.

The website offers **Install macOS Bridge** alongside Windows. The Mac download uses a separate public release and is not available until signing and notarization succeed. The bridge bundle identifier is `com.mudra.web.bridge`.

## Trusted macOS distribution

The separate bundle identifier is `com.mudra.web.bridge`, not the existing Mudra Link TestFlight identifier. The original private project remains unchanged. The original signing workflow uses `APPLE_CERTIFICATE_P12_BASE64`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_TEAM_ID` and an iOS provisioning profile. GitHub repository secrets cannot be read back or automatically copied. Reuse the same Apple developer team if authorized; use an actual **Developer ID Application** certificate for direct distribution. Apple Distribution/TestFlight certificates and mobile provisioning profiles cannot replace it.

On a Mac with a valid Developer ID Application certificate and its private key already in Keychain, configure notarization once via `xcrun notarytool store-credentials mudra-notary` (interactive), then run `make macos-release`. The signed, notarized DMG is written to `dist/MudraBridge-macOS.dmg`. If multiple signing identities are installed, set `MUDRA_CODESIGN_IDENTITY` to the authorized Developer ID identity SHA-1. To publish from a trusted Mac with an authenticated developer GitHub CLI, run `GITHUB_SHA=$(git rev-parse HEAD) bash installer/publish_version.sh macos` after building and notarizing that exact commit. No user GitHub account required.

For CI publication, create a restricted `macos-signing` GitHub environment, restrict it to main and trusted maintainers, and supply the following secrets through GitHub settings. Never commit certificate/private key material. The signing job imports the key into a temporary keychain and destroys it after use:

- `APPLE_CERTIFICATE_P12_BASE64` (Developer ID Application certificate with its private key)
- `APPLE_CERTIFICATE_PASSWORD`
- `APPLE_TEAM_ID`
- `APPLE_ID` (authorized Apple developer account)
- `APPLE_APP_SPECIFIC_PASSWORD` (notarization)

Run [Release trusted macOS installer](https://github.com/alex00Pirotskyi/mudra_flutter_web/actions/workflows/release-macos.yml) from main. This builds, signs inside-out with hardened runtime and timestamp, notarizes app and DMG, staples both tickets, assesses with Gatekeeper and publishes only if all checks pass. Regular CI does not access signing secrets or publish unsigned Mac installers. TestFlight would require a separate App Store Connect app and beta configuration; it is not used for this distribution path.

Both `/download/windows` and `/download/macos` support HEAD availability checks and stream published installer files with attachment filenames. Installer bytes are not stored in the Worker or buffered in memory.

## Trusted Windows distribution

For the controlled proof of concept, the website offers the explicitly labeled unsigned, revision-specific Windows installer. Standard CI builds and smoke-tests the setup, publishes it and its SHA-256 checksum, and requires no signing secrets. The optional signed release remains available separately at `/download/windows-signed` after its workflow succeeds. A clean build and smoke tests are not proof of malware absence.

Use an authorized, currently valid CA-issued code-signing certificate from the existing MudraFlutter release process, if available. GitHub cannot reveal or copy its secret values. Create a protected `windows-signing` environment restricted to main and trusted maintainers, then configure `WINDOWS_SIGNING_PFX_BASE64` and `WINDOWS_SIGNING_PFX_PASSWORD` securely. Hardware-backed or cloud signing identities may require a different signing integration; do not export non-exportable keys. No private key should be committed. The workflow verifies the certificate against existing trust roots; it does not disable security controls.

Run [Release signed Windows installer](https://github.com/alex00Pirotskyi/mudra_flutter_web/actions/workflows/release-windows.yml). The workflow signs the application, installer and uninstaller, timestamps signatures, verifies installed files, runs installation/uninstallation tests and publishes a SHA-256 checksum. A valid signature authenticates the publisher and integrity, not absence of malware. New releases may still receive browser or SmartScreen reputation warnings. Obtain a vendor review for actual malware detections before distributing.

## Native BLE discovery

The bridge uses the same discovery strategy as MudraFlutter: Windows Universal BLE system-device enumeration and scanning, with FlutterBluePlus connection/GATT; macOS FlutterBluePlus system devices and scanning. Only names containing `Mudra Band` (case-insensitive) are shown, system and advertising results merge by canonical ID, and missing devices expire after four completed scan windows. Initial and idle refresh occur automatically; active streaming avoids background scanning. Connect locally to authorize remote access. Raw GATT operations use service and characteristic UUIDs without embedding firmware commands. Actual Windows HID and macOS device tests remain required. The FlutterBluePlus dependency uses the same free-license mode as the original demo; confirm license eligibility before broader distribution.

The standard installer recursively copies the entire Flutter Release directory, creates Start menu and desktop shortcuts, and offers to launch Mudra Bridge when installation finishes. For a local build on Windows, `make bridge-windows` then `powershell -NoProfile -File installer/build.ps1` produces `dist/MudraBridgeSetup.exe` (Inno Setup 6 required). The runtime bundling remains for PCs without Visual Studio. Do not bypass an actual security detection.

## Version-matched installer downloads

Deployment injects the checked-out full Git SHA into the Worker as `BRIDGE_REVISION` (not a secret). The website displays the first 12 characters, polls `/download/status`, and serves only an installer from `bridge-windows-<full-sha>`, `bridge-windows-signed-<full-sha>`, or `bridge-macos-<full-sha>`. CI embeds the same revision in the application, publishes commit-addressed files and checksums without overwriting existing releases. The bridge displays its build and reports it to the web dashboard; legacy bridges are labeled. A build not published for this exact revision is unavailable, not replaced by an older build. Closing and reinstalling the current bridge preserves the existing account link. After pushing changes, run `git pull && make deploy`; download from the website once the matching platform says ready. No new secrets are needed for unsigned Windows demos. macOS and signed Windows still require their separate signing workflows for the same commit. Earlier rolling release links are historical only.

### Self-signed Windows test certificate

For controlled testing, create a protected `windows-demo-signing` environment restricted to main. Add the environment secrets `WINDOWS_DEMO_PFX_BASE64` (base64 encoding of the PFX, not the CER) and `WINDOWS_DEMO_PFX_PASSWORD`. Run [Release self-signed Windows demo](https://github.com/alex00Pirotskyi/mudra_flutter_web/actions/workflows/release-windows-demo-signed.yml) on main. The workflow signs with the imported key, temporarily trusts the public leaf solely on the disposable CI runner to verify signatures, removes the certificate and key, and publishes a distinct revision-specific test-signed EXE. The website prefers a CA-signed release, then a self-signed test release, then the clearly labeled unsigned demo, always for the deployed revision. No end-user trust store is modified; self-signing does not make a publisher publicly trusted or remove SmartScreen warnings. Do not upload a PFX to the repository or send its password in chat.

### One-command local Windows deployment

On the Windows development PC, `make deploy` builds/tests Flutter Web and the bridge, uses the existing current-user code-signing certificate `CN=Mudra Bridge` (including its private key in Windows Certificate Store), signs/timestamps the bridge application and the Inno Setup EXE, and deploys the signed installer as a versioned Cloudflare Workers static asset alongside the web app. It does not read or upload the Desktop PFX, change trust stores, or require additional GitHub secrets. The local demo uninstaller is not signed; use the optional trusted release workflow for complete production signing. A local signing/build error aborts deployment; it never silently substitutes an unsigned file in the local signed asset slot. The installer filename includes the Git revision and the installer hash prefix. Cloudflare's per-file static asset limit is 25 MiB. The site automatically selects the local self-signed version when available (a CA-signed release, if available, still takes priority). Self-signed publishers remain untrusted on other computers and SmartScreen warnings are possible.

Prerequisites: Flutter Windows development toolchain including Windows SDK SignTool, Inno Setup 6 and the already-created valid local certificate. The local build automatically uses the thumbprint from `MudraBridge.cer` on the current user's actual Desktop, then verifies the corresponding private key and code-signing EKU in `Cert:\CurrentUser\My`. An explicit `MUDRA_LOCAL_CERT_THUMBPRINT` overrides the public CER. Without either, exactly one valid matching certificate must exist. The PFX remains private and is not read by deployment. Close any locally running build before compiling. `make deploy-only` and non-Windows deployments do not build or retain the locally signed asset; they use revision-matched published CI installers. No user needs GitHub or command line access to download from Mudra Web. Never commit PFX or private keys.

## Browser-first device connection

Link the native bridge once, then enable **Connect devices from Mudra Web** locally for that account. The explicit opt-in is remembered in secure storage and removed when unlinking. The browser claims a computer, sees its Mudra-filtered system/nearby device list, refreshes, connects, disconnects, and opens the GATT workspace. Native scan/connect/GATT calls stay serialized; both relay and bridge enforce discovered IDs and local permission, and queued commands from a released browser controller are discarded. In-flight physical operations cannot be cancelled retroactively. A device name is a discovery filter, not cryptographic hardware authentication. The native UI keeps a collapsed local diagnostics section. This public repo deliberately does not contain the original private firmware-specific pages or commands. The next integration boundary is the existing MudraFlutter BleManager transport plus its legacy facade, with private UI builds and restricted access. Real-device acceptance testing is still required.

## Original MudraFlutter web UI (private preview)

Local `make deploy` builds the original private MudraFlutter application. On the first deployment with account-based access, enter the existing Mudra login email(s) you control at the terminal prompt (or set `MUDRA_PRIVATE_UI_EMAILS` in the ignored `relay/.deploy.env`). The normalized account IDs are saved locally in `relay/.private-ui-accounts`; subsequent deployments do not prompt. To change them, set `MUDRA_PRIVATE_UI_EMAILS` again and redeploy. Do not approve email identifiers until you have created and confirmed control of those Mudra accounts; email ownership is not verified. Private assets require a live approved account session authenticated with a password of at least 15 characters. Old sessions may need a fresh login; weak demo passwords can be changed using the existing recovery flow. Newly approved account identifiers cannot be self-registered. Normal sign-in opens the original app directly, with no activation screen, code, or extra browser cookie. Worker-first asset authorization stays enabled. The old `relay/.private-ui-access` file is unused and remains ignored. The two installer buttons use version-matched downloads. `/?account=1` remains available for linking, account management and diagnostics. `make deploy-only` excludes private assets. The public generic demo remains separate. Native firmware authorization, file recording and DFU still require platform adaptations; a gated web build is not a production security review.

## Minimal native bridge

The native application now has one primary action: **Sign in with browser** before linking, or **Open Mudra Web** after linking. The matching local/browser link approval explicitly grants discovery and GATT control to that account. Previously linked computers without remote permission must choose Enable and open Mudra Web once; existing opt-ins are preserved. A small Unlink computer action stops access locally; server-side revocation remains in the web account's computer management. The bridge does not display a device list, firmware commands, scan, connect, settings or diagnostics. It only executes authenticated browser scan/connect/disconnect/GATT commands and relays raw notifications. Browser control release or relay disconnect clears previous device ownership and queues GATT disconnection. The original private web application remains the shared UI; private authorization, native filesystem recording and DFU limitations remain documented. `make deploy` builds the pinned private UI and locally signs the versioned Windows installer as before.

### Native bridge tests

The build and release workflows run the two maintained test files explicitly: `flutter test test/discovery_test.dart test/bridge_screen_test.dart` from `bridge/`. Flutter platform generation can create a default `test/widget_test.dart` for an unrelated starter application; that generated test is not part of this project. Existing local files are not deleted. Both the actual discovery and minimal interface tests remain mandatory before a local installer deployment or CI release.

### Repeatable private UI builds

The ignored `.private-mudra-ui/` clone is a Git object cache only. `make deploy` creates a fresh temporary Git worktree from the pinned private UI commit, runs Flutter there, stages only the compiled web assets, then removes that temporary worktree. Existing cache working-tree changes, staged edits, untracked files and the local account list are preserved. No manual reset or clean is required after failed builds. Regression tests exercise dirty-cache and failed-build scenarios on Linux and Windows without needing private repository credentials.
