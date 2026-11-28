import type { WorkspaceSnapshot } from '../../../../packages/pairing-client/workspace';
import type { CaptureQueueItem } from '../types';

export interface MiniPlayerState {
  job?: WorkspaceSnapshot['job'];
  project?: string;
  queue: CaptureQueueItem[];
}

export interface MiniPlayerCallbacks {
  onControlTransfer: (id: string, action: 'pause' | 'resume' | 'cancel') => void;
  onOpenWorkspace: () => void;
  onOpenTransfers: () => void;
}

const escapeHtml = (value: unknown): string =>
  String(value ?? '').replace(/[&<>"']/g, ch => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]!));

export class GenerationMiniPlayer {
  private expanded = false;
  private state: MiniPlayerState = { queue: [] };

  constructor(private host: HTMLElement, private callbacks: MiniPlayerCallbacks) {
    this.host.addEventListener('click', event => {
      const target = (event.target as HTMLElement).closest<HTMLButtonElement>('button');
      if (!target) return;
      if (target.dataset.miniToggle === 'true') {
        this.expanded = !this.expanded;
        this.render();
      } else if (target.dataset.miniOpen === 'workspace') {
        this.callbacks.onOpenWorkspace();
      } else if (target.dataset.miniOpen === 'transfers') {
        this.callbacks.onOpenTransfers();
      } else if (target.dataset.miniTransfer && target.dataset.miniAction) {
        this.callbacks.onControlTransfer(
          target.dataset.miniTransfer,
          target.dataset.miniAction as 'pause' | 'resume' | 'cancel',
        );
      }
    });
  }

  public update(state: MiniPlayerState): void {
    this.state = state;
    this.render();
  }

  private render(): void {
    const activeUploads = this.state.queue.filter(item =>
      ['pending', 'waiting_for_connection', 'uploading', 'paused', 'importing'].includes(item.status),
    );
    const job = this.state.job;

    if (!job && activeUploads.length === 0) {
      this.host.hidden = true;
      this.host.innerHTML = '';
      return;
    }

    this.host.hidden = false;

    const avgUploadPct =
      activeUploads.length > 0
        ? Math.round(activeUploads.reduce((sum, item) => sum + item.progressPercent, 0) / activeUploads.length)
        : 0;
    const jobPct = job?.progress !== undefined ? Math.round(job.progress * 100) : undefined;
    const progressPct = jobPct ?? avgUploadPct;
    const title = job
      ? this.state.project || 'Desktop 3D Job'
      : `Uploading ${activeUploads.length} photo${activeUploads.length === 1 ? '' : 's'}`;
    const statusLabel = job
      ? `${job.stage || job.state}`
      : activeUploads[0]?.status === 'paused'
        ? 'Paused'
        : activeUploads[0]?.status === 'waiting_for_connection'
          ? 'Waiting for connection'
          : 'Transferring';

    const firstUpload = activeUploads[0];
    const transportButtons = firstUpload
      ? `<button type="button" class="mini-transport-btn" data-mini-transfer="${escapeHtml(firstUpload.id)}" data-mini-action="${
          firstUpload.status === 'paused' ? 'resume' : 'pause'
        }" aria-label="${firstUpload.status === 'paused' ? 'Resume upload' : 'Pause upload'}">${
          firstUpload.status === 'paused' ? '▶' : '❚❚'
        }</button>
         <button type="button" class="mini-transport-btn" data-mini-transfer="${escapeHtml(firstUpload.id)}" data-mini-action="cancel" aria-label="Cancel upload">■</button>`
      : `<button type="button" class="mini-transport-btn" data-mini-open="workspace" aria-label="Open workspace">↗</button>`;

    const queueDrawer = this.expanded
      ? `<div class="generation-mini-queue">
          <div class="generation-mini-queue-heading">
            <strong>Active Queue</strong>
            <span>${job ? 1 : 0} job · ${activeUploads.length} uploads</span>
          </div>
          ${
            job
              ? `<button type="button" class="generation-mini-queue-row is-selected" data-mini-open="workspace">
                  <span>${escapeHtml(this.state.project || job.id)} · ${escapeHtml(job.stage || job.state)}</span>
                  <small>${jobPct !== undefined ? `${jobPct}%` : escapeHtml(job.state)}</small>
                </button>`
              : ''
          }
          ${activeUploads
            .map(
              item => `<button type="button" class="generation-mini-item" data-mini-open="transfers">
                <span>${escapeHtml(item.file.name)}</span>
                <small>${item.progressPercent}%</small>
              </button>`,
            )
            .join('')}
        </div>`
      : '';

    this.host.innerHTML = `
      <div class="generation-mini-player" data-expanded="${this.expanded}">
        ${queueDrawer}
        <button type="button" class="generation-mini-summary" data-mini-toggle="true" aria-expanded="${this.expanded}">
          <span class="generation-mini-title">${escapeHtml(title)}</span>
          <span class="generation-mini-count">${this.expanded ? '▾' : '▴'}</span>
        </button>
        <div class="generation-mini-transport">
          <span class="generation-mini-status">${escapeHtml(statusLabel)}<small>${progressPct}%</small></span>
          ${transportButtons}
        </div>
        <div class="generation-mini-progress"><span style="width: ${Math.max(2, Math.min(100, progressPct))}%;"></span></div>
      </div>`;
  }
}
