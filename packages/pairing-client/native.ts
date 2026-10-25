import { workspaceRequest, downloadWorkspaceFile } from './workspaceClient';
import type { WorkspaceCommand } from './workspace';
// Bundled into the existing native apps. No hosted JavaScript or separate VPN app.
import { toBase64, requestPairing, remoteCommand, uploadRemote, closePeerSession, fromBase64 } from './client';
import { PEER_SERVICE } from './peerDiscovery';
import type { RemoteDevice } from './client';
import type { KnownDirectComputer } from './directProtocol';
const host = globalThis as typeof globalThis & {
  webkit?: { messageHandlers?: { geniePeer?: { postMessage: (value: unknown) => void } } };
  GenieNative?: { result: (text: string) => void };
  geniePeer?: unknown;
  genieNativeHttps?: (url: string, pin: string, body: unknown, signal?: AbortSignal) => Promise<unknown>;
};
let active: RemoteDevice | null = null;
let remembered: KnownDirectComputer | undefined;
function emit(value: unknown): void {
  host.webkit?.messageHandlers?.geniePeer?.postMessage(value);
  host.GenieNative?.result(JSON.stringify(value));
}
const httpsPending = new Map<string, { resolve: (value: unknown) => void; reject: (error: Error) => void; dispose: () => void }>();
host.genieNativeHttps = (url, pin, body, signal) => new Promise((resolve, reject) => {
  if (httpsPending.size >= 16) return reject(new Error('Connection busy. Retry shortly.'));
  const id = crypto.randomUUID();
  const cancel = () => { const request = httpsPending.get(id); if (!request) return; httpsPending.delete(id); request.dispose(); emit({ type: 'https_cancel', id }); reject(new Error('Connection request cancelled.')); };
  const timer = setTimeout(cancel, 45000);
  httpsPending.set(id, { resolve, reject, dispose: () => { clearTimeout(timer); signal?.removeEventListener('abort', cancel); } });
  signal?.addEventListener('abort', cancel, { once: true });
  if (signal?.aborted) { cancel(); return; }
  emit({ type: 'https', id, url, pin, body });
});
async function execute(input: string | { action: string; record?: RemoteDevice; known?: KnownDirectComputer; code?: string; command?: Record<string, unknown>; bytes?: string; name?: string; download?: import('./workspace').WorkspaceDownload }): Promise<unknown> {
  const request = typeof input === 'string' ? JSON.parse(input) : input;
  if (request.action === 'pair') {
    const known = request.known || remembered || (active ? { service: active.service, desktopPublicKey: active.desktopPublicKey, tlsPin: active.tlsPin } : undefined);
    const code = request.code || '';
    const isDirect = code.includes('address=') || /^https:\/\/\S+\s+/i.test(code.trim()) || Boolean(known?.service?.startsWith('direct:https://'));
    const record = await requestPairing(isDirect ? '' : PEER_SERVICE, code, 'Genie3D Companion', number => emit({ type: 'sas', number }), undefined, known);
    active = record;
    if (record.service.startsWith('direct:https://')) {
      remembered = { service: record.service, desktopPublicKey: record.desktopPublicKey, ...(record.tlsPin ? { tlsPin: record.tlsPin } : {}) };
    }
    return record;
  }
  if (request.action === 'forget') { if (active) closePeerSession(active.deviceId); active = null; return {}; }
  if (!request.record || (!request.record.service.startsWith('direct:https://') && request.record.service !== PEER_SERVICE)) throw new Error('Pair this phone again.');
  if (active && active.deviceId !== request.record.deviceId) closePeerSession(active.deviceId);
  active = request.record;
  if (active.service.startsWith('direct:https://')) {
    remembered = { service: active.service, desktopPublicKey: active.desktopPublicKey, ...(active.tlsPin ? { tlsPin: active.tlsPin } : {}) };
  }
  if (request.action === 'download' && request.download) return { bytes: toBase64(await downloadWorkspaceFile(active!, request.download)), name: request.download.name };
  if (request.action === 'workspace') return workspaceRequest(active!, (request.command || { type: 'workspace_get' }) as unknown as WorkspaceCommand);
  if (request.action === 'command') return remoteCommand(active!, request.command || {});
  if (request.action === 'upload') {
    if (typeof request.bytes !== 'string' || request.bytes.length > 44739244) throw new Error('Photo exceeds 32 MiB.');
    const bytes = fromBase64(request.bytes);
    const mime = bytes[0] === 0x89 && bytes[1] === 0x50 ? 'image/png' : bytes[0] === 0xff && bytes[1] === 0xd8 ? 'image/jpeg' : bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[8] === 0x57 && bytes[9] === 0x45 ? 'image/webp' : '';
    if (!mime) throw new Error('Use PNG, JPEG or WebP images.');
    return uploadRemote(active!, new File([bytes], request.name || 'photo.jpg', { type: mime }), undefined, { directOnly: true });
  }
  throw new Error('Unknown peer operation.');
}
host.geniePeer = {
  resolveHttps(id: string, result: unknown, error?: string) {
    const request = httpsPending.get(id); if (!request) return;
    httpsPending.delete(id); request.dispose();
    if (error) request.reject(new Error(error)); else request.resolve(result);
  },
  execute,
  invoke(input: string) {
    const request = JSON.parse(input);
    void execute(request).then(result => emit({ id: request.id, result })).catch(error => emit({ id: request.id, error: String(error.message || error) }));
  },
};
emit({ type: 'ready' });
