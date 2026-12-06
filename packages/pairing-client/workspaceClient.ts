import * as clientApi from './client';
import type { RemoteDevice } from './client';
import {
  PREVIEW_3D_DC_CHUNK_BYTES,
  PREVIEW_3D_MAX_BYTES,
  PREVIEW_3D_RELAY_CHUNK_BYTES,
  WORKSPACE_LIST_MAX_LIMIT,
  clampListPagination,
  isValidSha256Hex,
  parsePreviewEditPayload,
  validatePreview3DMetadata,
} from './workspace';
import type {
  Preview3DMetadata,
  PreviewEditPayload,
  WorkspaceCommand,
  WorkspaceDownload,
  WorkspaceMediaKind,
  WorkspaceMediaListReply,
  WorkspaceProjectsReply,
  WorkspaceReply,
} from './workspace';

const previews = new Map<string, string>();

function isRelaySignalingRoute(device: RemoteDevice | undefined | null): boolean {
  if (!device || device.service !== 'peer://genie3d-v1') return false;
  const getRoute = (clientApi as { getDeviceRoute?: (deviceId: string) => string }).getDeviceRoute;
  if (typeof getRoute !== 'function') return false;
  return getRoute(device.deviceId) === 'signaling_only';
}

async function sha256Hex(bytes: Uint8Array<ArrayBuffer>): Promise<string> {
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
  return Array.from(digest, value => value.toString(16).padStart(2, '0')).join('');
}

export async function workspaceRequest(device: RemoteDevice, command: WorkspaceCommand, signal?: AbortSignal): Promise<WorkspaceReply> {
  const reply: WorkspaceReply = await clientApi.remoteCommand(device, command as unknown as Record<string, unknown>, false, signal);
  if (reply.workspace?.protocol !== 1 || !Array.isArray(reply.workspace.inputs) || reply.workspace.inputs.length > 100) throw new Error('Desktop workspace protocol is unavailable. Update Genie3D.');
  // Preview bytes are fetched only through authenticated commands, never through desktop HTTP URLs.
  for (const input of reply.workspace.inputs.filter(input => input.preview).sort((left, right) => Number(right.selected) - Number(left.selected)).slice(0, 48)) {
    const key = `${device.desktopPublicKey}:${input.preview}`;
    let data = previews.get(key);
    if (!data) {
      try {
        const chunks: Uint8Array[] = []; let offset = 0, total = 0, mime = '';
        do {
          const part = (await clientApi.remoteCommand(device, { type: 'workspace_asset', asset: input.preview, offset }, false, signal)).asset;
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

export async function downloadWorkspaceFile(
  device: RemoteDevice,
  file: WorkspaceDownload,
  progress?: (percent: number) => void,
  options?: { chunkSize?: number; signal?: AbortSignal },
): Promise<Uint8Array<ArrayBuffer>> {
  if (!Number.isSafeInteger(file.size) || file.size <= 0 || file.size > 33554432 || !isValidSha256Hex(file.sha256)) throw new Error('Invalid desktop download.');
  const relay = isRelaySignalingRoute(device);
  const maxChunk = relay ? PREVIEW_3D_RELAY_CHUNK_BYTES : PREVIEW_3D_DC_CHUNK_BYTES;
  const chunk = options?.chunkSize !== undefined && Number.isFinite(options.chunkSize)
    ? Math.max(1024, Math.min(maxChunk, Math.floor(options.chunkSize)))
    : maxChunk;
  const bytes = new Uint8Array(file.size);
  if (relay) {
    let offset = 0;
    while (offset < file.size) {
      const length = Math.min(chunk, file.size - offset);
      const part = (await clientApi.remoteCommand(device, { type: 'workspace_download', asset: file.id, offset, length }, false, options?.signal)).asset;
      if (!part || part.offset !== offset || part.total !== file.size || typeof part.bytes !== 'string') throw new Error('Invalid result chunk.');
      const binary = atob(part.bytes);
      if (binary.length === 0 || binary.length > length || offset + binary.length > file.size) throw new Error('Incomplete result chunk.');
      bytes.set(Uint8Array.from(binary, char => char.charCodeAt(0)), offset);
      offset += binary.length;
      progress?.(Math.min(100, (offset / file.size) * 100));
    }
  } else {
    for (let offset = 0; offset < file.size; offset += chunk * 4) {
      await Promise.all(Array.from({ length: Math.min(4, Math.ceil((file.size - offset) / chunk)) }, async (_, index) => {
        const start = offset + index * chunk;
        const length = Math.min(chunk, file.size - start);
        const cmd: Record<string, unknown> = options?.chunkSize !== undefined
          ? { type: 'workspace_download', asset: file.id, offset: start, length }
          : { type: 'workspace_download', asset: file.id, offset: start };
        const part = (await clientApi.remoteCommand(device, cmd, false, options?.signal)).asset;
        if (!part || part.offset !== start || part.total !== file.size || typeof part.bytes !== 'string') throw new Error('Invalid result chunk.');
        const binary = atob(part.bytes);
        if (binary.length !== length) throw new Error('Incomplete result chunk.');
        bytes.set(Uint8Array.from(binary, char => char.charCodeAt(0)), start);
      }));
      progress?.(Math.min(100, (offset + chunk * 4) / file.size * 100));
    }
  }
  if (await sha256Hex(bytes) !== file.sha256) throw new Error('Downloaded result checksum did not match.');
  return bytes;
}

export interface Preview3DCacheAdapter {
  get(sha256: string): Promise<Uint8Array<ArrayBuffer> | null | undefined>;
  set(sha256: string, bytes: Uint8Array<ArrayBuffer>, meta: Preview3DMetadata): Promise<void>;
}

export interface FetchPreview3dOptions {
  cache?: Preview3DCacheAdapter;
  signal?: AbortSignal;
  onProgress?: (percent: number) => void;
  chunkSize?: number;
}

export interface Preview3DFetchResult {
  bytes: Uint8Array<ArrayBuffer>;
  fromCache: boolean;
  sha256: string;
}

export async function fetchPreview3d(
  device: RemoteDevice,
  preview: Preview3DMetadata,
  options: FetchPreview3dOptions = {},
): Promise<Preview3DFetchResult> {
  options.signal?.throwIfAborted();
  if (!validatePreview3DMetadata(preview) || preview.size > PREVIEW_3D_MAX_BYTES) {
    throw new Error('Invalid 3D preview metadata.');
  }

  if (options.cache) {
    try {
      const cached = await options.cache.get(preview.sha256);
      if (cached && cached.byteLength === preview.size && await sha256Hex(cached) === preview.sha256) {
        options.onProgress?.(100);
        return { bytes: cached, fromCache: true, sha256: preview.sha256 };
      }
    } catch {
      // Cache read failure or corruption falls through to verified network fetch.
    }
  }

  const relay = isRelaySignalingRoute(device);
  const maxForRoute = relay ? PREVIEW_3D_RELAY_CHUNK_BYTES : PREVIEW_3D_DC_CHUNK_BYTES;
  const chunkSize = options.chunkSize !== undefined && Number.isFinite(options.chunkSize)
    ? Math.max(1024, Math.min(maxForRoute, Math.floor(options.chunkSize)))
    : maxForRoute;
  const bytes = new Uint8Array(preview.size);

  if (relay) {
    let offset = 0;
    while (offset < preview.size) {
      options.signal?.throwIfAborted();
      const length = Math.min(chunkSize, preview.size - offset);
      const reply = await clientApi.remoteCommand(
        device,
        { type: 'workspace_preview_3d', id: preview.id, sha256: preview.sha256, format: preview.format, offset, length },
        false,
        options.signal,
      );
      const part = reply?.asset;
      if (!part || part.offset !== offset || part.total !== preview.size || !['model/gltf-binary', 'application/x-genie-octa-atlas'].includes(part.mime) || typeof part.bytes !== 'string') {
        throw new Error('Invalid 3D preview chunk.');
      }
      if (part.sha256 !== undefined && part.sha256 !== preview.sha256) {
        throw new Error('3D preview revision mismatch.');
      }
      const binary = atob(part.bytes);
      if (binary.length === 0 || binary.length > length || offset + binary.length > preview.size) {
        throw new Error('Incomplete 3D preview chunk.');
      }
      bytes.set(Uint8Array.from(binary, char => char.charCodeAt(0)), offset);
      offset += binary.length;
      options.onProgress?.(Math.min(99, (offset / preview.size) * 100));
    }
  } else {
    for (let offset = 0; offset < preview.size; offset += chunkSize * 4) {
      options.signal?.throwIfAborted();
      const batchCount = Math.min(4, Math.ceil((preview.size - offset) / chunkSize));
      await Promise.all(Array.from({ length: batchCount }, async (_, index) => {
        const start = offset + index * chunkSize;
        const length = Math.min(chunkSize, preview.size - start);
        const reply = await clientApi.remoteCommand(
          device,
          { type: 'workspace_preview_3d', id: preview.id, sha256: preview.sha256, format: preview.format, offset: start, length },
          false,
          options.signal,
        );
        const part = reply?.asset;
        if (!part || part.offset !== start || part.total !== preview.size || !['model/gltf-binary', 'application/x-genie-octa-atlas'].includes(part.mime) || typeof part.bytes !== 'string') {
          throw new Error('Invalid 3D preview chunk.');
        }
        if (part.sha256 !== undefined && part.sha256 !== preview.sha256) {
          throw new Error('3D preview revision mismatch.');
        }
        const binary = atob(part.bytes);
        if (binary.length !== length) {
          throw new Error('Incomplete 3D preview chunk.');
        }
        bytes.set(Uint8Array.from(binary, char => char.charCodeAt(0)), start);
      }));
      options.onProgress?.(Math.min(99, ((offset + batchCount * chunkSize) / preview.size) * 100));
    }
  }

  if (await sha256Hex(bytes) !== preview.sha256) {
    throw new Error('3D preview checksum did not match.');
  }
  if (options.cache) {
    try {
      await options.cache.set(preview.sha256, bytes, preview);
    } catch {
      // Cache persistence is best-effort after checksum verification.
    }
  }
  options.onProgress?.(100);
  return { bytes, fromCache: false, sha256: preview.sha256 };
}

export async function sendPreviewEdit(
  device: RemoteDevice,
  params: {
    revision: string;
    selectedIds: string[];
    edit: PreviewEditPayload | string;
    operationId?: string;
    signal?: AbortSignal;
  },
): Promise<WorkspaceReply> {
  const parsed = parsePreviewEditPayload(params.edit);
  return workspaceRequest(
    device,
    {
      type: 'workspace_action',
      action: 'preview_edit',
      value: JSON.stringify(parsed),
      revision: params.revision,
      operationId: params.operationId || crypto.randomUUID(),
      selectedIds: params.selectedIds,
    },
    params.signal,
  );
}

export async function fetchWorkspaceProjects(
  device: RemoteDevice,
  params: { offset?: number; limit?: number; query?: string; signal?: AbortSignal } = {},
): Promise<WorkspaceProjectsReply> {
  const { offset, limit } = clampListPagination(params.offset, params.limit);
  const reply = await clientApi.remoteCommand(
    device,
    {
      type: 'workspace_projects',
      offset,
      limit,
      ...(params.query ? { query: params.query.slice(0, 128) } : {}),
    },
    false,
    params.signal,
  );
  if (!reply || !Array.isArray(reply.projects) || reply.projects.length > WORKSPACE_LIST_MAX_LIMIT) {
    throw new Error('Invalid desktop projects response.');
  }
  return {
    projects: reply.projects,
    total: typeof reply.total === 'number' && Number.isFinite(reply.total) ? reply.total : reply.projects.length,
    offset: typeof reply.offset === 'number' && Number.isFinite(reply.offset) ? reply.offset : offset,
    limit: typeof reply.limit === 'number' && Number.isFinite(reply.limit) ? reply.limit : limit,
    hasMore: Boolean(reply.hasMore),
  };
}

export async function openWorkspaceProject(
  device: RemoteDevice,
  params: { projectId: string; revision?: string; operationId?: string; selectedIds?: string[]; signal?: AbortSignal },
): Promise<WorkspaceReply> {
  if (typeof params.projectId !== 'string' || !params.projectId.trim()) {
    throw new Error('A project ID is required.');
  }
  return workspaceRequest(
    device,
    {
      type: 'workspace_open_project',
      projectId: params.projectId,
      revision: params.revision,
      operationId: params.operationId || crypto.randomUUID(),
      selectedIds: params.selectedIds,
    },
    params.signal,
  );
}

export async function createWorkspaceProject(
  device: RemoteDevice,
  params: { name?: string; mode?: string; revision?: string; operationId?: string; selectedIds?: string[]; signal?: AbortSignal } = {},
): Promise<WorkspaceReply> {
  return workspaceRequest(
    device,
    {
      type: 'workspace_new_project',
      ...(params.name ? { name: params.name.slice(0, 128) } : {}),
      ...(params.mode ? { mode: params.mode } : {}),
      revision: params.revision,
      operationId: params.operationId || crypto.randomUUID(),
      selectedIds: params.selectedIds,
    },
    params.signal,
  );
}

export async function fetchWorkspaceMediaList(
  device: RemoteDevice,
  params: { offset?: number; limit?: number; kind?: 'all' | WorkspaceMediaKind; query?: string; signal?: AbortSignal } = {},
): Promise<WorkspaceMediaListReply> {
  const { offset, limit } = clampListPagination(params.offset, params.limit);
  const reply = await clientApi.remoteCommand(
    device,
    {
      type: 'workspace_media_list',
      offset,
      limit,
      ...(params.kind ? { kind: params.kind } : {}),
      ...(params.query ? { query: params.query.slice(0, 128) } : {}),
    },
    false,
    params.signal,
  );
  if (!reply || !Array.isArray(reply.items) || reply.items.length > WORKSPACE_LIST_MAX_LIMIT) {
    throw new Error('Invalid desktop media response.');
  }
  return {
    items: reply.items,
    total: typeof reply.total === 'number' && Number.isFinite(reply.total) ? reply.total : reply.items.length,
    offset: typeof reply.offset === 'number' && Number.isFinite(reply.offset) ? reply.offset : offset,
    limit: typeof reply.limit === 'number' && Number.isFinite(reply.limit) ? reply.limit : limit,
    hasMore: Boolean(reply.hasMore),
  };
}
