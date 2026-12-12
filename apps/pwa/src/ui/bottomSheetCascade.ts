import type { WorkspaceField, WorkspaceSnapshot } from '../../../../packages/pairing-client/workspace';

export interface ViewOption {
  id: string;
  label: string;
  desc: string;
}

export const VIEW_OPTIONS: readonly ViewOption[] = [
  { id: 'auto', label: 'Auto (3/4)', desc: 'Geometric 3/4 reconstruction angle' },
  { id: 'three_quarter', label: 'Front 3/4', desc: 'Controlled 35° front three-quarter view' },
  { id: 'front', label: 'Front', desc: 'Orthographic direct frontal view' },
  { id: 'side', label: 'Side Profile', desc: 'Orthographic lateral profile view' },
  { id: 'rear_three_quarter', label: 'Rear 3/4', desc: 'Controlled 145° rear three-quarter view' },
];

export interface BottomSheetCallbacks {
  onFieldChange: (fieldId: string, value: string | number | boolean) => void;
  onAddChoice: (choice: 'library' | 'files' | 'desktop_media') => void;
}

const escapeHtml = (value: unknown): string =>
  String(value ?? '').replace(/[&<>"']/g, ch => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]!));

export class BottomSheetCascade {
  private overlay: HTMLElement | null = null;
  private sheetKind: 'options' | 'add' = 'options';
  private anchorRect: DOMRect | null = null;
  private snapshot: WorkspaceSnapshot | null = null;
  private keyListener: ((event: KeyboardEvent) => void) | null = null;

  constructor(private callbacks: BottomSheetCallbacks) {}

  public openOptions(snapshot: WorkspaceSnapshot, anchorEl?: HTMLElement | null): void {
    this.snapshot = snapshot;
    this.sheetKind = 'options';
    this.anchorRect = anchorEl ? anchorEl.getBoundingClientRect() : null;
    this.mount();
  }

  public openAddMenu(anchorEl?: HTMLElement | null, snapshot?: WorkspaceSnapshot): void {
    this.snapshot = snapshot ?? null;
    this.sheetKind = 'add';
    this.anchorRect = anchorEl ? anchorEl.getBoundingClientRect() : null;
    this.mount();
  }

  public updateSnapshot(snapshot: WorkspaceSnapshot): void {
    this.snapshot = snapshot;
    if (this.overlay && this.sheetKind !== 'add') {
      this.renderSheetBody();
    }
  }

  public close(): void {
    if (this.keyListener) {
      window.removeEventListener('keydown', this.keyListener);
      this.keyListener = null;
    }
    this.overlay?.remove();
    this.overlay = null;
  }

  private isTablet(): boolean {
    return typeof window !== 'undefined' && window.innerWidth >= 768;
  }

  private mount(): void {
    this.close();
    const overlay = document.createElement('div');
    overlay.className = `cascade-overlay ${this.isTablet() ? 'is-popover' : 'is-sheet'}`;
    overlay.setAttribute('role', 'dialog');
    overlay.setAttribute('aria-modal', 'true');
    overlay.innerHTML = `<div class="cascade-backdrop" data-cascade-close="true"></div><div class="cascade-panel popup-glass-surface" data-cascade-panel="true"></div>`;

    overlay.addEventListener('click', event => {
      const target = event.target as HTMLElement;
      if (target.dataset.cascadeClose === 'true') {
        this.close();
      }
    });

    this.keyListener = event => {
      if (event.key === 'Escape') {
        event.preventDefault();
        this.close();
      }
    };
    window.addEventListener('keydown', this.keyListener);

    document.body.appendChild(overlay);
    this.overlay = overlay;
    this.renderSheetBody();
    this.positionPanel();
  }

  private positionPanel(): void {
    if (!this.overlay) return;
    const panel = this.overlay.querySelector<HTMLElement>('[data-cascade-panel]');
    if (!panel) return;
    if (!this.isTablet() || !this.anchorRect) {
      panel.style.left = '';
      panel.style.top = '';
      panel.style.width = '';
      return;
    }
    const width = 280;
    const vw = window.innerWidth;
    const vh = window.innerHeight;
    const left = Math.max(12, Math.min(this.anchorRect.left, vw - width - 12));
    const preferTop = this.anchorRect.top > vh * 0.45;
    panel.style.width = `${width}px`;
    panel.style.left = `${left}px`;
    if (preferTop) {
      panel.style.bottom = `${Math.max(12, vh - this.anchorRect.top + 8)}px`;
      panel.style.top = 'auto';
    } else {
      panel.style.top = `${Math.min(vh - 200, this.anchorRect.bottom + 8)}px`;
      panel.style.bottom = 'auto';
    }
  }

  private findField(ids: string[]): WorkspaceField | undefined {
    return this.snapshot?.fields.find(f => ids.includes(f.id));
  }

  private renderSheetBody(): void {
    const panel = this.overlay?.querySelector<HTMLElement>('[data-cascade-panel]');
    if (!panel) return;

    if (this.sheetKind === 'add') {
      panel.setAttribute('aria-label', 'Add input');
      panel.innerHTML = `
        <div class="cascade-header">
          <span class="cascade-kicker">Add input</span>
          <button type="button" class="cascade-close-btn" data-cascade-close="true" aria-label="Close">×</button>
        </div>
        <div class="cascade-rows">
          <button type="button" class="cascade-row" data-add-choice="library">
            <span class="omnibox-popup-icon" aria-hidden="true">▣</span>
            <span class="cascade-row-text"><strong>Photos</strong></span>
          </button>
          <button type="button" class="cascade-row" data-add-choice="files">
            <span class="omnibox-popup-icon" aria-hidden="true">▤</span>
            <span class="cascade-row-text"><strong>Files</strong><small>Browse for images</small></span>
          </button>
          ${this.snapshot ? `<button type="button" class="cascade-row" data-add-choice="desktop_media">
            <span class="omnibox-popup-icon" aria-hidden="true">▤</span>
            <span class="cascade-row-text"><strong>Desktop Media</strong><small>Choose from your paired desktop</small></span>
          </button>` : ''}
        </div>`;
      panel.querySelectorAll<HTMLButtonElement>('[data-add-choice]').forEach(btn => {
        btn.addEventListener('click', () => {
          const choice = btn.dataset.addChoice as 'library' | 'files' | 'desktop_media';
          this.close();
          this.callbacks.onAddChoice(choice);
        });
      });
      return;
    }

    const snap = this.snapshot;
    if (!snap) return;

    const inputStage = snap.stage === 'Input';
    const title = inputStage ? 'Options' : 'Settings';
    const model = this.findField(['model', 'modelId']);
    const view = this.findField(['view_mode', 'viewMode']);
    const tool = this.findField(['tool']);
    const legacyTools = snap.fields.filter(field => ['batch_mode', 'photogrammetry_mode', 'cookie_cutter_mode'].includes(field.id));
    const activeTool = tool?.options?.length ? String(tool.value) : legacyTools.find(field => field.value === true)?.id ?? 'standard';
    const availableTools = tool?.options?.length ? tool.options : legacyTools.length
      ? [{ id: 'standard', label: 'Standard' }, ...legacyTools.filter(field => !field.readOnly).map(field => ({ id: field.id, label: field.label }))]
      : [];
    const select = (label: string, id: string, value: unknown, options: readonly {id: string; label: string}[], disabled: boolean) =>
      `<label class="cascade-field-row"><span>${escapeHtml(label)}</span>
        <select data-cascade-field="${escapeHtml(id)}" ${disabled ? 'disabled' : ''}>
          ${options.map(option => `<option value="${escapeHtml(option.id)}" ${option.id === value ? 'selected' : ''}>${escapeHtml(option.label)}</option>`).join('')}
        </select></label>`;
    const stageFields = snap.fields.filter(field => field.id !== 'session_mode');
    const rows = inputStage ? [
      model?.options?.length
        ? select('Model', model.id, model.value, model.options, Boolean(model.readOnly))
        : `<div class="cascade-field-row"><span>Model</span><strong>${escapeHtml(model?.value || 'Desktop active')}</strong></div>`,
      availableTools.length ? select('Mode', 'alpha-mode', activeTool, availableTools, Boolean(tool?.readOnly)) : '',
      view ? select('View', view.id, view.value, view.options?.length ? view.options : VIEW_OPTIONS, Boolean(view.readOnly)) : '',
    ] : stageFields.map(field => {
      if (field.options?.length) return select(field.label, field.id, field.value, field.options, Boolean(field.readOnly));
      const value = typeof field.value === 'boolean'
        ? `<input type="checkbox" data-cascade-field="${escapeHtml(field.id)}" ${field.value ? 'checked' : ''}>`
        : `<input type="${typeof field.value === 'number' ? 'number' : 'text'}" data-cascade-field="${escapeHtml(field.id)}" value="${escapeHtml(field.value)}" min="${field.min ?? ''}" max="${field.max ?? ''}" step="${field.step ?? 'any'}">`;
      return `<label class="cascade-field-row"><span>${escapeHtml(field.label)}</span>${field.readOnly ? `<strong>${escapeHtml(field.value)}</strong>` : value}</label>`;
    });
    panel.setAttribute('aria-label', title);
    panel.innerHTML = `<div class="cascade-header"><span class="cascade-kicker">${title}</span>
      <button type="button" class="cascade-close-btn" data-cascade-close="true" aria-label="Done">✓</button></div>
      <div class="cascade-rows">${rows.join('')}</div>`;
    this.bindFieldInputs(panel, snap, value => {
      if (tool?.options?.length) this.callbacks.onFieldChange(tool.id, value);
      else if (value !== 'standard') this.callbacks.onFieldChange(value, true);
      else if (activeTool !== 'standard') this.callbacks.onFieldChange(activeTool, false);
    });
  }

  private bindFieldInputs(panel: HTMLElement, snap: WorkspaceSnapshot, chooseMode: (id: string) => void): void {
    panel.querySelectorAll<HTMLInputElement | HTMLSelectElement>('[data-cascade-field]').forEach(el => {
      el.addEventListener('change', () => {
        const fieldId = el.dataset.cascadeField!;
        if (fieldId === 'alpha-mode') { chooseMode(el.value); return; }
        const field = snap.fields.find(f => f.id === fieldId);
        const value =
          typeof field?.value === 'boolean'
            ? (el as HTMLInputElement).checked
            : typeof field?.value === 'number'
              ? Number(el.value)
              : el.value;
        this.callbacks.onFieldChange(fieldId, value);
      });
    });
  }
}
