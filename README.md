# Mudra Web / Bridge

Remote BLE development console: a native Flutter gateway on computer A, Flutter Web in Chrome on computer B, and an authenticated Cloudflare Worker / Durable Object relay. This is a first generic GATT MVP, not the complete Mudra Link UI.

## Deployment

Use **one Cloudflare origin** for web assets, API, email sign-in and WebSockets. End users do not need GitHub or Cloudflare accounts. GitHub is only the source and deployment platform.

### One-time email authentication setup

1. In Cloudflare Workers & Pages, find your account's workers.dev subdomain (or choose a custom domain). Default Worker name is `mudra-web`, so its expected origin is `https://mudra-web.YOUR-SUBDOMAIN.workers.dev`.
2. Open Cloudflare Zero Trust, configure your team domain and enable the One-time PIN identity provider under authentication / login methods.
3. Under Access controls → Applications, create a hostname/path-based Self-hosted application targeting **only** `YOUR_WORKER_HOST/auth/login`. Add an Allow policy containing the approved users' email addresses (or approved company email domains). Select One-time PIN as its login method. Do not create a Worker-level or entire-host Access policy: it could block the native gateway and WebSocket upgrades. If the dashboard requires an existing hostname, create the named Worker first or use a configured custom domain.
4. Copy the team origin `https://YOUR-TEAM.cloudflareaccess.com` and the application's 64-character Audience (AUD) tag from its Additional settings.
5. The Worker validates the signed Access JWT (RS256, issuer, audience, expiry, subject, application type, and email) on the login endpoint and issues a separate Mudra session. Account identity is a SHA-256 hash of issuer plus subject. Device access remains isolated per account.

This is an invite-only deployment; manage approved emails in the Cloudflare Access policy, not GitHub. Access policy removal stops new sign-ins; existing Mudra sessions can remain valid until the earlier of their original Access token expiry or 12 hours. Revoke gateway credentials from Mudra and stop bridges for immediate device-level revocation. Existing prototype GitHub identities and tokens are intentionally incompatible with the new account format.

### Option A — deploy from GitHub (no local Flutter installation needed)

In [repository secrets](https://github.com/alex00Pirotskyi/mudra_flutter_web/settings/secrets/actions), configure the following four Actions secrets (or configure them on the production environment):

| Secret | Value |
| --- | --- |
| CLOUDFLARE_ACCOUNT_ID | Target Cloudflare account ID |
| CLOUDFLARE_API_TOKEN | Cloudflare token scoped to the target account with permission to create/deploy Workers and Durable Objects |
| MUDRA_ACCESS_TEAM_DOMAIN | Cloudflare Access team origin, including https:// |
| MUDRA_ACCESS_AUD | Access application's Audience tag |

Open [Actions → Deploy Mudra Web](https://github.com/alex00Pirotskyi/mudra_flutter_web/actions/workflows/deploy.yml), select **main**, and click **Run workflow**. The job tests the relay, builds Flutter Web, installs Wrangler, then deploys the assets and relay together. The Worker URL is printed in the deployment log. Configure production environment branch restrictions/approvals as appropriate. Deployments run manually, never from pull requests.

### Option B — one-command local deployment

Install Flutter, Node.js 22.9+, npm and Make (Linux/macOS or a suitable shell). Copy `relay/.deploy.env.example` to `relay/.deploy.env` and fill in the values. Do not commit that file. Authenticate via a Cloudflare token or run `cd relay && npm install && npx wrangler login` first (omit the empty Cloudflare environment variables when using Wrangler login).

From the repository root:

```sh
make deploy
```

This runs protocol tests and syntax checks, builds Flutter Web in release mode, installs Wrangler and deploys it with the relay and Durable Object migration. Access configuration is uploaded as Worker secrets in the same deployment. A temporary restricted-permission secrets file is removed afterward. The deployment fails if required Access configuration is missing or malformed.

For already-built assets, run `make deploy-only`. For a Windows native bridge build, run `make bridge-windows` on a Windows host with the Flutter Windows toolchain, or download the Windows build artifact from the CI workflow (keep the whole release directory together).

### Connect a device

1. Open the deployed Worker URL in Chrome, sign in, add a gateway, and copy the one-time-displayed credential and HTTPS origin into the bridge.
2. Enable remote access, scan, connect to a BLE device, and optionally approve writes locally.
3. In Chrome, claim the gateway, select the device, discover services and issue GATT requests or subscribe to notifications.
4. Stop the bridge locally or revoke its gateway from the website to revoke access. A gateway credential expires after 90 days. Browser sessions expire at the earlier of the original Access assertion expiry or 12 hours.

Verify login, account isolation and actual device communication before using real research data. macOS/mobile packaging and permissions require platform-specific verification; they are not supported release targets yet.

## Design

- Account isolation by validated Access identity and one Durable Object per account. Access policy restricts email sign-ins. Server-side credentials stored as hashes; native storage uses OS secure storage. Browser sessions use secure HttpOnly cookies. Same-origin requests enforced. Gateway credentials sent only in TLS Authorization headers.
- Gateway connection and device approval are local. Writes are disabled until explicitly approved. One browser controller per gateway. Disconnect/revoke invalidates access. Gateway write operations are serialized and are never automatically retried by the application. GATT completion is not firmware confirmation.
- Generic operations: discover/read/write/subscribe/unsubscribe. No proprietary firmware commands or keys are shipped. Notifications retain characteristic/service identity, sequence, hex bytes, host receive time and plugin timestamp where available. Bounded preview buffers, batching and one outstanding batch with acknowledgment. Preview can drop frames and is NOT a dataset recorder.
- WebSocket transport uses JSON/hex initially for simplicity, not the final binary high-rate transport. Relay can see plaintext BLE payloads after TLS termination. Obtain device-user consent; do not use for sensitive recordings until a privacy review and end-to-end encryption are complete.
- No public listening port on the bridge; outgoing WSS only.
- Existing private MudraFlutter is unchanged. Full feature migration, platform-specific BLE adapter parity, local durable recording, signed installers, offline buffering, remote BLE scan/connect, and hardware acceptance testing are separate milestones.

## Verification

`make test` installs relay dependencies and runs protocol validation and signed JWT tests. GitHub CI also syntax-checks the relay and compiles Flutter Web and Windows bridge. Cloudflare integration tests, rate-limit hardening, credential rotation UX, hardware streaming tests, and independent security review are required before production.
