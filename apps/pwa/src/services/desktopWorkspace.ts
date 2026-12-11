import { ApiService } from '../services/api';
import { onPushEvent } from '../../../../packages/pairing-client/client';
import type { PairedDeviceRecord } from '../types';
import {
  DEFAULT_PREVIEW_EDIT_STATE,
  sanitizePreviewEditState,
} from '../../../../packages/pairing-client/workspace';
import type {
  Preview3DMetadata,
  PreviewEditPayload,
  PreviewEditState,
  PreviewLightingPreset,
  PreviewMaterialPreset,
  WorkspaceCommand,
  WorkspaceSnapshot,
} from '../../../../packages/pairing-client/workspace';
import type { Preview3DViewer } from '../components/Preview3DViewer';
import type { OctahedralImpostorViewer } from '../components/OctahedralImpostorViewer';
import { preview3dCache } from './preview3dCache';
import { renderPromptComposer } from '../ui/promptComposer';
import { BottomSheetCascade, VIEW_OPTIONS } from '../ui/bottomSheetCascade';
import { TouchMaskCanvas } from '../ui/maskCanvas';

const escape = (value: unknown) =>
  String(value ?? '').replace(
    /[&<>"']/g,
    char => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]!,
  );

export interface DesktopWorkspaceCallbacks {
  onSnapshot?: (snapshot: WorkspaceSnapshot | undefined, synchronized: boolean) => void;
  onAddChoice?: (choice: 'camera' | 'library' | 'desktop_media') => void;
}

const TINT_SWATCHES: ReadonlyArray<{ hex: string | null; label: string }> = [
  { hex: null, label: 'Default' },
  { hex: '#60A5FA', label: 'Blue' },
  { hex: '#A78BFA', label: 'Violet' },
  { hex: '#F8FAFC', label: 'White' },
  { hex: '#F59E0B', label: 'Amber' },
];

function wrapAngle(deg: number): number {
  const clamped = Math.max(-360, Math.min(360, deg));
  if (clamped > 180) return clamped - 360;
  if (clamped < -180) return clamped + 360;
  return clamped;
}

export class DesktopWorkspace {
  private capture = document.getElementById('workspace-capture');
  private snapshot?: WorkspaceSnapshot;
  private incoming?: WorkspaceSnapshot;
  private draftDirty = false;
  private draftPrompt = '';
  private epoch = 0;
  private downloading = false;
  private loading = false;
  private sending = false;
  private synchronized = false;
  private deviceId = '';
  private batchPromptMode: 'auto' | 'manual' = 'auto';

  // F7 interactive controllers
  private cascade: BottomSheetCascade;
  private maskHost: HTMLElement;
  private maskCanvas: TouchMaskCanvas | null = null;
  private maskSourceUrl = '';
  private maskOpen = false;

  // F8 persistent 3D viewport state
  private previewHost: HTMLElement;
  private viewerPromise: Promise<Preview3DViewer> | null = null;
  private viewer: Preview3DViewer | null = null;
  private impostorPromise: Promise<OctahedralImpostorViewer> | null = null;
  private impostorViewer: OctahedralImpostorViewer | null = null;
  private loadedPreviewSha = '';
  private loadingPreviewSha = '';
  private previewSourceStatus = '';
  private previewFromCache: boolean | null = null;
  private previewLoadError = '';
  private previewFetchProgress = 0;
  private optimisticEditState: PreviewEditState = { ...DEFAULT_PREVIEW_EDIT_STATE };
  private pendingPreviewEdit = false;

  constructor(
    private element: HTMLElement,
    private device: () => PairedDeviceRecord | null,
    private connected: () => boolean,
    private callbacks: DesktopWorkspaceCallbacks = {},
  ) {
    this.previewHost = document.createElement('div');
    this.previewHost.className = 'preview3d-host';
    this.previewHost.setAttribute('aria-label', 'Interactive 3D preview viewport');

    this.maskHost = document.createElement('div');
    this.maskHost.className = 'mask-host';

    this.cascade = new BottomSheetCascade({
      onFieldChange: (fieldId, value) => {
        void this.send({ type: 'workspace_edit', field: fieldId, value });
      },
      onAddChoice: choice => {
        this.callbacks.onAddChoice?.(choice);
      },
    });

    this.element.innerHTML =
      '<div class="workspace-heading"><h2>Workspace</h2></div><p class="workspace-empty-copy">Connect to review the current desktop project, inputs and settings.</p>';

    window.setInterval(() => void this.refresh(), 2500);
    onPushEvent((devId, topic, data) => {
      if (this.device()?.deviceId !== devId) return;
      if (topic === 'workspace_delta' && data?.workspaceRev && data.workspaceRev !== this.snapshot?.revision) {
        void this.refresh();
      } else if (topic === 'telemetry' && data?.workspaceRev && data.workspaceRev !== this.snapshot?.revision) {
        void this.refresh();
      }
    });

    this.element.addEventListener('click', event => {
      const target = (event.target as HTMLElement).closest<HTMLButtonElement>('button');
      if (!target) return;

      if (target.dataset.refresh) {
        this.draftDirty = false;
        this.snapshot = this.incoming || this.snapshot;
        this.incoming = undefined;
        if (this.snapshot) {
          this.draftPrompt = this.snapshot.prompt;
        }
        this.render();
        void this.refresh();
        return;
      }
      if (target.dataset.download) {
        void this.download();
        return;
      }
      if (target.dataset.action) {
        void this.send({ type: 'workspace_action', action: target.dataset.action });
        return;
      }
      if (target.dataset.stage) {
        void this.send({ type: 'workspace_edit', field: 'stage_received', value: target.dataset.stage });
        return;
      }
      if (target.dataset.savePrompt) {
        const value = this.element.querySelector<HTMLTextAreaElement>('#workspace-prompt-input')?.value ?? this.draftPrompt;
        void this.send({ type: 'workspace_edit', field: 'prompt', value });
        return;
      }
      if (target.dataset.promptIdea) {
        const textarea = this.element.querySelector<HTMLTextAreaElement>('#workspace-prompt-input');
        this.draftPrompt = target.dataset.promptIdea;
        this.draftDirty = true;
        if (textarea) {
          textarea.value = this.draftPrompt;
          textarea.focus();
        }
        this.render();
        return;
      }
      if (target.dataset.batchMode) {
        this.batchPromptMode = target.dataset.batchMode === 'manual' ? 'manual' : 'auto';
        this.render();
        return;
      }
      if (target.dataset.omniboxAdd && this.snapshot) {
        this.cascade.openAddMenu(target);
        return;
      }
      if (target.dataset.omniboxTools && this.snapshot) {
        this.cascade.openTools(this.snapshot, target);
        return;
      }
      if (target.dataset.omniboxModel && this.snapshot) {
        this.cascade.openCascade(this.snapshot, target, 'model');
        return;
      }
      if (target.dataset.toggleMask === 'true') {
        this.maskOpen = !this.maskOpen;
        this.render();
        return;
      }
      if (target.dataset.previewOp) {
        this.handlePreviewEditButton(target);
        return;
      }
      if (target.dataset.previewResetCam === 'true') {
        this.impostorViewer?.resetCamera();
        this.viewer?.resetCamera();
      }
    });

    this.element.addEventListener('input', event => {
      const target = event.target as HTMLElement;
      if (target.tagName === 'TEXTAREA') {
        this.draftPrompt = (target as HTMLTextAreaElement).value;
        this.draftDirty = true;
        const save = this.element.querySelector<HTMLButtonElement>('[data-save-prompt]');
        if (save) save.hidden = false;
        this.enableActions(this.synchronized);
      }
    });

    this.element.addEventListener('change', event => {
      const input = event.target as HTMLInputElement;
      if (input.dataset.field && this.snapshot) {
        const field = this.snapshot.fields.find(f => f.id === input.dataset.field);
        void this.send({
          type: 'workspace_edit',
          field: input.dataset.field,
          value:
            typeof field?.value === 'boolean'
              ? input.checked
              : typeof field?.value === 'number'
                ? Number(input.value)
                : input.value,
        });
      }
    });
  }

  public getSnapshot(): WorkspaceSnapshot | undefined {
    return this.snapshot;
  }

  public isSynchronized(): boolean {
    return this.synchronized;
  }

  public applyAuthoritativeSnapshot(snapshot: WorkspaceSnapshot): void {
    this.draftDirty = false;
    this.draftPrompt = snapshot.prompt;
    this.snapshot = snapshot;
    this.incoming = undefined;
    this.synchronized = true;
    this.cascade.updateSnapshot(snapshot);
    this.render();
    this.callbacks.onSnapshot?.(this.snapshot, this.synchronized);
  }

  public closeOptions(): void {
    this.cascade.close();
  }

  public async refresh(): Promise<void> {
    if (this.loading || this.sending || this.downloading || this.pendingPreviewEdit) return;
    const device = this.device();
    if (!device || !this.connected()) {
      this.synchronized = false;
      this.setMessage(
        device
          ? 'Connection lost. Desktop work may still be running. Reconnect to synchronize.'
          : 'Pair with your Genie3D desktop to review its workspace.',
      );
      this.enableActions(false);
      this.callbacks.onSnapshot?.(this.snapshot, false);
      return;
    }

    if (this.deviceId !== device.deviceId) {
      this.snapshot = undefined;
      this.incoming = undefined;
      this.loadedPreviewSha = '';
      this.loadingPreviewSha = '';
      this.deviceId = device.deviceId;
    }

    const epoch = this.epoch;
    this.loading = true;
    try {
      const reply = await ApiService.workspace(device);
      if (epoch !== this.epoch || this.device()?.deviceId !== device.deviceId || !this.connected()) return;
      this.synchronized = true;

      const focused =
        this.element.contains(document.activeElement) &&
        ['INPUT', 'TEXTAREA', 'SELECT'].includes(document.activeElement?.tagName || '');

      if ((focused || this.draftDirty) && this.snapshot && reply.workspace.revision !== this.snapshot.revision) {
        this.incoming = reply.workspace;
        this.setMessage('Desktop changed. Your edit is preserved; refresh and review before applying it.');
      } else if (reply.workspace.revision !== this.snapshot?.revision || this.incoming) {
        this.snapshot = reply.workspace;
        this.draftPrompt = reply.workspace.prompt;
        this.incoming = undefined;
        this.cascade.updateSnapshot(reply.workspace);
        this.render();
      }
      this.enableActions(true);
      this.callbacks.onSnapshot?.(this.snapshot, true);
    } catch (error) {
      this.synchronized = false;
      this.setMessage(String(error));
      this.enableActions(false);
      this.callbacks.onSnapshot?.(this.snapshot, false);
    } finally {
      this.loading = false;
    }
  }

  private async send(command: WorkspaceCommand): Promise<void> {
    const device = this.device();
    const workspace = this.snapshot;
    if (!device || !workspace || this.sending || !this.synchronized || !this.connected()) return;
    if (command.type === 'workspace_action' && this.draftDirty) {
      this.setMessage('Save your prompt before continuing.');
      return;
    }
    this.epoch++;
    this.sending = true;
    this.enableActions(false);
    this.setMessage('Awaiting desktop acknowledgement…');
    try {
      const reply = await ApiService.workspace(device, {
        ...command,
        revision: workspace.revision,
        operationId: crypto.randomUUID(),
        selectedIds: workspace.inputs.filter(input => input.selected).map(input => input.id),
      });
      if (this.device()?.deviceId !== device.deviceId) return;
      if (reply.conflict) {
        this.incoming = reply.workspace;
        this.setMessage(reply.message || 'Workspace changed. Refresh and review; your edit has not been applied.');
      } else {
        this.draftDirty = false;
        this.snapshot = reply.workspace;
        this.draftPrompt = reply.workspace.prompt;
        this.incoming = undefined;
        this.cascade.updateSnapshot(reply.workspace);
        this.render();
        this.setMessage(reply.pending ? 'Desktop accepted; operation is running.' : 'Desktop acknowledged.');
      }
      this.callbacks.onSnapshot?.(this.snapshot, this.synchronized);
    } catch (error) {
      this.synchronized = false;
      this.setMessage(
        `${String(error)} Refresh before trying another operation. An interrupted request may have reached desktop.`,
      );
      this.callbacks.onSnapshot?.(this.snapshot, false);
    } finally {
      this.sending = false;
      this.enableActions(this.synchronized);
    }
  }

  private computeOptimisticEditState(current: PreviewEditState, payload: PreviewEditPayload): PreviewEditState {
    const next: PreviewEditState = { ...current };
    switch (payload.op) {
      case 'rotate_x':
        next.pitchDeg = wrapAngle(current.pitchDeg + payload.degrees);
        break;
      case 'rotate_y':
        next.yawDeg = wrapAngle(current.yawDeg + payload.degrees);
        break;
      case 'rotate_z':
        next.rollDeg = wrapAngle(current.rollDeg + payload.degrees);
        break;
      case 'auto_level':
        next.autoLeveled = true;
        break;
      case 'reset_orientation':
        next.pitchDeg = 0;
        next.yawDeg = 0;
        next.rollDeg = 0;
        next.autoLeveled = false;
        break;
      case 'toggle_textures':
        next.textures = payload.enabled ?? !current.textures;
        break;
      case 'toggle_wireframe':
        next.wireframe = payload.enabled ?? !current.wireframe;
        break;
      case 'toggle_spin':
        next.spin = payload.enabled ?? !current.spin;
        break;
      case 'set_lighting':
        next.lighting = payload.lighting;
        break;
      case 'set_material':
        next.materialPreset = payload.materialPreset;
        if (payload.tintHex !== undefined) {
          next.tintHex = payload.tintHex;
        }
        break;
    }
    return next;
  }

  private handlePreviewEditButton(button: HTMLButtonElement): void {
    const op = button.dataset.previewOp as PreviewEditPayload['op'] | undefined;
    if (!op) return;
    let payload: PreviewEditPayload;
    if (op === 'rotate_x' || op === 'rotate_y' || op === 'rotate_z') {
      payload = { op, degrees: Number(button.dataset.degrees || 0) };
    } else if (op === 'auto_level' || op === 'reset_orientation') {
      payload = { op };
    } else if (op === 'toggle_textures' || op === 'toggle_wireframe' || op === 'toggle_spin') {
      const flag =
        op === 'toggle_textures'
          ? !this.optimisticEditState.textures
          : op === 'toggle_wireframe'
            ? !this.optimisticEditState.wireframe
            : !this.optimisticEditState.spin;
      payload = { op, enabled: flag };
    } else if (op === 'set_lighting') {
      payload = { op, lighting: button.dataset.lighting as PreviewLightingPreset };
    } else if (op === 'set_material') {
      const preset = (button.dataset.material || this.optimisticEditState.materialPreset) as PreviewMaterialPreset;
      const tintHex =
        button.dataset.tint !== undefined
          ? button.dataset.tint === ''
            ? null
            : button.dataset.tint
          : this.optimisticEditState.tintHex;
      payload = { op, materialPreset: preset, tintHex };
    } else {
      return;
    }
    void this.dispatchPreviewEdit(payload);
  }

  private async dispatchPreviewEdit(payload: PreviewEditPayload): Promise<void> {
    const device = this.device();
    const workspace = this.snapshot;
    if (!device || !workspace || !this.synchronized || !this.connected() || this.pendingPreviewEdit) return;

    const previousState = { ...this.optimisticEditState };
    this.optimisticEditState = this.computeOptimisticEditState(this.optimisticEditState, payload);
    this.viewer?.applyEditState(this.optimisticEditState);
    this.updatePreviewEditControlsDom();

    this.epoch++;
    this.pendingPreviewEdit = true;
    this.setMessage('Syncing light edit to desktop…');

    try {
      const reply = await ApiService.sendPreviewEdit(device, {
        revision: workspace.revision,
        selectedIds: workspace.inputs.filter(i => i.selected).map(i => i.id),
        edit: payload,
        operationId: crypto.randomUUID(),
      });
      if (this.device()?.deviceId !== device.deviceId) return;
      if (reply.conflict) {
        this.optimisticEditState = sanitizePreviewEditState(reply.workspace.preview3d?.editState ?? previousState);
        this.viewer?.applyEditState(this.optimisticEditState);
        this.incoming = reply.workspace;
        this.setMessage(reply.message || 'Workspace changed on desktop; light edit reverted.');
        this.updatePreviewEditControlsDom();
      } else {
        this.snapshot = reply.workspace;
        this.incoming = undefined;
        this.optimisticEditState = sanitizePreviewEditState(
          reply.workspace.preview3d?.editState ?? this.optimisticEditState,
        );
        this.render();
        this.setMessage('Light edit synced to desktop.');
      }
      this.callbacks.onSnapshot?.(this.snapshot, this.synchronized);
    } catch (error) {
      this.optimisticEditState = previousState;
      this.viewer?.applyEditState(previousState);
      this.updatePreviewEditControlsDom();
      this.setMessage(`Light edit failed: ${error instanceof Error ? error.message : String(error)}`);
    } finally {
      this.pendingPreviewEdit = false;
    }
  }

  private async ensureViewer(): Promise<Preview3DViewer> {
    if (this.viewer) return this.viewer;
    if (!this.viewerPromise) {
      this.viewerPromise = import('../components/Preview3DViewer').then(({ Preview3DViewer }) => {
        const instance = new Preview3DViewer();
        this.viewer = instance;
        return instance;
      });
    }
    return this.viewerPromise;
  }

  private async ensureImpostorViewer(): Promise<OctahedralImpostorViewer> {
    if (this.impostorViewer) return this.impostorViewer;
    if (!this.impostorPromise) {
      this.impostorPromise = import('../components/OctahedralImpostorViewer').then(({ OctahedralImpostorViewer }) => {
        const instance = new OctahedralImpostorViewer();
        this.impostorViewer = instance;
        return instance;
      });
    }
    return this.impostorPromise;
  }

  private async syncPreview3D(preview: Preview3DMetadata): Promise<void> {
    const device = this.device();
    if (!device) return;

    try {
      this.optimisticEditState = sanitizePreviewEditState(preview.editState);
      const useImpostor = preview.format === 'octa_atlas_v1';
      const activeViewer = useImpostor ? await this.ensureImpostorViewer() : await this.ensureViewer();
      activeViewer.mount(this.previewHost);

      if (this.loadedPreviewSha === preview.sha256 && activeViewer.getLoadedSha256() === preview.sha256) {
        activeViewer.applyEditState(this.optimisticEditState);
        this.updatePreviewBadgeDom(preview);
        return;
      }
      if (this.loadingPreviewSha === preview.sha256) return;

      this.loadingPreviewSha = preview.sha256;
      this.previewLoadError = '';
      this.previewFetchProgress = 0;
      this.previewSourceStatus = useImpostor ? 'Loading light-field preview…' : 'Loading compressed 3D preview…';
      this.updatePreviewBadgeDom(preview);

      const result = await ApiService.fetchPreview3d(device, preview, {
        cache: preview3dCache,
        onProgress: pct => {
          this.previewFetchProgress = Math.round(pct);
          this.previewSourceStatus = `Fetching 3D preview · ${this.previewFetchProgress}%`;
          this.updatePreviewBadgeDom(preview);
        },
      });
      if (this.snapshot?.preview3d?.sha256 !== preview.sha256) return;
      this.previewFromCache = result.fromCache;
      this.previewSourceStatus = result.fromCache
        ? `Cached · 0 B`
        : `Downloaded · ${(result.bytes.byteLength / 1024).toFixed(0)} KiB`;
      if (useImpostor) {
        await (activeViewer as OctahedralImpostorViewer).loadGoct(result.bytes, preview.sha256, this.optimisticEditState);
      } else {
        await (activeViewer as Preview3DViewer).loadGlb(result.bytes, preview.sha256, this.optimisticEditState);
      }
      this.loadedPreviewSha = preview.sha256;
      this.updatePreviewBadgeDom(preview);
    } catch (error) {
      this.previewLoadError = error instanceof Error ? error.message : String(error);
      this.previewSourceStatus = `Preview error: ${this.previewLoadError}`;
      this.updatePreviewBadgeDom(preview);
    } finally {
      if (this.loadingPreviewSha === preview.sha256) {
        this.loadingPreviewSha = '';
      }
    }
  }

  private updatePreviewBadgeDom(preview: Preview3DMetadata): void {
    const badge = this.element.querySelector<HTMLElement>('[data-preview-meta]');
    if (badge) {
      const sourceText = this.previewSourceStatus || 'Ready';
      badge.textContent = `${sourceText} · ${preview.triangles.toLocaleString()} tris · rev ${preview.revision}`;
      badge.dataset.previewCacheHit =
        this.previewFromCache === null ? 'pending' : String(this.previewFromCache);
      badge.dataset.previewSha = preview.sha256;
    }
    const bar = this.element.querySelector<HTMLElement>('[data-preview-progress]');
    if (bar) {
      bar.style.width = `${this.previewFetchProgress}%`;
      bar.parentElement!.hidden = this.loadedPreviewSha === preview.sha256 || Boolean(this.previewLoadError);
    }
  }

  private updatePreviewEditControlsDom(): void {
    const state = this.optimisticEditState;
    this.element.querySelectorAll<HTMLButtonElement>('[data-preview-op]').forEach(btn => {
      const op = btn.dataset.previewOp;
      if (op === 'toggle_textures') btn.classList.toggle('is-active', state.textures);
      else if (op === 'toggle_wireframe') btn.classList.toggle('is-active', state.wireframe);
      else if (op === 'toggle_spin') btn.classList.toggle('is-active', state.spin);
      else if (op === 'auto_level') btn.classList.toggle('is-active', state.autoLeveled);
      else if (op === 'set_lighting') btn.classList.toggle('is-active', btn.dataset.lighting === state.lighting);
      else if (op === 'set_material') {
        if (btn.dataset.tint !== undefined) {
          const targetTint = btn.dataset.tint === '' ? null : btn.dataset.tint;
          btn.classList.toggle('is-active', (state.tintHex ?? null) === targetTint);
        } else {
          btn.classList.toggle('is-active', btn.dataset.material === state.materialPreset);
        }
      }
    });
    const orientReadout = this.element.querySelector<HTMLElement>('[data-preview-angles]');
    if (orientReadout) {
      orientReadout.textContent = `P ${Math.round(state.pitchDeg)}° · Y ${Math.round(state.yawDeg)}° · R ${Math.round(state.rollDeg)}°`;
    }
  }

  private async download(): Promise<void> {
    const device = this.device();
    const file = this.snapshot?.download;
    if (!device || !file || this.downloading) return;
    this.downloading = true;
    this.setMessage('Downloading current GLB…');
    try {
      const bytes = await ApiService.download(device, file, percent =>
        this.setMessage(`Downloading GLB · ${Math.round(percent)}%`),
      );
      if (this.device() !== device) return;
      const url = URL.createObjectURL(new Blob([bytes], { type: 'model/gltf-binary' }));
      const link = document.createElement('a');
      link.href = url;
      link.download = file.name;
      link.click();
      setTimeout(() => URL.revokeObjectURL(url), 60000);
      this.setMessage('GLB verified. Your browser now handles saving the download.');
    } catch (error) {
      this.setMessage(String(error));
    } finally {
      this.downloading = false;
    }
  }

  private enableActions(enabled: boolean): void {
    this.maskCanvas?.update({ disabled: !enabled || Boolean(this.snapshot?.busy) });
    this.element
      .querySelectorAll<HTMLButtonElement | HTMLInputElement | HTMLSelectElement>(
        'button[data-action],button[data-stage],button[data-save-prompt],button[data-preview-op],input[data-field],select[data-field]',
      )
      .forEach(input => {
        input.disabled =
          !enabled ||
          input.dataset.unavailable === 'true' ||
          Boolean(this.snapshot?.busy) ||
          (Boolean(input.dataset.action) && this.draftDirty);
      });
  }

  private setMessage(message: string): void {
    const status = this.element.querySelector('[role=status]');
    if (status) {
      status.textContent = message;
    } else {
      this.element.insertAdjacentHTML('beforeend', `<p class="workspace-status" role="status">${escape(message)}</p>`);
    }
  }

  private renderResultPreviewSection(workspace: WorkspaceSnapshot): string {
    if (workspace.stage !== 'Result') return '';
    if (workspace.preview3d) {
      const s = this.optimisticEditState;
      return `
        <section class="preview3d-card" aria-label="Compressed 3D Preview and Light Editing">
          <div class="preview3d-header">
            <span class="preview3d-title">3D Studio Preview</span>
            <span class="preview3d-meta" data-preview-meta="true" data-preview-cache-hit="${
              this.previewFromCache === null ? 'pending' : String(this.previewFromCache)
            }" data-preview-sha="${escape(workspace.preview3d.sha256)}">Loading…</span>
          </div>
          <div class="preview3d-progress-track" hidden><div class="preview3d-progress-bar" data-preview-progress="true" style="width: ${this.previewFetchProgress}%;"></div></div>
          <div id="preview3d-mount-slot" class="preview3d-mount-slot"></div>
          <div class="preview3d-subbar">
            <span class="preview3d-angles" data-preview-angles="true">P ${Math.round(s.pitchDeg)}° · Y ${Math.round(s.yawDeg)}° · R ${Math.round(s.rollDeg)}°</span>
            <button type="button" class="pill-chip" data-preview-reset-cam="true">Reset Camera</button>
          </div>
          <div class="preview3d-edit-groups">
            <div class="preview3d-edit-strip" role="toolbar" aria-label="Orientation light edits">
              <button type="button" class="edit-pill" data-preview-op="rotate_x" data-degrees="-15">Pitch -15°</button>
              <button type="button" class="edit-pill" data-preview-op="rotate_x" data-degrees="15">Pitch +15°</button>
              <button type="button" class="edit-pill" data-preview-op="rotate_y" data-degrees="-90">Yaw -90°</button>
              <button type="button" class="edit-pill" data-preview-op="rotate_y" data-degrees="90">Yaw +90°</button>
              <button type="button" class="edit-pill" data-preview-op="rotate_z" data-degrees="90">Roll 90°</button>
              <button type="button" class="edit-pill ${s.autoLeveled ? 'is-active' : ''}" data-preview-op="auto_level">Auto-Level</button>
              <button type="button" class="edit-pill" data-preview-op="reset_orientation">Reset</button>
            </div>
            <div class="preview3d-edit-strip" role="toolbar" aria-label="Look light edits">
              <button type="button" class="edit-pill ${s.textures ? 'is-active' : ''}" data-preview-op="toggle_textures">Textures</button>
              <button type="button" class="edit-pill ${s.wireframe ? 'is-active' : ''}" data-preview-op="toggle_wireframe">Wireframe</button>
              <button type="button" class="edit-pill ${s.spin ? 'is-active' : ''}" data-preview-op="toggle_spin">Spin</button>
              ${(['studio', 'soft', 'dramatic'] as const)
                .map(
                  preset =>
                    `<button type="button" class="edit-pill ${s.lighting === preset ? 'is-active' : ''}" data-preview-op="set_lighting" data-lighting="${preset}">${
                      preset[0].toUpperCase() + preset.slice(1)
                    }</button>`,
                )
                .join('')}
            </div>
            <div class="preview3d-edit-strip" role="toolbar" aria-label="Material and tint presets">
              ${(['original', 'clay', 'matte', 'gloss'] as const)
                .map(
                  mat =>
                    `<button type="button" class="edit-pill ${s.materialPreset === mat ? 'is-active' : ''}" data-preview-op="set_material" data-material="${mat}">${
                      mat[0].toUpperCase() + mat.slice(1)
                    }</button>`,
                )
                .join('')}
              ${TINT_SWATCHES.map(
                sw =>
                  `<button type="button" class="tint-swatch ${(s.tintHex ?? null) === sw.hex ? 'is-active' : ''}" data-preview-op="set_material" data-material="${escape(s.materialPreset)}" data-tint="${sw.hex ?? ''}" aria-label="Tint ${sw.label}" title="Tint ${sw.label}" style="--swatch-color: ${sw.hex ?? 'transparent'}"></button>`,
              ).join('')}
            </div>
          </div>
          <p class="preview3d-handoff-note">Light edits sync to desktop · Sculpt/CADFit on Desktop</p>
        </section>`;
    }

    const fallbackImg = workspace.inputs.find(input => input.selected)?.previewData;
    return fallbackImg
      ? `<img class="workspace-result-preview" src="${escape(fallbackImg)}" alt="Current desktop result preview">`
      : '';
  }

  private render(): void {
    const workspace = this.snapshot;
    if (!workspace) return;

    const openDetails = new Set(
      [...this.element.querySelectorAll('details[open]')].map(d => d.querySelector('summary')?.textContent),
    );

    const project = document.getElementById('current-project-summary');
    if (project) {
      project.innerHTML = `<h2>${escape(workspace.project || 'Untitled project')}</h2><p>${escape(workspace.mode)} · ${escape(workspace.stage)}</p><p>Review inputs, results and supported actions from Workspace.</p>`;
    }

    const activity = document.getElementById('activity-job');
    if (activity) {
      activity.hidden = !workspace.job;
      activity.innerHTML = workspace.job
        ? `<h2>${escape(workspace.project)}</h2><p>${escape(workspace.job.stage || workspace.job.state)}</p><p>${escape(workspace.job.error || '')}</p>${
            workspace.job.progress !== undefined
              ? `<progress max="1" value="${workspace.job.progress}"></progress>`
              : ''
          }`
        : '';
    }

    const maskAction = workspace.actions.find(action => action.id === 'mask_stroke');
    const fields = workspace.fields
      .map(
        field =>
          `<label class="workspace-field"><span>${escape(field.label)}</span>${
            field.readOnly
              ? `<strong>${escape(field.value)}</strong>`
              : field.options
                ? `<select data-field="${escape(field.id)}">${field.options
                    .map(
                      option =>
                        `<option value="${escape(option.id)}" ${option.id === field.value ? 'selected' : ''}>${escape(option.label)}</option>`,
                    )
                    .join('')}</select>`
                : typeof field.value === 'boolean'
                  ? `<input type="checkbox" data-field="${escape(field.id)}" ${field.value ? 'checked' : ''}>`
                  : `<input type="${typeof field.value === 'number' ? 'number' : 'text'}" data-field="${escape(field.id)}" value="${escape(field.value)}" min="${field.min ?? ''}" max="${field.max ?? ''}" step="${field.step ?? 'any'}">`
          }</label>`,
      )
      .join('');

    const modelField = workspace.fields.find(f => f.id === 'model' || f.id === 'modelId');
    const viewField = workspace.fields.find(f => f.id === 'view_mode' || f.id === 'viewMode');
    const batchField = workspace.fields.find(f => f.id === 'batch_mode' || f.id === 'batchMode');
    const photoField = workspace.fields.find(f => f.id === 'photogrammetry_mode' || f.id === 'photogrammetryMode');

    const activeModelLabel =
      modelField?.options?.find(o => o.id === modelField.value)?.label ??
      String(modelField?.value || (workspace.mode?.toLowerCase().includes('multi') ? 'Fusion 2.5' : 'Hunyuan3D 2.1'));
    const activeViewLabel =
      viewField?.options?.find(o => o.id === viewField.value)?.label ??
      VIEW_OPTIONS.find(v => v.id === viewField?.value)?.label ??
      'Auto';
    const activeToolLabel = photoField?.value
      ? 'Photogrammetry'
      : batchField?.value
        ? 'Batch'
        : activeViewLabel !== 'Auto' && activeViewLabel !== 'Auto (3/4)'
          ? activeViewLabel
          : 'Tools';

    const essentialIds = new Set(['model', 'modelId', 'octreeResolution', 'octree_resolution', 'resolution', 'view_mode']);
    const essentials = workspace.fields.filter(field => field.readOnly || essentialIds.has(field.id));
    const actions = workspace.actions.filter(
      action =>
        action.id !== 'mask_stroke' &&
        !action.id.startsWith('select:') &&
        !action.id.startsWith('include:') &&
        !action.id.startsWith('remove:'),
    );
    const button = (action: (typeof actions)[number], primary = false) =>
      `<button type="button" class="${primary ? 'btn-primary' : 'btn-secondary'}" data-action="${escape(action.id)}" data-unavailable="${!action.enabled}" ${
        !action.enabled ? 'disabled' : ''
      }>${escape(action.label)}</button>${!action.enabled && action.reason ? `<p class="action-reason">${escape(action.reason)}</p>` : ''}`;

    const tile = (input: WorkspaceSnapshot['inputs'][number]) =>
      `<article class="workspace-input ${input.selected ? 'is-selected' : ''}">
        ${
          input.previewData
            ? `<img src="${escape(input.previewData)}" alt="${escape(input.name)}" loading="lazy">`
            : '<div class="workspace-preview-error">Preview unavailable</div>'
        }
        <strong>${escape(input.name)}</strong>
        <p>${input.role === 'received' ? 'Received · not staged' : input.selected ? 'Staged / selected' : 'Not selected'}</p>
        ${
          input.role === 'received' && workspace.stage === 'Input'
            ? `<button type="button" class="btn-secondary" data-stage="${escape(input.id)}">Stage in workspace</button>`
            : ''
        }
        ${workspace.actions
          .filter(
            action =>
              action.id === `select:${input.id}` ||
              action.id === `include:${input.id}` ||
              action.id === `remove:${input.id}`,
          )
          .map(action => button(action))
          .join('')}
      </article>`;

    const composerHtml = renderPromptComposer({
      workspace,
      primaryAction: workspace.stage === 'Input' ? actions[0] : undefined,
      draftPrompt: this.draftPrompt,
      draftDirty: this.draftDirty,
      synchronized: this.synchronized,
      activeModelLabel,
      activeToolLabel,
      batchPromptMode: this.batchPromptMode,
      isBatchActive: Boolean(batchField?.value),
    });

    const maskSectionHtml = maskAction?.enabled
      ? `<section class="mask-card">
          <div class="card-title">
            <span>Mask Refinement</span>
            <button type="button" class="btn-secondary" data-toggle-mask="true">${this.maskOpen ? 'Hide Mask' : 'Refine Mask'}</button>
          </div>
          ${this.maskOpen ? '<div id="workspace-mask-slot"></div>' : '<p class="mask-hint">Tap Refine Mask for 1-finger paint/lasso and 2-finger pinch-zoom.</p>'}
        </section>`
      : '';

    const resultSectionHtml = this.renderResultPreviewSection(workspace);

    // Detach persistent hosts before replacing innerHTML so WebGL & Mask state stay alive!
    if (this.previewHost.parentElement) {
      this.previewHost.remove();
    }
    if (this.maskHost.parentElement) {
      this.maskHost.remove();
    }
    if (this.capture?.parentElement) {
      this.capture.remove();
    }

    this.element.innerHTML = `
      <div class="workspace-heading">
        <div>
          <h2>${escape(workspace.project || 'Workspace')}</h2>
          <p class="workspace-project">${escape(workspace.mode || 'Genie3D')} · ${escape(workspace.stage)}</p>
        </div>
        <button type="button" class="btn-secondary" data-refresh="true">Refresh</button>
      </div>
      ${resultSectionHtml}
      ${composerHtml}
      <div id="workspace-capture-slot"></div>
      ${
        workspace.stage !== 'Input' && workspace.inputs.some(input => input.role !== 'received')
          ? `<div class="workspace-inputs">${workspace.inputs
              .filter(input => input.role !== 'received')
              .map(tile)
              .join('')}</div>`
          : ''
      }
      ${maskSectionHtml}
      ${
        workspace.inputs.some(input => input.role === 'received')
          ? `<details open><summary>Received photos · not staged (${workspace.inputs.filter(i => i.role === 'received').length})</summary><div class="workspace-inputs">${workspace.inputs
              .filter(input => input.role === 'received')
              .map(tile)
              .join('')}</div></details>`
          : ''
      }
      ${
        essentials.length
          ? `<section class="workspace-essentials">${essentials
              .map(
                field =>
                  `<div><span>${escape(field.label)}</span><strong>${escape(
                    field.options?.find(option => option.id === field.value)?.label ?? field.value,
                  )}</strong></div>`,
              )
              .join('')}</section>`
          : ''
      }
      ${
        fields
          ? `<details><summary>${workspace.stage === 'Result' ? 'Export settings' : 'Generation settings'}</summary>${fields}</details>`
          : ''
      }
      ${
        workspace.job
          ? `<section class="workspace-job-card">
              <div class="card-title"><span>Desktop Job · ${escape(workspace.job.id)}</span><span>${
                workspace.job.progress !== undefined ? `${Math.round(workspace.job.progress * 100)}%` : escape(workspace.job.state)
              }</span></div>
              <p>${escape(workspace.job.stage || workspace.job.state)}</p>
              ${workspace.job.error ? `<p role="alert">${escape(workspace.job.error)}</p>` : ''}
              ${
                workspace.job.progress !== undefined
                  ? `<progress max="1" value="${workspace.job.progress}"></progress>`
                  : ''
              }
            </section>`
          : ''
      }
      ${
        workspace.download
          ? `<section class="workspace-download-card">
              <h3>Download to phone</h3>
              <p>${escape(workspace.download.name)} · ${(workspace.download.size / 1048576).toFixed(1)} MiB</p>
              <button type="button" class="btn-secondary" data-download="true">Save GLB to phone</button>
            </section>`
          : ''
      }
      ${workspace.notice ? `<p class="workspace-notice">${escape(workspace.notice)}</p>` : ''}
      ${workspace.stage !== 'Input' && actions[0] ? `<div class="workspace-primary">${button(actions[0], true)}</div>` : ''}
      ${
        actions.length > 1
          ? `<details><summary>More actions</summary><div class="more-actions-list">${actions
              .slice(1)
              .map(action => button(action))
              .join('')}</div></details>`
          : ''
      }
      <p class="workspace-status" role="status" aria-live="polite">Synchronized with desktop.</p>
    `;

    // Reattach persistent capture slot
    const captureSlot = this.element.querySelector('#workspace-capture-slot');
    if (captureSlot && this.capture) {
      captureSlot.append(this.capture);
      this.capture.hidden = workspace.stage !== 'Input';
    }

    // Reattach persistent 3D preview host
    const previewSlot = this.element.querySelector<HTMLElement>('#preview3d-mount-slot');
    if (previewSlot && workspace.stage === 'Result' && workspace.preview3d) {
      previewSlot.append(this.previewHost);
      void this.syncPreview3D(workspace.preview3d);
    }

    // Mount or update persistent touch mask canvas
    const maskSlot = this.element.querySelector<HTMLElement>('#workspace-mask-slot');
    const maskImage = workspace.inputs.find(input => input.selected)?.previewData || '';
    if (maskSlot && maskImage && this.maskOpen) {
      maskSlot.append(this.maskHost);
      if (this.maskSourceUrl !== maskImage || !this.maskCanvas) {
        this.maskSourceUrl = maskImage;
        this.maskCanvas = new TouchMaskCanvas(this.maskHost, {
          imageSrc: maskImage,
          disabled: this.sending || !this.synchronized,
          onStroke: stroke => {
            void this.send({
              type: 'workspace_action',
              action: 'mask_stroke',
              value: { points: stroke.points, erase: stroke.erase, radius: stroke.radius },
            });
          },
          onDone: () => {
            this.maskOpen = false;
            this.render();
          },
        });
      } else {
        this.maskCanvas.update({
          imageSrc: maskImage,
          disabled: this.sending || !this.synchronized,
        });
      }
    }

    this.element.querySelectorAll('details').forEach(details => {
      if (openDetails.has(details.querySelector('summary')?.textContent)) details.open = true;
    });
    this.enableActions(!this.sending && this.synchronized);
  }
}
