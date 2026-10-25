import { workspaceRequest, downloadWorkspaceFile } from '../../../../packages/pairing-client/workspaceClient';
import type { WorkspaceCommand } from '../../../../packages/pairing-client/workspace';
import { PairedDeviceRecord, ProjectInfo } from '../types';
import { uploadRemote as legacyUpload, remoteCommand as legacyCommand, getDeviceRoute } from '../../../../packages/pairing-client/client';
import { PEER_SERVICE } from '../../../../packages/pairing-client/peerDiscovery';
import type { UploadOptions } from '../../../../packages/pairing-client/client';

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
  static async download(device: PairedDeviceRecord, file: import('../../../../packages/pairing-client/workspace').WorkspaceDownload, progress?: (percent: number) => void) { if (!device.remote) throw new Error('Secure pairing is required.'); return downloadWorkspaceFile(device.remote, file, progress); }
  static async workspace(device: PairedDeviceRecord, command: WorkspaceCommand = { type: 'workspace_get' }) {
    if (!device.remote) throw new Error('Pair using Companion 2.0 to synchronize the desktop workspace.');
    return workspaceRequest(device.remote, command);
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
        const res = await remoteCommand(device.remote, { type: 'ping', directOnly: true });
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

  static async uploadImage(
    device: PairedDeviceRecord,
    sessionId: string,
    file: File,
    sha256: string,
    onProgress?: (percent: number) => void,
    options: UploadOptions = {},
  ): Promise<{ photoId: string; status: string }> {
    if (device.remote) {
      const receipt = await uploadRemote(device.remote, file, onProgress, { ...options, directOnly: true });
      return { photoId: receipt.transfer, status: 'stored' };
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
