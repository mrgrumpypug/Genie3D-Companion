import type { WorkspaceAction, WorkspaceSnapshot } from '../../../../packages/pairing-client/workspace';
import { renderOmniboxBorder } from './omniboxBorder';

export const PROMPT_IDEAS: readonly string[] = [
  'Panda with a hat, miniature figurine, stylized clay 3D render',
  'Cartoon animated sea turtle, emerald shell, Pixar 3D aesthetic',
  'Cyberpunk robotic cat, glowing neon visor, hard-surface 3D asset',
  'Low-poly medieval castle on a floating island, game prop',
  'Majestic crystal dragon statue perched on obsidian rock, 3D sculpture',
  'Vintage brass pocket compass with intricate engravings, antique prop',
  'Chunky astronaut dog with bubble helmet, colorful vinyl toy 3D model',
  'Magic fantasy potion bottle with glowing spiral elixir, golden filigree',
  'Futuristic speeder bike with hovering thrusters, clean industrial design',
  'Cozy mossy treehouse with tiny glowing lanterns, detailed diorama',
];

const escapeHtml = (value: unknown): string =>
  String(value ?? '').replace(/[&<>"']/g, ch => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]!));

export interface PromptComposerOptions {
  workspace: WorkspaceSnapshot;
  primaryAction?: WorkspaceAction;
  draftPrompt: string;
  draftDirty: boolean;
  synchronized: boolean;
  activeModelLabel: string;
  activeToolLabel: string;
  batchPromptMode: 'auto' | 'manual';
  isBatchActive: boolean;
}

export function renderPromptComposer(opts: PromptComposerOptions): string {
  const { workspace, primaryAction, draftPrompt, draftDirty, synchronized, activeModelLabel, activeToolLabel, batchPromptMode, isBatchActive } = opts;
  const staged = workspace.inputs.filter(input => input.role !== 'received');
  const selectedCount = workspace.inputs.filter(input => input.selected).length;
  const isBusy = Boolean(workspace.busy || workspace.job?.state === 'running');
  const showChips = workspace.stage === 'Input' && !draftPrompt.trim();

  const mediaStrip =
    staged.length > 0
      ? `<div class="compact-inputs" role="list" aria-label="Staged inputs">${staged
          .map(input => {
            const select = workspace.actions.find(
              action => action.id === `select:${input.id}` || action.id === `include:${input.id}`,
            );
            const remove = workspace.actions.find(action => action.id === `remove:${input.id}`);
            const thumb = input.previewData
              ? `<img src="${escapeHtml(input.previewData)}" alt="${escapeHtml(input.name)}">`
              : '<span class="compact-preview-error" aria-hidden="true">▧</span>';
            return `<div class="compact-input ${input.selected ? 'is-selected' : ''}" role="listitem">
              <button type="button" class="compact-select" aria-label="${escapeHtml(input.name)}, ${input.selected ? 'selected' : 'not selected'}" ${
                select ? `data-action="${escapeHtml(select.id)}" data-unavailable="${!select.enabled}"` : 'disabled'
              }>${thumb}</button>
              ${
                remove
                  ? `<button type="button" class="compact-remove" data-action="${escapeHtml(remove.id)}" data-unavailable="${!remove.enabled}" aria-label="Remove ${escapeHtml(input.name)}"><span>×</span></button>`
                  : ''
              }
            </div>`;
          })
          .join('')}</div>`
      : '';

  const chips = showChips
    ? `<div class="prompt-chips" role="list" aria-label="Prompt suggestions">${PROMPT_IDEAS.map(
        idea =>
          `<button type="button" class="prompt-chip" data-prompt-idea="${escapeHtml(idea)}" role="listitem">${escapeHtml(idea)}</button>`,
      ).join('')}</div>`
    : '';

  const batchBar = isBatchActive
    ? `<div class="batch-prompt-toggle" role="group" aria-label="Batch prompt mode">
        <span>Batch prompt:</span>
        <button type="button" class="pill-chip ${batchPromptMode === 'auto' ? 'is-active' : ''}" data-batch-mode="auto">Auto</button>
        <button type="button" class="pill-chip ${batchPromptMode === 'manual' ? 'is-active' : ''}" data-batch-mode="manual">Manual</button>
      </div>`
    : '';

  const submitBtn = primaryAction
    ? `<button type="button" class="omnibox-submit-cta" data-action="${escapeHtml(primaryAction.id)}" data-unavailable="${!primaryAction.enabled}" ${
        !primaryAction.enabled || !synchronized ? 'disabled' : ''
      } aria-label="${escapeHtml(primaryAction.label)}" title="${escapeHtml(primaryAction.label)}">
        <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
          <path d="M12 19V5" />
          <path d="m5 12 7-7 7 7" />
        </svg>
      </button>`
    : '';

  return `<section class="genie-omnibox workspace-omnibox ${workspace.stage === 'Input' ? 'workspace-composer' : ''}" data-active="${isBusy ? 'true' : 'false'}">
    ${renderOmniboxBorder('workspace-omnibox')}
    <div class="omnibox-inner">
      <div class="omnibox-meta-row">
        <span class="omnibox-stage-label">${escapeHtml(workspace.stage === 'Input' ? 'Create 3D' : workspace.stage)}</span>
        <span class="omnibox-selected-count">${selectedCount} selected</span>
      </div>
      ${mediaStrip}
      ${
        workspace.stage === 'Input'
          ? `<label class="omnibox-prompt-label"><span class="sr-only">Prompt</span><textarea id="workspace-prompt-input" maxlength="4000" rows="2" placeholder="Describe your 3D object or add photos…">${escapeHtml(draftPrompt)}</textarea></label>`
          : workspace.prompt
            ? `<p class="omnibox-readonly-prompt">${escapeHtml(workspace.prompt)}</p>`
            : ''
      }
      ${chips}
      ${batchBar}
      <div class="omnibox-toolbar">
        <div class="omnibox-toolbar-left">
          <button type="button" class="omnibox-icon-pill" id="btn-omnibox-add" data-omnibox-add="true" aria-label="Add photos or desktop media" aria-haspopup="menu">+</button>
          <button type="button" class="omnibox-pill" id="btn-omnibox-tools" data-omnibox-tools="true" aria-haspopup="menu">
            <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><path d="M12 3v18M3 12h18"/></svg>
            <span>${escapeHtml(activeToolLabel)}</span>
          </button>
          <button type="button" class="omnibox-pill" id="btn-omnibox-model" data-omnibox-model="true" aria-haspopup="menu">
            <span>${escapeHtml(activeModelLabel)}</span>
            <svg viewBox="0 0 24 24" width="12" height="12" fill="none" stroke="currentColor" stroke-width="2.3" aria-hidden="true"><polyline points="6 9 12 15 18 9"/></svg>
          </button>
        </div>
        <div class="omnibox-toolbar-right">
          ${draftDirty && workspace.stage === 'Input' ? '<button type="button" class="btn-secondary omnibox-save-prompt" data-save-prompt="true">Save</button>' : ''}
          ${submitBtn}
        </div>
      </div>
    </div>
  </section>`;
}
