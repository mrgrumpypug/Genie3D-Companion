import type { UploadMode } from '../../../../packages/pairing-client/client';
const STORAGE_KEY_SELECTED_PROJECT = 'genie3d_selected_project';
const STORAGE_KEY_UPLOAD_MODE = 'genie3d_upload_mode';

export class StorageService {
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
