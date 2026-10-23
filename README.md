# Genie3D Companion 2.0 — direct-only default

The latest user requirement excludes all intermediaries, including discovery relays.
The default app now takes a desktop QR/link containing its HTTPS address, expiring
uppercase code and P256 public key. Manual entry needs the address and code.
The phone contacts only that desktop /companion/v1 endpoint, compares SAS, waits
for desktop approval and verifies an encrypted ping before completing pairing.
Photo bytes and generation/status commands retain ECDH/HKDF/AES-GCM and integrity
checks. No Nostr, STUN, TURN, hosted mailbox or VPN app is used by this direct path.

The computer must have an actually reachable public IPv6 or mapped public IPv4,
and browser-trusted TLS for the PWA. No automatic NAT mapping or certificate
provisioning is implemented. This is not yet universal plug-and-play connectivity;
CGNAT/firewall restrictions can make a direct connection unavailable. No public
address/certificate or physical cellular connection has been qualified on the
current development PC. Native IPA signing and physical tests remain required.
The desktop listener stays closed without its explicit local direct configuration.

The previous Nostr/RTC and hosted implementations remain preserved below/in source
for history; they do not satisfy the strict no-intermediary requirement. Previous
published builds used discovery relays and must not be labeled direct-only.

## Previous implementation (superseded)

# Genie3D Companion 2.0

**Genie3D Companion 2.0** is the local-first, cross-platform companion system for the [Genie3D](https://github.com/mrgrumpypug/Genie3D) desktop 3D reconstruction engine.

It turns your smartphone into an intelligent, guided 3D photogrammetry and scanning camera with automatic exposure, blur filtering, motion-delta shutter, and reliable resumable transfer directly into your desktop reconstruction projects.

## Current default: the desktop is the server

Empty GENIE_PAIRING_SERVICE_URL selects the embedded peer mode. The PC generates
the uppercase QR/code locally, approves the actual P256 safety number and serves
photos/commands over encrypted RTC. This reuses the existing RTC/STUN work, adding
the missing introduction and remembered reconnect. Customers do not deploy a Genie
HTTP server, install Docker, install a separate VPN app or configure a domain.

Encrypted ephemeral pairing/SDP introductions use public Nostr relays
(damus/nos.lol/primal) and existing Google/Cloudflare STUN. These are real external
dependencies; relays see IP/timing and might retain ciphertext. Photos/application
commands do not enter discovery. No production TURN fallback is configured;
networks blocking direct RTC fail truthfully. Physical cellular is unproven.

Native SwiftUI/Compose and platform secure storage remain. An internal bundled
WKWebView/WebView runs the shared engine, with no replacement UI or downloaded
scripts. Deliberately configured HTTPS mode remains for legacy compatibility.
Earlier hosted-service activation notes below are historical, not a prerequisite
for the current default.

Verified71641a3: [PWA](https://github.com/mrgrumpypug/Genie3D-Companion/actions/runs/39887934092),
[unsigned IPA](https://github.com/mrgrumpypug/Genie3D-Companion/actions/runs/39887934061),
[debug APK](https://github.com/mrgrumpypug/Genie3D-Companion/actions/runs/39887934095).
PWA: https://mrgrumpypug.github.io/Genie3D-Companion-Pages/ .
Actual browser public discovery/direct RTC/SAS/two synthetic photos/reconnect/revoke
passed on one computer. Physical native/cellular/GPU acceptance remains unrun;
the IPA requires signing. Source repository remains private.

## Components

- **`apps/ios/`**: Native iOS application built in Swift & SwiftUI with ARKit 6 visual-inertial tracking (iPhone 11 Pro baseline).
- **`apps/android/`**: Native Android application built in Kotlin & Jetpack Compose with ARCore motion tracking (Samsung Galaxy A52s 5G baseline).
- **`apps/pwa/`**: Lightweight TypeScript Progressive Web App for browser-based capture and pairing.
- **`packages/protocol/`**: Versioned API specification (`v1`), OpenAPI 3.1 definitions, JSON schemas, and test vectors.
- **`packages/design-tokens/`**: Shared typography, color palette, elevations, and motion curves matching the Genie3D desktop aesthetic.
- **`services/rendezvous/`**: Optional self-hostable signaling & relay service for secure out-of-home remote connectivity without port forwarding.
- **`tests/`**: Cross-platform contract, state machine, and connectivity test suites.

## Guided Orbit Scan (Auto-Shutter)

Companion 2.0 features **Genie Scan** with automatic motion-delta capture:
1. ARKit / ARCore visual-inertial tracking establishes the subject region and estimates device pose relative to the target object.
2. As the user walks around the object, the camera observes Euclidean translation and orientation delta ($Δd \ge 15\text{ cm}$ or $Δ\theta \ge 12^\circ$).
3. Real-time Laplacian sharpness and exposure analysis verifies the frame is crisp and stable.
4. The shutter triggers automatically, capturing multi-angle coverage without manual button taps or camera shake.
5. All original photos and un-falsified camera poses/intrinsics are preserved in the session manifest.

## Branches

This monorepo maintains four core branches derived from a common foundation:
- `main` — Stable integration branch and release builds.
- `ios` — Active native iOS development.
- `android` — Active native Android development.
- `pwa` — Active web / PWA development.

## Building and CI

Automated GitHub Actions workflows package testable artifacts:
- **iOS**: Unsigned IPA packaged with correct Payload structure for direct installation on Windows using Sideloadly.
- **Android**: Installable signed debug APK artifact.
- **PWA**: Static production bundle artifact, with GitHub Pages deployment once the repository plan permits it.


## Companion 2.0 Light (October 23)

This revision adapts the existing apps; SwiftUI Home/Capture/Projects/Transfers/Settings
is the PWA reference. Existing native AR scanning and local transfer remain available.
Secure code/QR pairing compares the ECDH safety number before desktop approval;
Connected requires an authenticated encrypted desktop ping. The desktop shows its
large uppercase pairing code directly under the QR.

PWA and iOS gallery transfers accept multiple photos. After verified delivery, their
Transfers screen can submit those photos to the desktop's existing generation API
and display its actual progress/completion/error. Desktop photo handles expire after
10 minutes and remain bounded to 20 photos per phone / 64 MiB total. Generation
requires the matching updated desktop source and installed local models. Outputs
are created by the existing desktop pipeline; Companion does not promise automatic
Viewport activation. Project assignment remains on the desktop.

WebRTC code is retained: PWA attempts an encrypted DataChannel using STUN and falls
back to the encrypted HTTPS mailbox. Native clients currently use encrypted HTTPS;
they do not implement native WebRTC. STUN alone does not guarantee cellular/NAT
connectivity; no physical cellular test has been completed. No Render subscription
or Docker installation is required for customers. A reachable HTTPS signaling
service is still required for across-network pairing, including initial WebRTC setup.

**Deployment blockers verified October 23:** the previously configured Fly hostname does
not resolve; this revision removes that unavailable default, and GitHub's Pages API rejects the private repository under the current
account plan. Configure a real `GENIE_PAIRING_SERVICE_URL` repository variable for
all builds. Do not interpret an empty variable or a build artifact as live pairing.
Once Pages is provisioned, set `GENIE_PAGES_ENABLED=true`; the existing PWA workflow
then uploads and deploys its Pages artifact on main. Static build artifacts remain
available independently. Repository visibility is preserved.

iOS CI produces an **unsigned IPA**, requiring Apple signing/provisioning before
installation (for example user signing through the existing sideload workflow).
Android CI produces a signed debug APK, not a Play Store release. Build results and
artifact availability must be checked on the specific GitHub Actions run.


### Published test builds

Open the PWA at https://mrgrumpypug.github.io/Genie3D-Companion-Pages/ .
Only compiled static assets are public in `mrgrumpypug/Genie3D-Companion-Pages`;
this application source repository remains private. The private-repository Pages
plan restriction is avoided by this separate artifact deployment. GitHub Pages
builds/deploys that repository's main branch. Future updates can publish the existing
Build PWA Companion workflow artifact there using the authenticated maintainer CLI;
no broad cross-repository credential is stored in this repository.

Verified builds:
- PWA: Actions run39875729472 atd318bc5; public artifact commit55620e4.
- iOS unsigned IPA: Actions run39875729385 atd318bc5.
- Android debug APK: Actions run39875646595 at69aad0d (latest Android source; later
  source commits modify only iOS/PWA).
- Contract/service checks: Actions run39875729444 atd318bc5.

**Public pairing is not activated:** these builds intentionally contain no invented
service URL. The PWA reports that configuration is missing; native code pairing
also needs GENIE_PAIRING_SERVICE_URL. Existing local connection paths are retained.
No physical phone/cellular or GPU generation acceptance is claimed by these builds.
