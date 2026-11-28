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

export type CascadeLevel = 'model' | 'instructions' | 'view';

export interface BottomSheetCallbacks {
  onFieldChange: (fieldId: string, value: string | number | boolean) => void;
  onAddChoice: (choice: 'camera' | 'library' | 'desktop_media') => void;
}

const escapeHtml = (value: unknown): string =>
  String(value ?? '').replace(/[&<>"']/g, ch => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]!));

export class BottomSheetCascade {
  private overlay: HTMLElement | null = null;
  private level: CascadeLevel = 'model';
  private sheetKind: 'cascade' | 'add' | 'tools' = 'cascade';
  private anchorRect: DOMRect | null = null;
  private snapshot: WorkspaceSnapshot | null = null;
  private keyListener: ((event: KeyboardEvent) => void) | null = null;

  constructor(private callbacks: BottomSheetCallbacks) {}

  public openCascade(snapshot: WorkspaceSnapshot, anchorEl?: HTMLElement | null, startLevel: CascadeLevel = 'model'): void {
    this.snapshot = snapshot;
    this.sheetKind = 'cascade';
    this.level = startLevel;
    this.anchorRect = anchorEl ? anchorEl.getBoundingClientRect() : null;
    this.mount();
  }

  public openTools(snapshot: WorkspaceSnapshot, anchorEl?: HTMLElement | null): void {
    this.snapshot = snapshot;
    this.sheetKind = 'tools';
    this.anchorRect = anchorEl ? anchorEl.getBoundingClientRect() : null;
    this.mount();
  }

  public openAddMenu(anchorEl?: HTMLElement | null): void {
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
        if (this.sheetKind === 'cascade' && this.level !== 'model') {
          this.level = this.level === 'view' ? 'instructions' : 'model';
          this.renderSheetBody();
        } else {
          this.close();
        }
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
      panel.setAttribute('aria-label', 'Add media');
      panel.innerHTML = `
        <div class="cascade-header">
          <span class="cascade-kicker">ADD MEDIA</span>
          <button type="button" class="cascade-close-btn" data-cascade-close="true" aria-label="Close">×</button>
        </div>
        <div class="cascade-rows">
          <button type="button" class="cascade-row" data-add-choice="camera">
            <span class="omnibox-popup-icon" aria-hidden="true">⌖</span>
            <span class="cascade-row-text"><strong>Take Photo</strong><small>Open camera or capture frame</small></span>
          </button>
          <button type="button" class="cascade-row" data-add-choice="library">
            <span class="omnibox-popup-icon" aria-hidden="true">▣</span>
            <span class="cascade-row-text"><strong>Photo Library</strong><small>Choose photos (compressed 1600px default)</small></span>
          </button>
          <button type="button" class="cascade-row" data-add-choice="desktop_media">
            <span class="omnibox-popup-icon" aria-hidden="true">▤</span>
            <span class="cascade-row-text"><strong>Desktop Media Library</strong><small>Browse synced desktop project media</small></span>
          </button>
        </div>`;
      panel.querySelectorAll<HTMLButtonElement>('[data-add-choice]').forEach(btn => {
        btn.addEventListener('click', () => {
          const choice = btn.dataset.addChoice as 'camera' | 'library' | 'desktop_media';
          this.close();
          this.callbacks.onAddChoice(choice);
        });
      });
      return;
    }

    const snap = this.snapshot;
    if (!snap) return;

    if (this.sheetKind === 'tools') {
      panel.setAttribute('aria-label', 'Workspace tools');
      const batchField = this.findField(['batch_mode', 'batchMode']);
      const photoField = this.findField(['photogrammetry_mode', 'photogrammetryMode', 'multi_view']);
      const settingFields = snap.fields.filter(
        f => !['model', 'modelId', 'view_mode', 'viewMode', 'batch_mode', 'batchMode', 'photogrammetry_mode', 'photogrammetryMode'].includes(f.id),
      );
      panel.innerHTML = `
        <div class="cascade-header">
          <span class="cascade-kicker">TOOLS &amp; MODE</span>
          <button type="button" class="cascade-close-btn" data-cascade-close="true" aria-label="Close">×</button>
        </div>
        <div class="cascade-rows">
          ${
            batchField
              ? `<label class="cascade-toggle-row">
                  <span class="cascade-row-text"><strong>${escapeHtml(batchField.label)}</strong><small>Generate multiple prompts in queue</small></span>
                  <input type="checkbox" data-cascade-field="${escapeHtml(batchField.id)}" ${batchField.value ? 'checked' : ''} ${batchField.readOnly ? 'disabled' : ''}>
                </label>`
              : ''
          }
          ${
            photoField
              ? `<label class="cascade-toggle-row">
                  <span class="cascade-row-text"><strong>${escapeHtml(photoField.label)}</strong><small>Multi-angle photogrammetry / Fusion intake</small></span>
                  <input type="checkbox" data-cascade-field="${escapeHtml(photoField.id)}" ${photoField.value ? 'checked' : ''} ${photoField.readOnly ? 'disabled' : ''}>
                </label>`
              : ''
          }
          ${settingFields
            .map(
              f => `<label class="cascade-field-row">
                <span>${escapeHtml(f.label)}</span>
                ${
                  f.readOnly
                    ? `<strong>${escapeHtml(f.value)}</strong>`
                    : f.options
                      ? `<select data-cascade-field="${escapeHtml(f.id)}">${f.options.map(o => `<option value="${escapeHtml(o.id)}" ${o.id === f.value ? 'selected' : ''}>${escapeHtml(o.label)}</option>`).join('')}</select>`
                      : typeof f.value === 'boolean'
                        ? `<input type="checkbox" data-cascade-field="${escapeHtml(f.id)}" ${f.value ? 'checked' : ''}>`
                        : `<input type="${typeof f.value === 'number' ? 'number' : 'text'}" data-cascade-field="${escapeHtml(f.id)}" value="${escapeHtml(f.value)}" min="${f.min ?? ''}" max="${f.max ?? ''}" step="${f.step ?? 'any'}">`
                }
              </label>`,
            )
            .join('')}
        </div>`;
      this.bindFieldInputs(panel, snap);
      return;
    }

    // Stacked Cascade: Model -> Instructions -> View
    const modelField = this.findField(['model', 'modelId']);
    const viewField = this.findField(['view_mode', 'viewMode']);
    const activeView = String(viewField?.value ?? 'auto');
    const viewOptions = viewField?.options?.length ? viewField.options : VIEW_OPTIONS;

    if (this.level === 'model') {
      panel.setAttribute('aria-label', 'Model selection');
      const modelOptions = modelField?.options?.length
        ? modelField.options
        : [{ id: String(modelField?.value || 'hunyuan3d-2.1'), label: String(modelField?.value || 'Hunyuan3D 2.1') }];
      panel.innerHTML = `
        <div class="cascade-header">
          <span class="cascade-kicker">${escapeHtml(snap.mode?.toLowerCase().includes('multi') ? '3D RECONSTRUCTION' : 'MODEL')}</span>
          <button type="button" class="cascade-close-btn" data-cascade-close="true" aria-label="Close">×</button>
        </div>
        <div class="cascade-rows">
          ${modelOptions
            .map(opt => {
              const selected = String(modelField?.value ?? modelOptions[0].id) === opt.id;
              return `<button type="button" class="cascade-row ${selected ? 'is-selected' : ''}" data-select-model="${escapeHtml(opt.id)}" ${modelField?.readOnly ? 'aria-disabled="true"' : ''}>
                <span>${escapeHtml(opt.label)}</span>
                <span class="cascade-row-meta">${selected ? '✓' : ''}</span>
              </button>`;
            })
            .join('')}
          <button type="button" class="cascade-row cascade-drill-row" data-drill="instructions">
            <span>Instructions</span>
            <span class="cascade-chevron" aria-hidden="true">›</span>
          </button>
        </div>`;
      panel.querySelectorAll<HTMLButtonElement>('[data-select-model]').forEach(btn => {
        btn.addEventListener('click', () => {
          if (modelField && !modelField.readOnly) {
            this.callbacks.onFieldChange(modelField.id, btn.dataset.selectModel!);
          }
          this.close();
        });
      });
      panel.querySelector('[data-drill="instructions"]')?.addEventListener('click', () => {
        this.level = 'instructions';
        this.renderSheetBody();
      });
      return;
    }

    if (this.level === 'instructions') {
      panel.setAttribute('aria-label', 'Instructions');
      const currentViewLabel = viewOptions.find(o => o.id === activeView)?.label ?? activeView;
      panel.innerHTML = `
        <div class="cascade-header">
          <button type="button" class="cascade-back-btn" data-back="model">‹ Back</button>
          <span class="cascade-kicker">INSTRUCTIONS</span>
          <button type="button" class="cascade-close-btn" data-cascade-close="true" aria-label="Close">×</button>
        </div>
        <div class="cascade-rows">
          <button type="button" class="cascade-row cascade-drill-row" data-drill="view">
            <span class="cascade-row-text"><strong>View</strong><small>${escapeHtml(currentViewLabel)}</small></span>
            <span class="cascade-chevron" aria-hidden="true">›</span>
          </button>
          <button type="button" class="cascade-row" disabled>
            <span class="cascade-row-text"><strong>Custom Instructions</strong><small>Desktop-managed preset</small></span>
          </button>
        </div>`;
      panel.querySelector('[data-back="model"]')?.addEventListener('click', () => {
        this.level = 'model';
        this.renderSheetBody();
      });
      panel.querySelector('[data-drill="view"]')?.addEventListener('click', () => {
        this.level = 'view';
        this.renderSheetBody();
      });
      return;
    }

    // level === 'view'
    panel.setAttribute('aria-label', 'View angle');
    panel.innerHTML = `
      <div class="cascade-header">
        <button type="button" class="cascade-back-btn" data-back="instructions">‹ Back</button>
        <span class="cascade-kicker">VIEW</span>
        <button type="button" class="cascade-close-btn" data-cascade-close="true" aria-label="Close">×</button>
      </div>
      <div class="cascade-rows">
        ${viewOptions
          .map(opt => {
            const selected = activeView === opt.id;
            const desc = 'desc' in opt ? opt.desc : VIEW_OPTIONS.find(v => v.id === opt.id)?.desc;
            return `<button type="button" class="cascade-row ${selected ? 'is-selected' : ''}" data-select-view="${escapeHtml(opt.id)}">
              <span class="cascade-row-text"><strong>${escapeHtml(opt.label)}</strong>${desc ? `<small>${escapeHtml(desc)}</small>` : ''}</span>
              <span class="cascade-row-meta">${selected ? '✓' : ''}</span>
            </button>`;
          })
          .join('')}
      </div>`;
    panel.querySelector('[data-back="instructions"]')?.addEventListener('click', () => {
      this.level = 'instructions';
      this.renderSheetBody();
    });
    panel.querySelectorAll<HTMLButtonElement>('[data-select-view]').forEach(btn => {
      btn.addEventListener('click', () => {
        const fieldId = viewField?.id || 'view_mode';
        this.callbacks.onFieldChange(fieldId, btn.dataset.selectView!);
        this.close();
      });
    });
  }

  private bindFieldInputs(panel: HTMLElement, snap: WorkspaceSnapshot): void {
    panel.querySelectorAll<HTMLInputElement | HTMLSelectElement>('[data-cascade-field]').forEach(el => {
      el.addEventListener('change', () => {
        const fieldId = el.dataset.cascadeField!;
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
