# Companion workspace protocol (v1)

Home is the desktop workspace, not the upload queue. The desktop owns accepted state. PWA, SwiftUI and Compose use the same workspace_get, workspace_edit, workspace_action and bounded workspace_asset contract in packages/pairing-client/workspace.ts. Generation invokes current desktop component handlers and settings; received photos require explicit staging. Never restore the old received-photo generation shortcut.

Every mutation includes desktop revision, unique operationId and (for actions) ordered selectedIds. Conflicts require review; never silently resubmit. The desktop reserves before awaiting and caches operation results, including ambiguous errors. Reconnection fetches authoritative state. A lost phone connection never means a desktop job failed. Percentages come from backend events; no simulated ETA.

Workspace and current-client upload commands require direct HTTPS or WebRTC, never encrypted discovery RPC. Existing discovery uses public Nostr endpoints and STUN: infrastructure dependencies, distinct from application-data traffic. Static Pages distributes UI only. No new service, account, relay, VPN or router dependency.

UI parity: Home connection → project/mode/stage → prompt/ordered inputs → capture/import → settings → current job/next actions. Transfers retains activity. SwiftUI NavigationStack/List/sheets and system TabView; Compose Material controls; PWA extends existing tokens/cards/buttons. Mask strokes reuse desktop canvas/history. Result/export actions come from desktop capability/state. Export saved on desktop and desktop slicer launch are distinct; neither means physical printing. Large meshes are not automatically transferred.

Verify real desktop staging/ack/conflict, text/image/batch stages, reconnect, actual jobs, exact transfers, results and exports on all clients. Builds do not prove device/cellular acceptance. Unsigned iOS artifacts require signing/provisioning. See root task2026-10-25-companion-authoritative-workspace for evidence and remaining gaps.


## Implemented behavior and limits (25 October)
- Desktop stage owners publish real DropZone, SegmentView, MultiImageInput, BatchReviewWorkspace and result state. Active-stage arbitration prevents a background component replacing an open batch review. Hidden batch changes invalidate the revision too.
- Long actions acknowledge admission without blocking the transport queue. The current workspace/job reflects progress and outcome; acceptance is never completion. Unknown generation submission blocks another start until explicit desktop review/reset.
- Image proposal rerolls, masks, essential geometry settings and implemented Advanced PBR / Semantic Materials / CADFit flags reuse desktop handlers. Batch keeps individual jobs, pagination, inclusion, real progress and cancel/resume/retry. Multi-view review remains distinct; manual subject reselection for multi-view/batch stays on desktop.
- Result versions preserve the live viewer before changing selection. Desktop exports use existing actual exporters; slicer launch requires a matching confirmed export of the current mesh/revision. GLB phone downloads are explicit, limited to32MiB, expire after5minutes, and verify the entire SHA256 before handing bytes to browser/native save UI. No automatic mesh transfer, fabricated save success, physical-print action or guessed ETA.
- Native and web transfer controls share one pause gate. Pause/cancel stop between chunks; final delivery verification is protected. Cancel all preserves delivered/committing files. PNG/JPEG/WebP imports preserve original bytes; unsupported picker formats retain the existing JPEG conversion fallback.
- Current-client heartbeat, workspace, uploads and downloads require direct transport. Historical encrypted relay RPC remains in compatibility source; never use it as a fallback for these workflows. Nostr discovery and STUN are existing connection-setup dependencies, so this is not a zero-infrastructure claim.

Outstanding acceptance: physical iOS/Android save pickers and transfer controls, real desktop text/image/batch generation and post-processing/export with phones, multi-device/cellular interruption/recovery, native visual comparison, signed/installable iOS distribution. Desktop has no independent remote XYZ-sizing/mesh-inspection editor; current supported export units/repair/auto-level and regeneration options are exposed instead. Do not advertise those missing tools or mark device acceptance complete from builds or fixtures.



## Test distribution / workspace hierarchy (26 October)
The stable Pages root remains the previous transfer release; `/workspace-preview/` contains the authoritative-workspace preview. Public native test downloads are release assets at https://github.com/mrgrumpypug/Genie3D-Companion-Pages/releases/tag/companion-workspace-927fccd . Never give private Actions URLs as public install links. APK is debug-signed; IPA is unsigned and requires signing/provisioning. Preserve artifact hashes and source commit in release notes.

PWA Home now emphasizes Workspace, project/mode/stage, Desktop omnibox/input capture, essential model/settings, and the real next action. Connected pairing details collapse below the workspace; onboarding/errors remain discoverable. Existing navigation/native capabilities remain unchanged. No concept fixture data/progress or unsupported mode switching is shipped.


## Native workspace UX correction (26 October)
One app supports iOS17 and newer. CI selects an installed stable Xcode26.x/SDK26; native SwiftUI TabView supplies the system glass appearance on iOS26 and the native older appearance on older supported OS. Do not reintroduce Xcode15.4 or draw an imitation glass tab bar. UITests exercise the five actual native tabs and export screenshot attachments on both available current and older simulator runtimes; coverage metadata must identify missing runtimes explicitly. These unpaired navigation tests are not physical/P2P qualification.

All clients: Workspace, Capture, Projects, Activity, Settings. Workspace prioritizes compact project/status, omnibox, ordered thumbnail strip, received-but-unstaged intake tray, model/settings, actual stage action. Save-prompt appears only for local drafts; action submission is blocked until acknowledged. Capture/import stays in the Input stage (and dedicated Capture tab). Result gets a larger desktop-supplied preview; heavy processing and exports stay on desktop. Activity reports the authoritative job and existing transfer controls. Native SwiftUI and Compose components are retained; PWA uses existing web styles and semantics, not actual SwiftUI rendering.

Compatible existing protocol extensions: received inputs include opaque bounded preview references; Input actions may include `remove:<inputId>`; optional `batch_mode` field delegates existing desktop batch callbacks; editable model options come from the existing ModelPicker's installed/supported legacy choices. Default current desktop model display remains read-only where desktop has no chooser. No duplicate model catalogue or generation path. Update desktop bindings before testing these capabilities.

Remaining acceptance: paired physical iOS/Android workflow and cellular interruptions, real backend generation/result/export/slicer and on-device accessibility/keyboard/reduced-motion/transparency checks. Independent XYZ editor, mesh inspector and manual multi-view/batch subject reselection remain outside the current remote contract. Signing/PAL distribution is not provided by an unsigned IPA.

## Compact composer and native build identification (26 October)
- Input stage uses desktop-scale 72-point/pixel thumbnails within the composer, alongside the prompt and capture/next-action controls. Received photos remain separate until desktop staging; existing workspace revisions and action guards remain authoritative.
- iOS uses the system TabView, iOS 17 minimum and a 26 SDK build; Settings reads the actual bundle version and build number. The published 2026102601 test IPA is unsigned. The populated screenshot uses a debug-only synthetic workspace, not a live paired session. Test iOS 27 glass interaction and real paired workflows on a physical device; screenshots do not establish animation quality.
- Keep SwiftUI, Compose and PWA input-stage layouts coordinated. Only expose actions present in desktop workspace state; desktop currently reports the staged DropZone inputs as selected and does not expose its transient thumbnail selection as a remote action.

## iOS Companion alpha

The alpha uses the sidebar for navigation. Add Input imports existing photos or files into the workspace. The camera viewfinder and scan configuration are removed from the alpha UI. The camera permission is used by the pairing QR reader.

Upload to Library in the sidebar uses the verified transfer queue with a dedicated Library destination. The desktop saves these images as mobile-sourced media without staging them. The updated desktop Library offers All and Mobile. The alpha requires the updated desktop for Library uploads.

Reconnect verification is enabled by default for saved desktop pairings. A 15-minute background or connection expiry requires Face ID, Touch ID, or device passcode before reconnecting. The red opt-out requires one device verification and applies to subsequent sessions. Settings can re-enable verification.

## Web and Android alpha

The PWA follows the iOS sidebar, Add Input, Options and Activity layouts. Its photo and file options use the browser picker. Browsers with a PRF-capable platform passkey can encrypt the saved pairing and verify a reconnect. An encrypted pairing also requires verification when the page is reloaded because the previous page's key is gone.

Android uses Material 3 Expressive, a compact modal drawer and a permanent drawer on tablets. Its reconnect prompt uses Android device credentials or strong biometrics. Photos from Upload to Library use the same verified transfer destination as iOS and the PWA.
