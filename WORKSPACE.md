# Companion workspace protocol (v1)

Home is the desktop workspace, not the upload queue. The desktop owns accepted state. PWA, SwiftUI and Compose use the same workspace_get, workspace_edit, workspace_action and bounded workspace_asset contract in packages/pairing-client/workspace.ts. Generation invokes current desktop component handlers and settings; received photos require explicit staging. Never restore the old received-photo generation shortcut.

Every mutation includes desktop revision, unique operationId and (for actions) ordered selectedIds. Conflicts require review; never silently resubmit. The desktop reserves before awaiting and caches operation results, including ambiguous errors. Reconnection fetches authoritative state. A lost phone connection never means a desktop job failed. Percentages come from backend events; no simulated ETA.

Workspace and current-client upload commands require direct HTTPS or WebRTC, never encrypted discovery RPC. Existing discovery uses public Nostr endpoints and STUN: infrastructure dependencies, distinct from application-data traffic. Static Pages distributes UI only. No new service, account, relay, VPN or router dependency.

UI parity: Home connection → project/mode/stage → prompt/ordered inputs → capture/import → settings → current job/next actions. Transfers retains activity. SwiftUI NavigationStack/List/sheets and system TabView; Compose Material controls; PWA extends existing tokens/cards/buttons. Mask strokes reuse desktop canvas/history. Result/export actions come from desktop capability/state. Export saved on desktop and desktop slicer launch are distinct; neither means physical printing. Large meshes are not automatically transferred.

Verify real desktop staging/ack/conflict, text/image/batch stages, reconnect, actual jobs, exact transfers, results and exports on all clients. Builds do not prove device/cellular acceptance. Unsigned iOS artifacts require signing/provisioning. See root task2026-10-25-companion-authoritative-workspace for evidence and remaining gaps.
