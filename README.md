# Mudra Web / Bridge

Remote BLE development console: a native Flutter gateway on computer A, Flutter Web in Chrome on computer B, and an authenticated Cloudflare Worker / Durable Object relay. This is a first generic GATT MVP, not the complete Mudra Link UI.

## Deployment

Cloudflare hosts the Flutter Web assets, API and WebSocket relay. Firebase Authentication handles public user registration, Google sign-in, email/password authentication, email verification and password reset. GitHub is solely the source and deployment platform.

### One-time Firebase setup

1. Create a project in [Firebase Console](https://console.firebase.google.com/) and register a **Web app**. Analytics and Firestore are not required.
2. In Authentication → Sign-in method, enable **Email/Password** and **Google**. Set the support email requested by Google sign-in.
3. In Authentication → Settings → Authorized domains, add the production hostname (default `mudra-web.YOUR-SUBDOMAIN.workers.dev`), without the scheme or path. Remove any old Cloudflare Access protection on the Worker if configured.
4. Copy the web SDK configuration object from Project settings → General → Your apps. Convert it to valid JSON (quoted keys and values, no JavaScript assignment). Set it as the single GitHub Actions secret `MUDRA_FIREBASE_CONFIG`. This is public client configuration, **not** a Firebase service account/private key. Do not supply admin credentials.
5. The Worker independently validates signed Firebase ID tokens (Google certificate keys, RS256, issuer, audience, expiry, subject, authentication time, verified email and sign-in provider), then creates a same-origin secure session. Account identity is derived from project ID and Firebase UID, not email or display name. No device data or passwords are stored in Firebase by this app.

Users can register themselves. Email/password users must verify ownership of their email before connecting a gateway. Firebase stores browser sign-in state and handles password reset emails. The relay renews sessions while the app is open. Existing prototype Access/GitHub identities are not migrated. Browser sessions are capped by Firebase ID token expiry (normally one hour); existing gateway tokens remain valid for up to 90 days unless revoked. Do not treat password reset as immediate device-gateway revocation.

### Option A — deploy from GitHub (no local Flutter installation needed)

In [repository secrets](https://github.com/alex00Pirotskyi/mudra_flutter_web/settings/secrets/actions), configure the following three Actions secrets (or configure them on the production environment):

| Secret | Value |
| --- | --- |
| CLOUDFLARE_ACCOUNT_ID | Target Cloudflare account ID |
| CLOUDFLARE_API_TOKEN | Cloudflare token scoped to the target account with permission to create/deploy Workers and Durable Objects |
| MUDRA_FIREBASE_CONFIG | Firebase web app configuration as valid JSON |

Open [Actions → Deploy Mudra Web](https://github.com/alex00Pirotskyi/mudra_flutter_web/actions/workflows/deploy.yml), select **main**, and click **Run workflow**. The job tests the relay, builds Flutter Web, installs Wrangler, then deploys the assets and relay together. The Worker URL is printed in the deployment log. Configure production environment branch restrictions/approvals as appropriate. Deployments run manually, never from pull requests.

### Option B — one-command local deployment

Install Flutter, Node.js 22.9+, npm and Make (Linux/macOS or a suitable shell). Copy `relay/.deploy.env.example` to `relay/.deploy.env` and fill in the values. Do not commit that file. Authenticate via a Cloudflare token or run `cd relay && npm install && npx wrangler login` first (omit the empty Cloudflare environment variables when using Wrangler login).

From the repository root:

```sh
make deploy
```

This runs protocol tests and syntax checks, builds Flutter Web in release mode, installs Wrangler and deploys it with the relay and Durable Object migration. Firebase web configuration is uploaded as a Worker secret in the same deployment. A temporary restricted-permission secrets file is removed afterward. The deployment fails if required Firebase configuration is missing or malformed.

For already-built assets, run `make deploy-only`. For a Windows native bridge build, run `make bridge-windows` on a Windows host with the Flutter Windows toolchain, or download the Windows build artifact from the CI workflow (keep the whole release directory together).

### Connect a device

1. Open the deployed Worker URL in Chrome, sign in, add a gateway, and copy the one-time-displayed credential and HTTPS origin into the bridge.
2. Enable remote access, scan, connect to a BLE device, and optionally approve writes locally.
3. In Chrome, claim the gateway, select the device, discover services and issue GATT requests or subscribe to notifications.
4. Stop the bridge locally or revoke its gateway from the website to revoke access. A gateway credential expires after 90 days. Browser sessions expire at Firebase ID token expiry and are refreshed while signed in.

Verify login, account isolation and actual device communication before using real research data. macOS/mobile packaging and permissions require platform-specific verification; they are not supported release targets yet.

## Design

- Account isolation by validated Firebase UID and one Durable Object per account. Users must have a verified email. Server-side credentials stored as hashes; native storage uses OS secure storage. Browser sessions use secure HttpOnly cookies. Same-origin requests enforced. Gateway credentials sent only in TLS Authorization headers.
- Gateway connection and device approval are local. Writes are disabled until explicitly approved. One browser controller per gateway. Disconnect/revoke invalidates access. Gateway write operations are serialized and are never automatically retried by the application. GATT completion is not firmware confirmation.
- Generic operations: discover/read/write/subscribe/unsubscribe. No proprietary firmware commands or keys are shipped. Notifications retain characteristic/service identity, sequence, hex bytes, host receive time and plugin timestamp where available. Bounded preview buffers, batching and one outstanding batch with acknowledgment. Preview can drop frames and is NOT a dataset recorder.
- WebSocket transport uses JSON/hex initially for simplicity, not the final binary high-rate transport. Relay can see plaintext BLE payloads after TLS termination. Obtain device-user consent; do not use for sensitive recordings until a privacy review and end-to-end encryption are complete.
- No public listening port on the bridge; outgoing WSS only.
- Existing private MudraFlutter is unchanged. Full feature migration, platform-specific BLE adapter parity, local durable recording, signed installers, offline buffering, remote BLE scan/connect, and hardware acceptance testing are separate milestones.

## Verification

`make test` installs relay dependencies and runs protocol validation and signed Firebase JWT tests. GitHub CI also syntax-checks the relay and compiles Flutter Web and Windows bridge. Cloudflare integration tests, rate-limit hardening, credential rotation UX, hardware streaming tests, and independent security review are required before production.
