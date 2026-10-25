import { remoteCommand } from './client';
import type { RemoteDevice } from './client';
import type { WorkspaceCommand, WorkspaceReply } from './workspace';
const previews = new Map<string, string>();
export async function workspaceRequest(device: RemoteDevice, command: WorkspaceCommand): Promise<WorkspaceReply> {
  const reply: WorkspaceReply = await remoteCommand(device, command as unknown as Record<string, unknown>);
  if (reply.workspace?.protocol !== 1 || !Array.isArray(reply.workspace.inputs) || reply.workspace.inputs.length > 100) throw new Error('Desktop workspace protocol is unavailable. Update Genie3D.');
  // Preview bytes are fetched only through authenticated direct commands, never through desktop HTTP URLs.
  for (const input of reply.workspace.inputs.filter(input => input.preview).sort((left, right) => Number(right.selected) - Number(left.selected)).slice(0, 48)) {
    const key = `${device.desktopPublicKey}:${input.preview}`;
    let data = previews.get(key);
    if (!data) {
      try {
        const chunks: Uint8Array[] = []; let offset = 0, total = 0, mime = '';
        do {
          const part = (await remoteCommand(device, { type: 'workspace_asset', asset: input.preview, offset })).asset;
          if (!part || part.offset !== offset || !Number.isSafeInteger(part.total) || part.total <= 0 || part.total > 262144 || (total && total !== part.total) || !['image/webp', 'image/png', 'image/jpeg'].includes(part.mime)) throw new Error('Invalid desktop preview.');
          const binary = atob(part.bytes); const bytes = Uint8Array.from(binary, char => char.charCodeAt(0));
          if (!bytes.length || bytes.length > 12288) throw new Error('Invalid preview chunk.');
          chunks.push(bytes); offset += bytes.length; total = part.total; mime = part.mime;
          if (offset > total) throw new Error('Invalid preview length.');
        } while (offset < total);
        let binary = ''; for (const chunk of chunks) for (const byte of chunk) binary += String.fromCharCode(byte);
        data = `data:${mime};base64,${btoa(binary)}`;
        previews.set(key, data); if (previews.size > 64) previews.delete(previews.keys().next().value!);
      } catch { continue; } // The workspace stays usable when a preview expired; no placeholder success.
    }
    input.previewData = data;
  }
  return reply;
}

export async function downloadWorkspaceFile(device: RemoteDevice, file: import('./workspace').WorkspaceDownload, progress?: (percent: number) => void): Promise<Uint8Array<ArrayBuffer>> {
  if (!Number.isSafeInteger(file.size) || file.size <= 0 || file.size > 33554432 || !/^[a-f0-9]{64}$/.test(file.sha256)) throw new Error('Invalid desktop download.');
  const bytes = new Uint8Array(file.size), chunk = 24576;
  for (let offset = 0; offset < file.size; offset += chunk * 4) {
    await Promise.all(Array.from({ length: Math.min(4, Math.ceil((file.size - offset) / chunk)) }, async (_, index) => {
      const start = offset + index * chunk;
      const part = (await remoteCommand(device, { type: 'workspace_download', asset: file.id, offset: start })).asset;
      if (!part || part.offset !== start || part.total !== file.size || typeof part.bytes !== 'string') throw new Error('Invalid result chunk.');
      const binary = atob(part.bytes);
      if (binary.length !== Math.min(chunk, file.size - start)) throw new Error('Incomplete result chunk.');
      bytes.set(Uint8Array.from(binary, char => char.charCodeAt(0)), start);
    }));
    progress?.(Math.min(100, (offset + chunk * 4) / file.size * 100));
  }
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
  if (Array.from(digest, value => value.toString(16).padStart(2, '0')).join('') !== file.sha256) throw new Error('Downloaded result checksum did not match.');
  return bytes;
}
