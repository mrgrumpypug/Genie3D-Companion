# Genie3D pairing service v2

Customers use Genie 3D on the computer and PWA/Companion on the phone. They do not install Docker, Node, a server, or configure router ports. Release builds contain the public service/PWA addresses. Hosting is operated once by the Genie team.

The active entry point is `src/pairing-server.mjs` (Node 24+). It implements HTTPS-compatible JSON pairing and a bounded encrypted mailbox. `src/server.ts` is the historical fingerprint-only WebSocket scaffold and is not used by `npm start` or the deployment packages.

## Managed hosting without Docker

`../../render.yaml` is an optional Render native Node blueprint: single service, persistent SQLite disk, health check and manual deployments. The provider supplies TLS and an initial public hostname; a custom domain can be attached later. Applying it provisions a **paid** service and disk, so choose the account and review costs before applying. No resources have been provisioned for this implementation.

1. Connect the private Companion repository to the selected hosting account. Keep the code private.
2. Use Node 24+, build command `npm run build`, start command `npm start`, root `services/rendezvous`. Attach a persistent disk and set `PAIRING_DATABASE` to a file inside its mount. The disk directory must already exist and be writable by the service user.
3. Set `ALLOWED_ORIGINS` to exact comma-separated desktop and PWA origins, e.g. Windows `http://tauri.localhost`, other release origins where applicable, and the actual HTTPS Companion origin. No wildcard or arbitrary reflected origin. Development localhost origins must be added explicitly when needed.
4. Verify `/health`, expiry/approval/revoke and a persistent-device reconnect after service restart. Protect and back up SQLite using a consistent database backup or stopped-service snapshot. A lost database revokes saved service credentials; never silently switch endpoints or invent new trust.
5. Build desktop with `VITE_GENIE_PAIRING_URL` and `VITE_GENIE_COMPANION_URL`; build PWA with the same `VITE_GENIE_PAIRING_URL`. iOS uses build setting `GENIE_PAIRING_SERVICE_URL`; Android uses Gradle property `geniePairingServiceUrl`. These are public URLs, not secrets. Ship the configured builds; customers do not enter them.
6. Qualify the actual released desktop with the phone on cellular, including approval-number comparison, photo integrity, offline return and Forget. Source/local tests do not prove that public flow.

Render references: [native web services](https://render.com/docs/web-services), [blueprint fields](https://render.com/docs/blueprint-spec), [persistent disks](https://render.com/docs/disks). Free instances do not provide the persistent disk required by this implementation: [free-service limits](https://render.com/docs/free).

## Local service development

From this directory in PowerShell:

```powershell
$env:ALLOWED_ORIGINS = 'http://localhost:1420,http://localhost:5173'
$env:PAIRING_DATABASE = 'pairing.sqlite'
npm run build
npm test
npm start
```

The command binds to `0.0.0.0` for a managed host's proxy. Local development should use an isolated development port/firewall scope. The test harness instead binds a disposable service to `127.0.0.1` and uses no production data. Client code permits HTTP only for loopback development; released endpoints must use HTTPS.

## Security and resource contract

- Server-generated eight-character unambiguous uppercase code, formatted `XXXX-XXXX`, expires after ten minutes. Refresh invalidates the previous code and pending requests. Approval consumes the code and declines the other pending requests. Saved devices survive unused-code expiry.
- Mobile receives a separate high-entropy secret and pending request. The code alone cannot authorize transfers. Both screens show a six-digit value derived from their shared secret and request ID; approve only if they match. The desktop pins the inspected device public key before approval. Registration/lookup limits, valid P-256 point checks and explicit origins are enforced.
- Credentials are stored as SHA-256 hashes on the service. Desktop stores its private identity/credentials under private app data, independently of LAN pairing. iOS uses Keychain; Android encrypts the record using an Android Keystore AES key. PWA stores its paired record in its origin's local storage; protect the PWA origin and scripts accordingly.
- Endpoints perform P-256 ECDH, HKDF-SHA256 with device ID salt and separate request/response contexts, and AES-256-GCM. Random 96-bit nonces and authenticated device/message/direction metadata prevent cross-context substitution. The relay never receives private keys or plaintext photo data. It sees routing, sizes, timing and device names. Matching-number verification is essential to binding the endpoints.
- Encrypted requests carry a timestamp (two-minute tolerance). Desktop reply caching handles HTTP retries; persistent final-transfer tombstones reject resubmission after receiver restart. Tombstones are saved before intake: a crash in that small interval requires a new transfer and checking desktop intake, rather than silently duplicating a photo.
- Each image is at most 32 MiB; chunks are 384 KiB. Desktop active image allocations total at most 32 MiB and expire after three idle minutes. Native pending intake is bounded to 20 images and 64 MiB for remote admission. Service queues permit at most 2 messages/device, 24/desktop, 256 globally, each below 790,000 encoded characters and expiring after two minutes. Devices are limited to 20/desktop. This is a single-instance initial service, not a qualified large-scale fleet deployment.
- No main FastAPI/project/generation endpoint is exposed. Remote photos enter the normal native staging queue; generation is never started remotely. Existing local Wi-Fi transfer remains a separate transport. Automatic local/remote transport selection for a v2 device is not implemented.
- Revocation stops local trust first and persists a retry outbox for service deletion. Desktop approval and mailbox replies are idempotent across lost HTTP acknowledgements.
- Socket-IP limits deliberately ignore untrusted forwarding headers. A managed reverse proxy may combine clients under one socket address; qualify provider edge limits and expected traffic before broad rollout. No raw credentials or photo contents are logged by the service.

Independent protocol review, native platform builds, production TLS/proxy limits and physical device qualification remain release gates. Local tests are not a security certification.

## Optional server-side Docker packaging

`Dockerfile`, `compose.yaml` and `Caddyfile` are an alternative for a team-operated server. They are not part of the customer installer or a prerequisite for using Genie 3D. Managed Node deployment above uses none of them.
