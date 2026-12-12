import type { RemoteDevice, UploadImageMetadata } from '../../../../packages/pairing-client/client';

export type ConnectionStatus =
  | 'unpaired'
  | 'pairing'
  | 'paired_offline'
  | 'connecting'
  | 'authenticating'
  | 'connected_local'
  | 'connected_remote'
  | 'reconnecting'
  | 'connection_failed'
  | 'disconnected';

export type TransferStatus =
  | 'pending'
  | 'waiting_for_connection'
  | 'uploading'
  | 'paused'
  | 'uploaded_and_verified'
  | 'importing'
  | 'imported_into_project'
  | 'failed'
  | 'cancelled';

export interface PairedDeviceRecord {
  remote?: RemoteDevice;
  deviceId: string;
  deviceName: string;
  desktopEndpoint: string;
  desktopFingerprint: string;
  accessToken: string;
  pairedAt: number;
}

export interface ProjectInfo {
  id: string;
  name: string;
  updatedAt: string;
  photoCount: number;
  thumbnailUrl?: string | null;
}

export interface CaptureQueueItem {
  id: string;
  file: File;
  previewUrl: string;
  status: TransferStatus;
  progressPercent: number;
  sha256: string;
  targetProjectId?: string;
  uploadMetadata?: UploadImageMetadata;
  destination?: 'library';
  errorMessage?: string;
  transferId?: string;
  addedAt: number;
}
