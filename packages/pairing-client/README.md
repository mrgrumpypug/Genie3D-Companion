# Shared pairing client v2

`client.ts` is used by the PWA. Its exact mirror is maintained in the desktop repository at `genie3d-app/src/features/phone/remoteClient.ts`; the root integration test checks equality. Desktop builds do not depend on the ignored nested Companion checkout.

Wire contract and hosting: [pairing service](../../services/rendezvous/README.md). Public-code entry requests a pending pairing, compares the six-digit number, and waits for explicit desktop approval. iOS/Android implement the same P-256/HKDF/AES-GCM framing with native crypto APIs.

Use Node 24+ in the development workspace containing both repositories:

```powershell
node --test genie3d-app/tests/remote-pairing.test.mjs Genie3D-Companion/services/rendezvous/test/pairing.test.mjs
```

Run the command from the desktop repository root, not this directory. It exercises the actual desktop receiver, service and mobile client, plus bounds, timestamps, key/message/direction tampering, durable replay rejection, restart, revocation and mirror equality. The local HTTP test sink substitutes native intake; native image validation has separate Rust tests. Physical public-network and native-mobile acceptance are separate.
