import { PairedDeviceRecord } from '../types';

const STORAGE_KEY_PAIRED_DEVICE = 'genie3d_paired_device';
const STORAGE_KEY_SELECTED_PROJECT = 'genie3d_selected_project';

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
}
