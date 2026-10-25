export interface WorkspaceInput { id: string; name: string; selected: boolean; role: 'staged' | 'proposal' | 'result' | 'received'; preview?: string; previewData?: string; order: number }
export interface WorkspaceField { id: string; label: string; value: string | number | boolean; options?: { id: string; label: string }[]; min?: number; max?: number; step?: number; readOnly?: boolean }
export interface WorkspaceAction { id: string; label: string; enabled: boolean; reason?: string }
export interface WorkspaceDownload { id: string; name: string; size: number; sha256: string }
export interface WorkspaceSnapshot {
  protocol: 1; revision: string; project: string; mode: string; stage: string; prompt: string;
  inputs: WorkspaceInput[]; fields: WorkspaceField[]; actions: WorkspaceAction[];
  notice: string; busy: boolean; download?: WorkspaceDownload; job?: { id: string; state: string; progress?: number; stage?: string; error?: string };
}
export type WorkspaceView = Omit<WorkspaceSnapshot, 'protocol' | 'revision' | 'busy'>;
export interface WorkspaceCommand { type: string; revision?: string; operationId?: string; selectedIds?: string[]; field?: string; value?: unknown; action?: string; asset?: string; offset?: number }
export interface WorkspaceReply { workspace: WorkspaceSnapshot; pending?: boolean; conflict?: boolean; message?: string; asset?: { bytes: string; offset: number; total: number; mime: string } }

export interface WorkspaceAssetReply { asset: { bytes: string; offset: number; total: number; mime: string } }
