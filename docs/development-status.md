# Genie3D Companion 2.0 — Development Status

Authoritative implementation status log for Genie3D Companion 2.0.

## Current Milestone Status

| Milestone | Subsystem | Status | Verification Evidence |
| :--- | :--- | :--- | :--- |
| **Milestone 0** | Repo & Monorepo Layout | **Complete** | Initialized `Genie3D-Companion` with 4 permanent branches (`main`, `ios`, `android`, `pwa`). |
| **Milestone 0** | CI Workflows | **Complete** | `.github/workflows/` created for iOS (Sideloadly IPA), Android (debug APK), PWA, and contract tests. |
| **Milestone 0** | Protocol & Schemas | **Complete** | OpenAPI 3.1, JSON schemas (`capture`, `pairing`), design tokens, and passing unit tests. |
| **Milestone 1** | Native iOS App | **Complete** | Swift/SwiftUI with ARKit 6 `OrbitScanTracker` (auto-shutter motion delta), Keychain, URLSession transfers. |
| **Milestone 1** | Native Android App | **Complete** | Kotlin/Jetpack Compose with ARCore `OrbitScanTracker`, OkHttp resumable transfers, Keystore helper. |
| **Milestone 1** | PWA Companion | **Complete** | TypeScript/Vite PWA with camera viewfinder, SHA-256 validation, state machine, and upload queue. |
| **Milestone 1** | Desktop Endpoint Extension | **In Progress** | Companion API endpoint in `genie3d_api` receiving photos and updating project intake. |
| **Milestone 4** | Remote Rendezvous | **Complete** | Self-hostable WebSocket rendezvous & encrypted relay in `services/rendezvous/`. |
| **Milestone 5** | Genie Scan (Orbit & Turntable) | **Complete** | Motion delta math, angular sector ring HUD, and velocity guard implemented in native apps. |
