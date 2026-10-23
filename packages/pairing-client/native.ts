// Bundled into the existing native apps. No hosted JavaScript or separate VPN app.
import { requestPairing, remoteCommand, uploadRemote, closePeerSession, fromBase64 } from './client';
import type { RemoteDevice } from './client';
const host = globalThis as typeof globalThis & {
  webkit?: { messageHandlers?: { geniePeer?: { postMessage: (value: unknown) => void } } };
  GenieNative?: { result: (text: string) => void };
  geniePeer?: unknown;
};
let active: RemoteDevice | null = null;
function emit(value: unknown): void {
  host.webkit?.messageHandlers?.geniePeer?.postMessage(value);
  host.GenieNative?.result(JSON.stringify(value));
}
async function execute(input: string | { action: string; record?: RemoteDevice; code?: string; command?: Record<string, unknown>; bytes?: string; name?: string }): Promise<unknown> {
  const request = typeof input === 'string' ? JSON.parse(input) : input;
  if (request.action === 'pair') {
    const record = await requestPairing('', request.code || '', 'Genie3D Companion', number => emit({ type: 'sas', number }));
    active = record;
    return record;
  }
  if (request.action === 'forget') { if (active) closePeerSession(active.deviceId); active = null; return {}; }
  if (!request.record || !request.record.service.startsWith('direct:https://')) throw new Error('Pair this phone again.');
  if (active && active.deviceId !== request.record.deviceId) closePeerSession(active.deviceId);
  active = request.record;
  if (request.action === 'command') return remoteCommand(active!, request.command || {});
  if (request.action === 'upload') {
    if (typeof request.bytes !== 'string' || request.bytes.length > 44739244) throw new Error('Photo exceeds 32 MiB.');
    return uploadRemote(active!, new File([fromBase64(request.bytes)], request.name || 'photo.jpg', { type: 'image/jpeg' }));
  }
  throw new Error('Unknown peer operation.');
}
host.geniePeer = {
  execute,
  invoke(input: string) {
    const request = JSON.parse(input);
    void execute(request).then(result => emit({ id: request.id, result })).catch(error => emit({ id: request.id, error: String(error.message || error) }));
  },
};
emit({ type: 'ready' });
