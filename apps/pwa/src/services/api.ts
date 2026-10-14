import { PairedDeviceRecord, ProjectInfo } from '../types';

export class ApiService {
  static async calculateSha256(file: File): Promise<string> {
    const buffer = await file.arrayBuffer();
    const digestBuffer = await crypto.subtle.digest('SHA-256', buffer);
    const hashArray = Array.from(new Uint8Array(digestBuffer));
    return hashArray.map(b => b.toString(16).padStart(2, '0')).join('');
  }

  static async verifyHeartbeat(device: PairedDeviceRecord): Promise<boolean> {
    try {
      const response = await fetch(`${device.desktopEndpoint}/api/v1/session/heartbeat`, {
        method: 'GET',
        headers: {
          'Authorization': `Bearer ${device.accessToken}`,
        },
      });
      return response.ok;
    } catch {
      return false;
    }
  }

  static async fetchProjects(device: PairedDeviceRecord): Promise<ProjectInfo[]> {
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

  static async uploadImage(
    device: PairedDeviceRecord,
    sessionId: string,
    file: File,
    sha256: string,
    onProgress?: (percent: number) => void
  ): Promise<{ photoId: string; status: string }> {
    const url = `${device.desktopEndpoint}/api/v1/capture-sessions/${sessionId}/images`;
    
    return new Promise((resolve, reject) => {
      const xhr = new XMLHttpRequest();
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
