import { TransferControl } from './transferControl';
import { workspaceRequest, downloadWorkspaceFile, fetchPreview3d } from './workspaceClient';
import type { Preview3DMetadata, WorkspaceCommand } from './workspace';
// Bundled into the existing native apps. No hosted JavaScript or separate VPN app.
import { toBase64, requestPairing, remoteCommand, uploadRemote, closePeerSession, fromBase64, onPushEvent } from './client';
import { PEER_SERVICE } from './peerDiscovery';
import type { RemoteDevice, UploadImageMetadata, UploadMode, UploadOptions } from './client';
import type { KnownDirectComputer } from './directProtocol';
const host = globalThis as typeof globalThis & {
  webkit?: { messageHandlers?: { geniePeer?: { postMessage: (value: unknown) => void } } };
  GenieNative?: { result: (text: string) => void };
  geniePeer?: unknown;
  genieNativeHttps?: (url: string, pin: string, body: unknown, signal?: AbortSignal) => Promise<unknown>;
};
const committingUploads = new Map<string, number>();
const uploads = new Map<string, { control: TransferControl; committing: boolean }>();
let active: RemoteDevice | null = null;
let remembered: KnownDirectComputer | undefined;
onPushEvent((deviceId, topic, data) => {
  emit({ type: 'push', deviceId, topic, data });
});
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
async function execute(input: string | {
  action: string;
  record?: RemoteDevice;
  known?: KnownDirectComputer;
  code?: string;
  command?: Record<string, unknown>;
  bytes?: string;
  name?: string;
  download?: import('./workspace').WorkspaceDownload;
  preview?: Preview3DMetadata;
  uploadId?: string;
  destination?: 'library';
  control?: string;
  uploadMode?: UploadMode;
  originalWidth?: number;
  originalHeight?: number;
  originalBytes?: number;
  encodedWidth?: number;
  encodedHeight?: number;
  encodedBytes?: number;
  exifBaked?: boolean;
  metadata?: UploadImageMetadata;
}): Promise<unknown> {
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
  if (request.action === 'forget' || request.action === 'lock') { for (const entry of uploads.values()) entry.control.cancel(); uploads.clear(); if (active) closePeerSession(active.deviceId); active = null; return {}; }
  if (!request.record || (!request.record.service.startsWith('direct:https://') && request.record.service !== PEER_SERVICE)) throw new Error('Pair this phone again.');
  if (active && active.deviceId !== request.record.deviceId) closePeerSession(active.deviceId);
  active = request.record;
  if (active.service.startsWith('direct:https://')) {
    remembered = { service: active.service, desktopPublicKey: active.desktopPublicKey, ...(active.tlsPin ? { tlsPin: active.tlsPin } : {}) };
  }
  if (request.action === 'upload_control') {
    const id = request.uploadId;
    if (!id || !/^[a-zA-Z0-9-]{1,80}$/.test(id) || !['pause', 'resume', 'cancel'].includes(request.control || '')) throw new Error('Invalid transfer control.');
    const key = `${active!.deviceId}:${id}`;
    for (const [old, expiry] of committingUploads) if (expiry < Date.now()) committingUploads.delete(old);
    let entry = uploads.get(key);
    if (!entry && committingUploads.has(key)) return { applied: false };
    if (!entry) { if (uploads.size >= 32) throw new Error('Transfer controls are busy.'); entry = { control: new TransferControl(), committing: false }; uploads.set(key, entry); }
    if (entry.committing) return { applied: false };
    if (request.control === 'pause') entry.control.pause();
    if (request.control === 'resume') entry.control.resume();
    if (request.control === 'cancel') entry.control.cancel();
    return { applied: true };
  }
  if (request.action === 'download' && request.download) return { bytes: toBase64(await downloadWorkspaceFile(active!, request.download)), name: request.download.name };
  if (request.action === 'preview3d' && request.preview) {
    const res = await fetchPreview3d(active!, request.preview);
    if (res.bytes.byteLength > 600_000 && host.webkit?.messageHandlers?.geniePeer) {
      const streamId = crypto.randomUUID();
      const step = 131_072;
      for (let off = 0; off < res.bytes.byteLength; off += step) {
        const slice = res.bytes.subarray(off, Math.min(res.bytes.byteLength, off + step));
        emit({ type: 'preview_chunk', streamId, offset: off, total: res.bytes.byteLength, bytes: toBase64(slice) });
      }
      return { streamId, total: res.bytes.byteLength, sha256: request.preview.sha256 };
    }
    return { bytes: toBase64(res.bytes), sha256: request.preview.sha256 };
  }
  if (request.action === 'workspace') return workspaceRequest(active!, (request.command || { type: 'workspace_get' }) as unknown as WorkspaceCommand);
  if (request.action === 'command') return remoteCommand(active!, request.command || {});
  if (request.action === 'upload') {
    if (typeof request.bytes !== 'string' || request.bytes.length > 44739244) throw new Error('Photo exceeds 32 MiB.');
    const bytes = fromBase64(request.bytes);
    const mime = bytes[0] === 0x89 && bytes[1] === 0x50 ? 'image/png' : bytes[0] === 0xff && bytes[1] === 0xd8 ? 'image/jpeg' : bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[8] === 0x57 && bytes[9] === 0x45 ? 'image/webp' : '';
    if (!mime) throw new Error('Use PNG, JPEG or WebP images.');
    const id = request.uploadId || crypto.randomUUID(), key = `${active!.deviceId}:${id}`;
    if (!uploads.has(key) && uploads.size >= 32) throw new Error('Transfer queue is busy.');
    const entry = uploads.get(key) || { control: new TransferControl(), committing: false }; uploads.set(key, entry);
    try {
      const meta: UploadImageMetadata = { ...(request.metadata || {}) };
      if (request.uploadMode !== undefined) meta.uploadMode = request.uploadMode;
      if (request.originalWidth !== undefined) meta.originalWidth = request.originalWidth;
      if (request.originalHeight !== undefined) meta.originalHeight = request.originalHeight;
      if (request.originalBytes !== undefined) meta.originalBytes = request.originalBytes;
      if (request.encodedWidth !== undefined) meta.encodedWidth = request.encodedWidth;
      if (request.encodedHeight !== undefined) meta.encodedHeight = request.encodedHeight;
      if (request.encodedBytes !== undefined) meta.encodedBytes = request.encodedBytes;
      if (request.exifBaked !== undefined) meta.exifBaked = request.exifBaked;
      const uploadOptions: UploadOptions & { transferId?: string } = {
        transferId: id,
        destination: request.destination,
        signal: entry.control.signal,
        waitUntilReady: () => entry.control.waitUntilReady(),
        onCommit: () => { entry.committing = true; committingUploads.set(key, Date.now() + 300000); if (committingUploads.size > 256) committingUploads.delete(committingUploads.keys().next().value!); emit({ type: 'upload', uploadId: id, state: 'importing', progress: 100 }); },
        ...meta,
      };
      return await uploadRemote(active!, new File([bytes], request.name || 'photo.jpg', { type: mime }), progress => emit({ type: 'upload', uploadId: id, state: 'uploading', progress }), uploadOptions);
    } finally { uploads.delete(key); }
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
