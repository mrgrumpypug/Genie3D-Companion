# Genie3D Companion / PWA 2.0 icon reference

Approved by Filip on 2026-10-22 for future iPhone companion, PWA and potentially Android apps. The approved design is the cyan/blue/violet halftone sphere on a square black background. Let each platform apply its own outer mask. Preserve the artwork, colors and proportions; do not add a baked rounded rectangle, glass tile or external shadow.

This is a prepared asset pack, not a deployment. Current desktop and Genie3D Link branding are unchanged. The historical [Companion 2.0 task](../../agent/tasks/2026-10-14-companion-2-alpha.md) describes a separate companion repository; its current branches/builds were not inspected or modified for this pack. Use this pack when work resumes there.

## Source and reproducibility

- [Original master](source/app-icon-square.svg): exact bytes of `halftone-sphere-app-icon final square.svg` supplied by the user. SHA-256: `47d6ad5196f54a1aa7b868d95b21d8171ddaf64fb0051f00ffdd56a3cf23cd9a`.
- [Asset manifest](asset-manifest.json): output dimensions, SHA-256 hashes, safe-area geometry, renderer versions and PNG checks.
- [Generator](generate.cjs): deterministic raster export and Android foreground extraction; uses Node.js and `sharp` 0.35.5. No AI image generation or tracing.
- Master viewBox is 4267 square; sphere diameter is approximately 65.72% of width. Its background rectangle is 4266.667 wide/high. Opaque PNG exports flatten that negligible edge to black; the preserved master is unchanged.

Run from the repository root with `sharp` available to Node:

```powershell
node docs/design/companion-v2-icons/generate.cjs
```

If using the Codex bundled runtime, obtain its current dependency directory with `load_workspace_dependencies`, then set `$env:NODE_PATH` to its Node packages directory before running. Do not assume another developer has the same installation path. Regeneration overwrites only known derived files in this pack. Copy the whole pack when moving to the companion repository so provenance and regeneration remain together.

## PWA 2.0 integration

Copy `pwa/*.png` to the future app's `public/icons/` directory. Merge [manifest.icons.json](pwa/manifest.icons.json) into the app's real manifest; it is an icons-only fragment, not a complete installable manifest. Keep the app's real name, start URL, scope, display mode and manifest link. Add [head.html](pwa/head.html) links to the document head. For deployment under a URL subpath, adjust the absolute head links and manifest-relative icon paths to match the deployed base path.

The pack includes opaque 192/512 PNGs declared separately as `any` and `maskable`, a 180px Apple touch icon, and 16/32/48px favicon PNGs. `any` and `maskable` exports intentionally have identical pixels: the supplied composition already fits the maskable safe circle. Keeping declarations separate permits future platform tuning without changing the master. The SVG alone should not be relied on for all installed-app icon surfaces.

The sphere fits within the central 80%-diameter PWA safe circle. See [web.dev maskable guidance](https://web.dev/articles/maskable-icon). Browser tab favicons do not necessarily receive a rounded app mask. Fine halftone detail naturally reduces at favicon sizes; a simplified small-size mark would be a separate design decision.

When integrating, update the real service worker's asset cache/version as appropriate, check all deployed URLs and test install/reinstall on iOS Safari and Android Chrome. Old home-screen icons can remain cached.

## iPhone companion integration

Copy [AppIcon.appiconset](ios/AppIcon.appiconset/Contents.json) into the app's asset catalog, preserving its directory name. The universal iOS catalog contains an opaque 1024px square PNG. Select `AppIcon` in the iOS target's asset-catalog app-icon setting. Xcode/platform compatibility must be checked in the actual project; older projects may require explicit per-device sizes generated from the same master.

This is a flattened baseline asset, not a completed Icon Composer layered document. When adopting current Apple layered icon appearances, import/review the original vector layers in Icon Composer and check the default, dark, tinted and clear variants. Do not assume automatic effects preserve the sphere's authored highlight or contrast. Apple applies the outer rounded corners; keep exported artwork square. See [Apple app-icon guidance](https://developer.apple.com/design/human-interface-guidelines/app-icons/).

## Android companion integration

Merge `android/res/` into the Android app's `src/main/res/` after reviewing existing resource-name collisions. Set application attributes `android:icon="@mipmap/ic_launcher"` and `android:roundIcon="@mipmap/ic_launcher_round"`. The round alias exists for API 26+, matching the historical companion minimum API 30; projects supporting older Android versions need a pre-26 round alias or should omit `roundIcon` there.

The adaptive icon uses a solid black color background and a transparent sphere foreground. Foreground PNGs are 108/162/216/324/432px for mdpi through xxxhdpi; legacy flattened icons are 48/72/96/144/192px. [foreground.svg](android/foreground.svg) is an editable derivation, not an Android VectorDrawable resource. Android uses the supplied density PNGs and XML, not raw SVG.

Android's adaptive layer canvas is 108dp with a central 66dp safe circle. The original 65.72%-width sphere is therefore scaled to 60% of that canvas (64.8dp diameter), preserving its proportions while fitting the conservative safe circle. This padding is specific to Android adaptive layers; do not substitute it for the PWA/iOS artwork. See [Android adaptive-icon guidance](https://developer.android.com/develop/ui/compose/system/icon_design_adaptive).

No custom monochrome themed icon is included; review that separately when implementing themed-icon support. Build and inspect round/squircle launchers and real launcher motion before accepting the native integration. Store listing artwork is a separate deliverable.

## Verification and future acceptance

Generation passed all 19 PNG dimension/alpha checks. Source SHA-256 matches the user file. Opaque exports contain no transparent pixels; Android foregrounds retain transparency. [Mask preview](preview-masks.png) was visually inspected: left to right, original square, illustrative rounded square, circle, and the Android foreground under its conservative safe-circle mask. The last is a stress check rather than a normal launcher screenshot. No sphere clipping was observed.

Native iOS/Android builds, actual installed PWA behavior and physical device acceptance have not been run. Recheck platform requirements against the linked official documentation when 2.0 implementation begins. Task/evidence: [icon task](../../agent/tasks/2026-10-22-companion-v2-icons.md).
