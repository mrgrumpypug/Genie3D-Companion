import type { UploadMode } from '../../../../packages/pairing-client/client';
import type { PairedDeviceRecord } from '../types';

const STORAGE_KEY_PAIRED_DEVICE = 'genie3d_paired_device';
const STORAGE_KEY_SELECTED_PROJECT = 'genie3d_selected_project';
const STORAGE_KEY_UPLOAD_MODE = 'genie3d_upload_mode';

export class StorageService {
  static getPairedDevice(): PairedDeviceRecord | null {
    try {
      const data = localStorage.getItem(STORAGE_KEY_PAIRED_DEVICE);
      return data ? JSON.parse(data) : null;
    } catch {
      return null;
    }
  }

  static savePairedDevice(record: PairedDeviceRecord): void {
    try {
      localStorage.setItem(STORAGE_KEY_PAIRED_DEVICE, JSON.stringify(record));
    } catch (e) {
      console.error('Failed to save paired device to storage', e);
    }
  }

  static clearPairedDevice(): void {
    try {
      localStorage.removeItem(STORAGE_KEY_PAIRED_DEVICE);
    } catch (e) {
      console.error('Failed to clear paired device', e);
    }
  }

  static getSelectedProject(): string | null {
    try {
      return localStorage.getItem(STORAGE_KEY_SELECTED_PROJECT);
    } catch {
      return null;
    }
  }

  static setSelectedProject(projectId: string): void {
    try {
      localStorage.setItem(STORAGE_KEY_SELECTED_PROJECT, projectId);
    } catch (e) {
      console.error('Failed to set selected project', e);
    }
  }

  static getUploadMode(): UploadMode {
    try {
      const value = localStorage.getItem(STORAGE_KEY_UPLOAD_MODE);
      return value === 'original' ? 'original' : 'compressed';
    } catch {
      return 'compressed';
    }
  }

  static setUploadMode(mode: UploadMode): void {
    try {
      localStorage.setItem(STORAGE_KEY_UPLOAD_MODE, mode === 'original' ? 'original' : 'compressed');
    } catch (e) {
      console.error('Failed to save upload quality setting', e);
    }
  }
}
