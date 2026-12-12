import {
  workspaceRequest,
  downloadWorkspaceFile,
  fetchPreview3d as fetchPreview3dClient,
  sendPreviewEdit as sendPreviewEditClient,
  fetchWorkspaceProjects as fetchWorkspaceProjectsClient,
  openWorkspaceProject as openWorkspaceProjectClient,
  createWorkspaceProject as createWorkspaceProjectClient,
  fetchWorkspaceMediaList as fetchWorkspaceMediaListClient,
} from '../../../../packages/pairing-client/workspaceClient';
import type {
  FetchPreview3dOptions,
  Preview3DFetchResult,
} from '../../../../packages/pairing-client/workspaceClient';
import type {
  Preview3DMetadata,
  PreviewEditPayload,
  WorkspaceCommand,
  WorkspaceDownload,
  WorkspaceMediaKind,
  WorkspaceMediaListReply,
  WorkspaceProjectsReply,
  WorkspaceReply,
} from '../../../../packages/pairing-client/workspace';
import { PairedDeviceRecord, ProjectInfo } from '../types';
import { uploadRemote as legacyUpload, remoteCommand as legacyCommand, getDeviceRoute } from '../../../../packages/pairing-client/client';
import { PEER_SERVICE } from '../../../../packages/pairing-client/peerDiscovery';
import type { UploadOptions } from '../../../../packages/pairing-client/client';
import { preview3dCache } from './preview3dCache';

// Admit the peer protocol used by pairing as well as explicit direct HTTPS records.
// Arbitrary old broker records remain stored without silently reconnecting to them.
const supportedRemote = (service: string) => service === PEER_SERVICE || service.startsWith('direct:https://');
const remoteCommand: typeof legacyCommand = async (device, ...args) => {
  if (!supportedRemote(device.service)) throw new Error('This saved connection is unsupported. Pair with the computer again.');
  return legacyCommand(device, ...args);
};
const uploadRemote: typeof legacyUpload = async (device, ...args) => {
  if (!supportedRemote(device.service)) throw new Error('This saved connection is unsupported. Pair with the computer again.');
  return legacyUpload(device, ...args);
};
export class ApiService {
  static async download(device: PairedDeviceRecord, file: WorkspaceDownload, progress?: (percent: number) => void) {
    if (!device.remote) throw new Error('Secure pairing is required.');
    return downloadWorkspaceFile(device.remote, file, progress);
  }
  static async workspace(device: PairedDeviceRecord, command: WorkspaceCommand = { type: 'workspace_get' }) {
    if (!device.remote) throw new Error('Pair using Companion 2.0 to synchronize the desktop workspace.');
    return workspaceRequest(device.remote, command);
  }
  static async fetchPreview3d(
    device: PairedDeviceRecord,
    preview: Preview3DMetadata,
    options: FetchPreview3dOptions = {},
  ): Promise<Preview3DFetchResult> {
    if (!device.remote) throw new Error('Pair using Companion 2.0 to load 3D previews.');
    return fetchPreview3dClient(device.remote, preview, {
      cache: options.cache ?? preview3dCache,
      signal: options.signal,
      onProgress: options.onProgress,
      chunkSize: options.chunkSize,
    });
  }
  static async sendPreviewEdit(
    device: PairedDeviceRecord,
    params: {
      revision: string;
      selectedIds: string[];
      edit: PreviewEditPayload | string;
      operationId?: string;
      signal?: AbortSignal;
    },
  ): Promise<WorkspaceReply> {
    if (!device.remote) throw new Error('Pair using Companion 2.0 to sync light edits.');
    return sendPreviewEditClient(device.remote, params);
  }
  static async fetchWorkspaceProjects(
    device: PairedDeviceRecord,
    params: { offset?: number; limit?: number; query?: string; signal?: AbortSignal } = {},
  ): Promise<WorkspaceProjectsReply> {
    if (!device.remote) throw new Error('Pair using Companion 2.0 to view desktop projects.');
    return fetchWorkspaceProjectsClient(device.remote, params);
  }
  static async openWorkspaceProject(
    device: PairedDeviceRecord,
    params: { projectId: string; revision?: string; operationId?: string; selectedIds?: string[]; signal?: AbortSignal },
  ): Promise<WorkspaceReply> {
    if (!device.remote) throw new Error('Pair using Companion 2.0 to switch projects.');
    return openWorkspaceProjectClient(device.remote, params);
  }
  static async createWorkspaceProject(
    device: PairedDeviceRecord,
    params: { name?: string; mode?: string; revision?: string; operationId?: string; selectedIds?: string[]; signal?: AbortSignal } = {},
  ): Promise<WorkspaceReply> {
    if (!device.remote) throw new Error('Pair using Companion 2.0 to create desktop projects.');
    return createWorkspaceProjectClient(device.remote, params);
  }
  static async fetchWorkspaceMediaList(
    device: PairedDeviceRecord,
    params: { offset?: number; limit?: number; kind?: 'all' | WorkspaceMediaKind; query?: string; signal?: AbortSignal } = {},
  ): Promise<WorkspaceMediaListReply> {
    if (!device.remote) throw new Error('Pair using Companion 2.0 to browse desktop media.');
    return fetchWorkspaceMediaListClient(device.remote, params);
  }
  static async calculateSha256(file: File): Promise<string> {
    const buffer = await file.arrayBuffer();
    const digestBuffer = await crypto.subtle.digest('SHA-256', buffer);
    const hashArray = Array.from(new Uint8Array(digestBuffer));
    return hashArray.map(b => b.toString(16).padStart(2, '0')).join('');
  }

  static async verifyHeartbeat(device: PairedDeviceRecord, onFailure?: (message: string) => void): Promise<boolean> {
    try {
      if (device.remote) {
        const res = await remoteCommand(device.remote, { type: 'ping' });
        if (res?.connected === true) return true;
        onFailure?.('The computer answered but did not verify the secure session.');
        return false;
      }
      const response = await fetch(`${device.desktopEndpoint}/api/v1/session/heartbeat`, {
        method: 'GET',
        headers: {
          'Authorization': `Bearer ${device.accessToken}`,
        },
      });
      if (!response.ok) onFailure?.(`The computer rejected the connection check (${response.status}).`);
      return response.ok;
    } catch (error) {
      onFailure?.(error instanceof Error ? error.message : 'The secure connection check failed.');
      return false;
    }
  }

  static getConnectionRoute(device: PairedDeviceRecord): string {
    if (device.remote) {
      return getDeviceRoute(device.remote.deviceId);
    }
    return 'direct_lan';
  }

  static async fetchProjects(device: PairedDeviceRecord): Promise<ProjectInfo[]> {
    if (device.remote) {
      return []; // Project assignment stays on desktop in Light.
    }
    const response = await fetch(`${device.desktopEndpoint}/api/v1/projects`, {
      headers: {
        'Authorization': `Bearer ${device.accessToken}`,
      },
    });
    if (!response.ok) {
      throw new Error(`Failed to fetch projects: ${response.statusText}`);
    }
    return response.json();
  }

  static async startRemoteGeneration(device: PairedDeviceRecord, transfers: string[]): Promise<any> {
    if (device.remote) {
      return await remoteCommand(device.remote, { type: 'start_generation', transfers });
    }
    throw new Error('Remote generation requires secure Companion 2.0 pairing.');
  }

  static async fetchJobStatus(device: PairedDeviceRecord, jobId?: string): Promise<any> {
    if (device.remote) {
      return await remoteCommand(device.remote, { type: 'job_status', jobId });
    }
    throw new Error('Remote job status requires secure Companion 2.0 pairing.');
  }

  private static async sha256Hex(bytes: Uint8Array): Promise<string> {
    const digestBuffer = await crypto.subtle.digest('SHA-256', new Uint8Array(bytes));
    return Array.from(new Uint8Array(digestBuffer)).map(b => b.toString(16).padStart(2, '0')).join('');
  }

  private static async sleepAbortable(ms: number, signal?: AbortSignal): Promise<void> {
    if (signal?.aborted) throw signal.reason || new DOMException('Transfer cancelled.', 'AbortError');
    await new Promise<void>((resolve, reject) => {
      const onAbort = () => { clearTimeout(timer); reject(signal?.reason || new DOMException('Transfer cancelled.', 'AbortError')); };
      const timer = setTimeout(() => { signal?.removeEventListener('abort', onAbort); resolve(); }, ms);
      signal?.addEventListener('abort', onAbort, { once: true });
    });
  }

  private static async uploadHttpChunked(
    device: PairedDeviceRecord,
    sessionId: string,
    file: File,
    sha256: string,
    transferId: string,
    onProgress?: (percent: number) => void,
    options: UploadOptions & { transferId?: string } = {},
  ): Promise<{ photoId: string; status: string } | null> {
    const chunkSize = 256 * 1024;
    const bytes = new Uint8Array(await file.arrayBuffer());
    if (bytes.length === 0) return null;

    const baseUrl = device.desktopEndpoint.replace(/\/+$/, '');
    const encodedId = encodeURIComponent(transferId);
    const authHeaders = { 'Authorization': `Bearer ${device.accessToken}` };

    const queryOffset = async (): Promise<{ nextExpectedOffset: number; isComplete: boolean } | null> => {
      try {
        const res = await fetch(`${baseUrl}/api/v1/transfers/${encodedId}`, {
          method: 'GET',
          headers: authHeaders,
          signal: options.signal,
        });
        if (!res.ok) return null;
        const data = await res.json();
        return {
          nextExpectedOffset: typeof data.nextExpectedOffset === 'number' ? data.nextExpectedOffset : 0,
          isComplete: data.isComplete === true,
        };
      } catch {
        return null;
      }
    };

    let offset = 0;
    let isComplete = false;
    while (offset < bytes.length && !isComplete) {
      if (options.waitUntilReady) await options.waitUntilReady();
      if (options.signal?.aborted) throw options.signal.reason || new DOMException('Transfer cancelled.', 'AbortError');

      const end = Math.min(offset + chunkSize, bytes.length);
      const chunk = bytes.subarray(offset, end);
      const chunkSha256 = await ApiService.sha256Hex(chunk);

      let uploaded = false;
      let lastError: unknown;
      for (let attempt = 0; attempt < 4; attempt++) {
        if (options.waitUntilReady) await options.waitUntilReady();
        if (options.signal?.aborted) throw options.signal.reason || new DOMException('Transfer cancelled.', 'AbortError');
        if (attempt > 0) {
          await ApiService.sleepAbortable([400, 1000, 2000][attempt - 1] ?? 2000, options.signal);
          const status = await queryOffset();
          if (status) {
            if (status.isComplete) { isComplete = true; uploaded = true; break; }
            if (status.nextExpectedOffset > offset && status.nextExpectedOffset <= bytes.length) {
              offset = status.nextExpectedOffset;
              onProgress?.(Math.round((offset / bytes.length) * 95));
              uploaded = true;
              break;
            }
          }
        }
        try {
          const response = await fetch(`${baseUrl}/api/v1/transfers/${encodedId}/chunk`, {
            method: 'POST',
            headers: {
              ...authHeaders,
              'Content-Type': 'application/octet-stream',
              'x-genie-chunk-offset': String(offset),
              'x-genie-chunk-sha256': chunkSha256,
            },
            body: chunk,
            signal: options.signal,
          });
          if (response.status === 404 && offset === 0) return null;
          if (!response.ok) {
            const text = await response.text().catch(() => '');
            const err = new Error(`Upload failed: ${response.status} ${text}`);
            if (response.status >= 400 && response.status < 500 && response.status !== 408 && response.status !== 429) {
              throw err;
            }
            lastError = err;
            continue;
          }
          const data = await response.json().catch(() => ({}));
          const nextOffset = typeof data.nextExpectedOffset === 'number' ? data.nextExpectedOffset : end;
          offset = Math.min(Math.max(nextOffset, end), bytes.length);
          isComplete = data.isComplete === true;
          onProgress?.(Math.round((offset / bytes.length) * 95));
          uploaded = true;
          break;
        } catch (err) {
          if (options.signal?.aborted) throw err;
          if (err instanceof Error && /^Upload failed: 4\d\d /.test(err.message) && !/^Upload failed: (408|429) /.test(err.message)) {
            throw err;
          }
          lastError = err;
        }
      }
      if (!uploaded) throw lastError instanceof Error ? lastError : new Error('Network error during chunked upload');
    }

    if (options.signal?.aborted) throw options.signal.reason || new DOMException('Transfer cancelled.', 'AbortError');
    options.onCommit?.();

    let completeError: unknown;
    for (let attempt = 0; attempt < 3; attempt++) {
      if (attempt > 0) await ApiService.sleepAbortable([400, 1000][attempt - 1] ?? 1000, options.signal);
      try {
        const completeRes = await fetch(`${baseUrl}/api/v1/transfers/${encodedId}/complete`, {
          method: 'POST',
          headers: { ...authHeaders, 'Content-Type': 'application/json' },
          body: JSON.stringify({
            expectedSha256: sha256,
            totalBytes: bytes.length,
            filename: file.name,
            sessionId,
            ...(options.metadata ? { metadata: options.metadata } : {}),
          }),
          signal: options.signal,
        });
        if (completeRes.status === 404) return null;
        if (!completeRes.ok) {
          const text = await completeRes.text().catch(() => '');
          const err = new Error(`Upload failed: ${completeRes.status} ${text}`);
          if (completeRes.status >= 400 && completeRes.status < 500 && completeRes.status !== 408 && completeRes.status !== 429) {
            throw err;
          }
          completeError = err;
          continue;
        }
        const receipt = await completeRes.json().catch(() => ({}));
        onProgress?.(100);
        return { photoId: receipt.transferId || transferId, status: 'stored' };
      } catch (err) {
        if (options.signal?.aborted) throw err;
        if (err instanceof Error && /^Upload failed: 4\d\d /.test(err.message) && !/^Upload failed: (408|429) /.test(err.message)) {
          throw err;
        }
        completeError = err;
      }
    }
    throw completeError instanceof Error ? completeError : new Error('Network error finalizing photo upload');
  }

  static async uploadImage(
    device: PairedDeviceRecord,
    sessionId: string,
    file: File,
    sha256: string,
    onProgress?: (percent: number) => void,
    options: UploadOptions & { transferId?: string } = {},
  ): Promise<{ photoId: string; status: string }> {
    if (device.remote) {
      const receipt = await uploadRemote(device.remote, file, onProgress, options);
      return { photoId: receipt.transfer, status: 'stored' };
    }
    if (options.destination === 'library') throw new Error('Pair with the current Genie3D desktop to upload to the Library.');
    if (options.transferId) {
      const chunkedReceipt = await ApiService.uploadHttpChunked(device, sessionId, file, sha256, options.transferId, onProgress, options);
      if (chunkedReceipt) return chunkedReceipt;
    }
    const url = `${device.desktopEndpoint}/api/v1/capture-sessions/${sessionId}/images`;
    
    return new Promise((resolve, reject) => {
      const xhr = new XMLHttpRequest();
      const cancel = () => xhr.abort();
      if (options.signal?.aborted) { reject(options.signal.reason); return; }
      options.signal?.addEventListener('abort', cancel, { once: true });
      xhr.onloadend = () => options.signal?.removeEventListener('abort', cancel);
      xhr.onabort = () => reject(new DOMException('Transfer cancelled.', 'AbortError'));
      xhr.open('POST', url, true);
      xhr.setRequestHeader('Authorization', `Bearer ${device.accessToken}`);
      xhr.setRequestHeader('Content-Type', file.type || 'image/jpeg');
      xhr.setRequestHeader('x-genie-photo-id', crypto.randomUUID());
      xhr.setRequestHeader('x-genie-checksum-sha256', sha256);
      xhr.setRequestHeader('x-genie-filename', file.name);
      if (options.metadata?.uploadMode) {
        xhr.setRequestHeader('x-genie-upload-mode', options.metadata.uploadMode);
      }
      if (options.metadata) {
        xhr.setRequestHeader('x-genie-image-metadata', JSON.stringify(options.metadata));
      }

      xhr.upload.onprogress = (event) => {
        if (event.lengthComputable && onProgress) {
          const percent = Math.round((event.loaded / event.total) * 100);
          onProgress(percent);
        }
      };

      xhr.onload = () => {
        if (xhr.status >= 200 && xhr.status < 300) {
          try {
            resolve(JSON.parse(xhr.responseText));
          } catch {
            resolve({ photoId: 'ok', status: 'stored' });
          }
        } else {
          reject(new Error(`Upload failed: ${xhr.status} ${xhr.responseText}`));
        }
      };

      xhr.onerror = () => {
        reject(new Error('Network error during photo upload'));
      };

      xhr.send(file);
    });
  }
}
