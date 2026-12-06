# Mudra Web / Bridge

Remote BLE development console: a native Flutter gateway on computer A, Flutter Web in Chrome on computer B, and an authenticated Cloudflare Worker / Durable Object relay. This is a first generic GATT MVP, not the complete Mudra Link UI.

## Deployment

Use **one Cloudflare origin** for web assets, API, OAuth and WebSockets. GitHub Actions builds the Flutter Web assets. GitHub Pages alone cannot host the relay, and a public Pages frontend introduces cross-origin cookie complications, so it is not the default deployment. Do not publish private firmware code in this public repository.

1. Build the frontend: `cd web && flutter pub get && flutter build web --release`.
2. In `relay`, run `npm install` and `npx wrangler login`. Configure your Cloudflare account and desired Worker name. Register a GitHub OAuth app with homepage equal to the Worker HTTPS origin and callback equal to that origin plus `/auth/callback`. Set GITHUB_CLIENT_ID and comma-separated numeric GITHUB_ALLOWED_IDS in wrangler.jsonc (empty denies all accounts). Set the secret with `npx wrangler secret put GITHUB_CLIENT_SECRET`.
3. Deploy via `npm run deploy` from relay. Verify login and account isolation before connecting hardware. Do not commit credentials.
4. Build the native bridge: `cd bridge && flutter create --platforms=windows --project-name mudra_bridge . && flutter pub get && flutter build windows --release`. The CI artifact contains the Windows release directory; keep the whole directory together. macOS/mobile packaging and permissions require platform-specific verification; not supported release targets yet.
5. In Chrome, open the deployed Worker, sign in, add a gateway, and copy the one-time-displayed credential and HTTPS origin into the bridge. Enable remote access, scan, connect to a BLE device, optionally approve writes locally. In Chrome, claim that gateway, select the connected device, discover services, subscribe to a characteristic or issue a GATT command.
6. To revoke access, stop the bridge locally or revoke its gateway from the website. A gateway credential expires after 90 days. Browser sessions expire after 12 hours.

## Design

- Account isolation by authenticated numeric GitHub ID and one Durable Object per account. Registration requires an explicit account allowlist. Server-side credentials stored as hashes; native storage uses OS secure storage. Browser sessions use secure HttpOnly cookies. Same-origin requests enforced. Gateway credentials sent only in TLS Authorization headers.
- Gateway connection and device approval are local. Writes are disabled until explicitly approved. One browser controller per gateway. Disconnect/revoke invalidates access. Gateway write operations are serialized and are never automatically retried by the application. GATT completion is not firmware confirmation.
- Generic operations: discover/read/write/subscribe/unsubscribe. No proprietary firmware commands or keys are shipped. Notifications retain characteristic/service identity, sequence, hex bytes, host receive time and plugin timestamp where available. Bounded preview buffers, batching and one outstanding batch with acknowledgment. Preview can drop frames and is NOT a dataset recorder.
- WebSocket transport uses JSON/hex initially for simplicity, not the final binary high-rate transport. Relay can see plaintext BLE payloads after TLS termination. Obtain device-user consent; do not use for sensitive recordings until a privacy review and end-to-end encryption are complete.
- No public listening port on the bridge; outgoing WSS only.
- Existing private MudraFlutter is unchanged. Full feature migration, platform-specific BLE adapter parity, local durable recording, signed installers, offline buffering, remote BLE scan/connect, and hardware acceptance testing are separate milestones.

## Verification

`node --test relay/test/*.test.mjs` tests pure protocol validation. GitHub CI also syntax-checks the relay and compiles Flutter Web and Windows bridge. Cloudflare integration tests, rate-limit hardening, credential rotation UX, hardware streaming tests, and independent security review are required before production.
