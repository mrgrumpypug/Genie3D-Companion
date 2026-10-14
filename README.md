# Genie3D Companion 2.0

**Genie3D Companion 2.0** is the local-first, cross-platform companion system for the [Genie3D](https://github.com/mrgrumpypug/Genie3D) desktop 3D reconstruction engine.

It turns your smartphone into an intelligent, guided 3D photogrammetry and scanning camera with automatic exposure, blur filtering, motion-delta shutter, and reliable resumable transfer directly into your desktop reconstruction projects.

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
- **PWA**: Static production bundle published to GitHub Pages.
