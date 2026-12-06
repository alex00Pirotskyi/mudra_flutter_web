# Mudra Web / Bridge

Remote BLE development console: a native Flutter gateway on computer A, Flutter Web in Chrome on computer B, and an authenticated Cloudflare Worker / Durable Object relay. This is a first generic GATT MVP, not the complete Mudra Link UI.

## Deployment

Use **one Cloudflare origin** for web assets, API, OAuth and WebSockets. GitHub Pages alone cannot host the relay. Do not publish private firmware code in this public repository.

### One-time setup

- Choose your Cloudflare Worker name (default `mudra-web`) and workers.dev subdomain in the Cloudflare dashboard. Enable workers.dev if using it. The expected URL is `https://mudra-web.YOUR-SUBDOMAIN.workers.dev`.
- Create a [GitHub OAuth app](https://github.com/settings/developers). Set its homepage to the Worker HTTPS origin and callback to that exact origin plus `/auth/callback`. Obtain the OAuth client ID and secret.
- Select permitted GitHub users by numeric ID (e.g. `gh api users/YOUR_LOGIN --jq .id`). The deployment rejects an empty allowlist.

### Option A — deploy from GitHub (no local Flutter installation needed)

In [repository secrets](https://github.com/alex00Pirotskyi/mudra_flutter_web/settings/secrets/actions), configure the following five Actions secrets (or configure them on the production environment):

| Secret | Value |
| --- | --- |
| CLOUDFLARE_ACCOUNT_ID | Target Cloudflare account ID |
| CLOUDFLARE_API_TOKEN | Cloudflare token scoped to the target account with permission to create/deploy Workers and Durable Objects |
| MUDRA_OAUTH_CLIENT_ID | GitHub OAuth app client ID |
| MUDRA_OAUTH_CLIENT_SECRET | GitHub OAuth app client secret |
| MUDRA_ALLOWED_GITHUB_IDS | Comma-separated numeric GitHub user IDs |

Open [Actions → Deploy Mudra Web](https://github.com/alex00Pirotskyi/mudra_flutter_web/actions/workflows/deploy.yml), select **main**, and click **Run workflow**. The job tests the relay, builds Flutter Web, installs Wrangler, then deploys the assets and relay together. The Worker URL is printed in the deployment log. Configure production environment branch restrictions/approvals as appropriate. Deployments run manually, never from pull requests.

### Option B — one-command local deployment

Install Flutter, Node.js 22.9+, npm and Make (Linux/macOS or a suitable shell). Copy `relay/.deploy.env.example` to `relay/.deploy.env` and fill in the values. Do not commit that file. Authenticate via a Cloudflare token or run `cd relay && npm install && npx wrangler login` first (omit the empty Cloudflare environment variables when using Wrangler login).

From the repository root:

```sh
make deploy
```

This runs protocol tests and syntax checks, builds Flutter Web in release mode, installs Wrangler and deploys it with the relay and Durable Object migration. OAuth configuration is uploaded as Worker secrets in the same deployment. A temporary restricted-permission secrets file is removed afterward. The deployment fails if required OAuth configuration is missing or malformed.

For already-built assets, run `make deploy-only`. For a Windows native bridge build, run `make bridge-windows` on a Windows host with the Flutter Windows toolchain, or download the Windows build artifact from the CI workflow (keep the whole release directory together).

### Connect a device

1. Open the deployed Worker URL in Chrome, sign in, add a gateway, and copy the one-time-displayed credential and HTTPS origin into the bridge.
2. Enable remote access, scan, connect to a BLE device, and optionally approve writes locally.
3. In Chrome, claim the gateway, select the device, discover services and issue GATT requests or subscribe to notifications.
4. Stop the bridge locally or revoke its gateway from the website to revoke access. A gateway credential expires after 90 days. Browser sessions expire after 12 hours.

Verify login, account isolation and actual device communication before using real research data. macOS/mobile packaging and permissions require platform-specific verification; they are not supported release targets yet.

## Design

- Account isolation by authenticated numeric GitHub ID and one Durable Object per account. Registration requires an explicit account allowlist. Server-side credentials stored as hashes; native storage uses OS secure storage. Browser sessions use secure HttpOnly cookies. Same-origin requests enforced. Gateway credentials sent only in TLS Authorization headers.
- Gateway connection and device approval are local. Writes are disabled until explicitly approved. One browser controller per gateway. Disconnect/revoke invalidates access. Gateway write operations are serialized and are never automatically retried by the application. GATT completion is not firmware confirmation.
- Generic operations: discover/read/write/subscribe/unsubscribe. No proprietary firmware commands or keys are shipped. Notifications retain characteristic/service identity, sequence, hex bytes, host receive time and plugin timestamp where available. Bounded preview buffers, batching and one outstanding batch with acknowledgment. Preview can drop frames and is NOT a dataset recorder.
- WebSocket transport uses JSON/hex initially for simplicity, not the final binary high-rate transport. Relay can see plaintext BLE payloads after TLS termination. Obtain device-user consent; do not use for sensitive recordings until a privacy review and end-to-end encryption are complete.
- No public listening port on the bridge; outgoing WSS only.
- Existing private MudraFlutter is unchanged. Full feature migration, platform-specific BLE adapter parity, local durable recording, signed installers, offline buffering, remote BLE scan/connect, and hardware acceptance testing are separate milestones.

## Verification

`node --test relay/test/*.test.mjs` tests pure protocol validation. GitHub CI also syntax-checks the relay and compiles Flutter Web and Windows bridge. Cloudflare integration tests, rate-limit hardening, credential rotation UX, hardware streaming tests, and independent security review are required before production.
