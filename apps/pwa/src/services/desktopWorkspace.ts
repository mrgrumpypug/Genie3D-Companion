import { ApiService } from '../services/api';
import type { PairedDeviceRecord } from '../types';
import type { WorkspaceCommand, WorkspaceSnapshot } from '../../../../packages/pairing-client/workspace';
const escape = (value: unknown) => String(value ?? '').replace(/[&<>"']/g, char => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]!);
export class DesktopWorkspace {
  private capture = document.getElementById('workspace-capture');
  private snapshot?: WorkspaceSnapshot;
  private incoming?: WorkspaceSnapshot;
  private maskErase = false;
  private draftDirty = false;
  private epoch = 0;
  private downloading = false;
  private loading = false;
  private sending = false;
  private synchronized = false;
  private deviceId = '';
  constructor(private element: HTMLElement, private device: () => PairedDeviceRecord | null, private connected: () => boolean) {
    this.element.innerHTML = '<div class="workspace-heading"><h2>Workspace</h2></div><p>Connect to review the current desktop project, inputs and settings.</p>';
    window.setInterval(() => void this.refresh(), 2500);
    this.element.addEventListener('click', event => {
      const target = (event.target as HTMLElement).closest<HTMLButtonElement>('button');
      if (!target) return;
      if (target.dataset.refresh) { this.draftDirty = false; this.snapshot = this.incoming || this.snapshot; this.incoming = undefined; this.render(); void this.refresh(); }
      if (target.dataset.download) void this.download();
      if (target.dataset.action) void this.send({ type: 'workspace_action', action: target.dataset.action });
      if (target.dataset.stage) void this.send({ type: 'workspace_edit', field: 'stage_received', value: target.dataset.stage });
      if (target.dataset.savePrompt) void this.send({ type: 'workspace_edit', field: 'prompt', value: this.element.querySelector<HTMLTextAreaElement>('textarea')?.value || '' });
    });
    this.element.addEventListener('input', event => { if ((event.target as HTMLElement).tagName === 'TEXTAREA') { this.draftDirty = true; const save = this.element.querySelector<HTMLButtonElement>('[data-save-prompt]'); if (save) save.hidden = false; this.enableActions(this.synchronized); } });
    this.element.addEventListener('change', event => {
      const input = event.target as HTMLInputElement;
      if (input.id === 'mask-erase') this.maskErase = input.checked;
      if (input.dataset.field && this.snapshot) {
        const field = this.snapshot.fields.find(field => field.id === input.dataset.field);
        void this.send({ type: 'workspace_edit', field: input.dataset.field, value: typeof field?.value === 'boolean' ? input.checked : typeof field?.value === 'number' ? Number(input.value) : input.value });
      }
    });
  }
  async refresh() {
    if (this.loading || this.sending || this.downloading) return;
    const device = this.device();
    if (!device || !this.connected()) { this.synchronized = false; this.setMessage(device ? 'Connection lost. Desktop work may still be running. Reconnect to synchronize.' : 'Pair with your Genie3D desktop to review its workspace.'); this.enableActions(false); return; }
    if (this.deviceId !== device.deviceId) { this.snapshot = undefined; this.incoming = undefined; this.deviceId = device.deviceId; }
    const epoch = this.epoch;
    this.loading = true;
    try {
      const reply = await ApiService.workspace(device);
      if (epoch !== this.epoch || this.device()?.deviceId !== device.deviceId || !this.connected()) return;
      this.synchronized = true;
      const focused = this.element.contains(document.activeElement) && ['INPUT', 'TEXTAREA', 'SELECT'].includes(document.activeElement?.tagName || '');
      if ((focused || this.draftDirty) && this.snapshot && reply.workspace.revision !== this.snapshot.revision) { this.incoming = reply.workspace; this.setMessage('Desktop changed. Your edit is preserved; refresh and review before applying it.'); }
      else if (reply.workspace.revision !== this.snapshot?.revision || this.incoming) { this.snapshot = reply.workspace; this.incoming = undefined; this.render(); }
      this.enableActions(true);
    } catch (error) { this.synchronized = false; this.setMessage(String(error)); this.enableActions(false); }
    finally { this.loading = false; }
  }
  private async send(command: WorkspaceCommand) {
    const device = this.device(), workspace = this.snapshot;
    if (!device || !workspace || this.sending || !this.synchronized || !this.connected()) return;
    if (command.type === 'workspace_action' && this.draftDirty) { this.setMessage('Save your prompt before continuing.'); return; }
    this.epoch++;
    this.sending = true; this.enableActions(false); this.setMessage('Awaiting desktop acknowledgement…');
    try {
      const reply = await ApiService.workspace(device, { ...command, revision: workspace.revision, operationId: crypto.randomUUID(), selectedIds: workspace.inputs.filter(input => input.selected).map(input => input.id) });
      if (this.device()?.deviceId !== device.deviceId) return;
      if (reply.conflict) { this.incoming = reply.workspace; this.setMessage(reply.message || 'Workspace changed. Refresh and review; your edit has not been applied.'); }
      else { this.draftDirty = false; this.snapshot = reply.workspace; this.incoming = undefined; this.render(); this.setMessage(reply.pending ? 'Desktop accepted; operation is running.' : 'Desktop acknowledged.'); }
    } catch (error) { this.synchronized = false; this.setMessage(`${String(error)} Refresh before trying another operation. An interrupted request may have reached desktop.`); }
    finally { this.sending = false; this.enableActions(this.synchronized); }
  }
  private async download() {
    const device = this.device(), file = this.snapshot?.download;
    if (!device || !file || this.downloading) return;
    this.downloading = true; this.setMessage('Downloading current GLB…');
    try {
      const bytes = await ApiService.download(device, file, percent => this.setMessage(`Downloading GLB · ${Math.round(percent)}%`));
      const url = URL.createObjectURL(new Blob([bytes], { type: 'model/gltf-binary' }));
      const link = document.createElement('a'); link.href = url; link.download = file.name; link.click(); setTimeout(() => URL.revokeObjectURL(url), 60000);
      this.setMessage('GLB verified. Your browser now handles saving the download.');
    } catch (error) { this.setMessage(String(error)); }
    finally { this.downloading = false; }
  }
  private enableActions(enabled: boolean) { this.element.querySelectorAll<HTMLButtonElement | HTMLInputElement | HTMLSelectElement>('button[data-action],button[data-stage],button[data-save-prompt],input[data-field],select[data-field]').forEach(input => { input.disabled = !enabled || input.dataset.unavailable === 'true' || Boolean(this.snapshot?.busy) || (Boolean(input.dataset.action) && this.draftDirty); }); }
  private setMessage(message: string) { const status = this.element.querySelector('[role=status]'); if (status) status.textContent = message; else this.element.insertAdjacentHTML('beforeend', `<p role="status">${escape(message)}</p>`); }
  private render() {
    const workspace = this.snapshot; if (!workspace) return;
    const openDetails = new Set([...this.element.querySelectorAll('details[open]')].map(details => details.querySelector('summary')?.textContent));
    const project = document.getElementById('current-project-summary'); if (project) project.innerHTML = `<h2>${escape(workspace.project || 'Untitled project')}</h2><p>${escape(workspace.mode)} · ${escape(workspace.stage)}</p><p>Review inputs, results and supported actions from Home.</p>`;
    const activity = document.getElementById('activity-job');
    if (activity) { activity.hidden = !workspace.job; activity.innerHTML = workspace.job ? `<h2>${escape(workspace.project)}</h2><p>${escape(workspace.job.stage || workspace.job.state)}</p><p>${escape(workspace.job.error || '')}</p>${workspace.job.progress !== undefined ? `<progress max="1" value="${workspace.job.progress}"></progress>` : ''}` : ''; }
    const mask = workspace.actions.find(action => action.id === 'mask_stroke');
    const fields = workspace.fields.map(field => `<label class="workspace-field">${escape(field.label)}${field.readOnly ? `<span>${escape(field.value)}</span>` : field.options ? `<select data-field="${escape(field.id)}">${field.options.map(option => `<option value="${escape(option.id)}" ${option.id === field.value ? 'selected' : ''}>${escape(option.label)}</option>`).join('')}</select>` : typeof field.value === 'boolean' ? `<input type="checkbox" data-field="${escape(field.id)}" ${field.value ? 'checked' : ''}>` : `<input type="${typeof field.value === 'number' ? 'number' : 'text'}" data-field="${escape(field.id)}" value="${escape(field.value)}" min="${field.min ?? ''}" max="${field.max ?? ''}" step="${field.step ?? 'any'}">`}</label>`).join('');
    const essentialIds = new Set(['model', 'modelId', 'octreeResolution', 'octree_resolution', 'resolution']);
    const essentials = workspace.fields.filter(field => field.readOnly || essentialIds.has(field.id));
    const actions = workspace.actions.filter(action => action.id !== 'mask_stroke' && !action.id.startsWith('select:') && !action.id.startsWith('include:') && !action.id.startsWith('remove:'));
    const button = (action: typeof actions[number], primary = false) => `<button class="${primary ? 'btn-primary' : 'btn-secondary'}" data-action="${escape(action.id)}" data-unavailable="${!action.enabled}" ${!action.enabled ? 'disabled' : ''}>${escape(action.label)}</button>${!action.enabled && action.reason ? `<p>${escape(action.reason)}</p>` : ''}`;
    const tile = (input: WorkspaceSnapshot['inputs'][number]) => `<article class="workspace-input ${input.selected ? 'is-selected' : ''}">${input.previewData ? `<img src="${escape(input.previewData)}" alt="${escape(input.name)}" loading="lazy">` : '<div class="workspace-preview-error">Preview unavailable</div>'}<strong>${escape(input.name)}</strong><p>${input.role === 'received' ? 'Received · not staged' : input.selected ? 'Staged / selected' : 'Not selected'}</p>${input.role === 'received' && workspace.stage === 'Input' ? `<button class="btn-secondary" data-stage="${escape(input.id)}">Stage in workspace</button>` : ''}${workspace.actions.filter(action => action.id === `select:${input.id}` || action.id === `include:${input.id}` || action.id === `remove:${input.id}`).map(action => button(action)).join('')}</article>`;
    const compactTile = (input: WorkspaceSnapshot['inputs'][number]) => {
      const select = workspace.actions.find(action => action.id === `select:${input.id}` || action.id === `include:${input.id}`);
      const remove = workspace.actions.find(action => action.id === `remove:${input.id}`);
      const image = input.previewData ? `<img src="${escape(input.previewData)}" alt="">` : '<span class="compact-preview-error" aria-hidden="true">▧</span>';
      return `<div class="compact-input ${input.selected ? 'is-selected' : ''}"><button class="compact-select" aria-label="${escape(input.name)}, ${input.selected ? 'selected' : 'not selected'}" ${select ? `data-action="${escape(select.id)}" data-unavailable="${!select.enabled}"` : 'disabled'}>${image}</button>${remove ? `<button class="compact-remove" data-action="${escape(remove.id)}" data-unavailable="${!remove.enabled}" aria-label="Remove ${escape(input.name)}">×</button>` : ''}</div>`;
    };
    this.element.innerHTML = `<div class="workspace-heading"><h2>Workspace</h2><button class="btn-secondary" data-refresh="true">Refresh</button></div><p class="workspace-project">${escape(workspace.project || 'Untitled project')} · Current desktop project</p><div class="workspace-context"><span>${escape(workspace.mode)}</span><span>${escape(workspace.stage)}</span></div><section class="workspace-omnibox ${workspace.stage === 'Input' ? 'workspace-composer' : ''}"><div class="card-title"><span>${escape(workspace.stage === 'Input' ? 'Desktop omnibox' : workspace.stage === 'Result' ? 'Result' : workspace.stage)}</span><span>${workspace.inputs.filter(input => input.selected).length} selected</span></div>
      ${workspace.stage === 'Input' && workspace.inputs.some(input => input.role !== 'received') ? `<div class="compact-inputs">${workspace.inputs.filter(input => input.role !== 'received').map(compactTile).join('')}</div>` : ''}
      ${workspace.stage === 'Input' ? `<label>Prompt<textarea maxlength="4000" rows="3">${escape(workspace.prompt)}</textarea></label><button class="btn-secondary" data-save-prompt="true" hidden>Save prompt</button>` : workspace.prompt ? `<p>${escape(workspace.prompt)}</p>` : ''}
      ${workspace.stage === 'Result' && workspace.inputs.find(input => input.selected)?.previewData ? `<img class="workspace-result-preview" src="${escape(workspace.inputs.find(input => input.selected)?.previewData)}" alt="Current desktop result preview">` : ''}${workspace.stage !== 'Input' ? `<div class="workspace-inputs">${workspace.inputs.filter(input => input.role !== 'received').map(tile).join('')}</div>` : ''}
      ${mask?.enabled ? `<details><summary>Refine mask</summary><p>Draw on the preview to refine the desktop mask.</p><label><input id="mask-erase" type="checkbox" ${this.maskErase ? 'checked' : ''}> Erase</label><canvas id="workspace-mask" width="480" height="480" aria-label="Mask brush preview"></canvas></details>` : ''}
      <div class="composer-footer"><div id="workspace-capture-slot"></div>${workspace.stage === 'Input' && actions[0] ? `<div class="workspace-primary">${button(actions[0], true)}</div>` : ''}</div></section>${workspace.inputs.some(input => input.role === 'received') ? `<details><summary>Received photos · not staged (${workspace.inputs.filter(input => input.role === 'received').length})</summary><div class="workspace-inputs">${workspace.inputs.filter(input => input.role === 'received').map(tile).join('')}</div></details>` : ''}${essentials.length ? `<section class="workspace-essentials">${essentials.map(field => `<div><span>${escape(field.label)}</span><strong>${escape(field.options?.find(option => option.id === field.value)?.label ?? field.value)}</strong></div>`).join('')}</section>` : ''}${fields ? `<details><summary>${workspace.stage === 'Result' ? 'Export settings' : 'Generation settings'}</summary>${fields}</details>` : ''}
      ${workspace.job ? `<section><h3>Job ${escape(workspace.job.id)}</h3><p>${escape(workspace.job.stage || '')}</p><p>${escape(workspace.job.error || '')}</p><p>${escape(workspace.job.state)}${workspace.job.progress !== undefined ? ` · ${Math.round(workspace.job.progress * 100)}%` : ''}</p>${workspace.job.progress !== undefined ? `<progress max="1" value="${workspace.job.progress}"></progress>` : ''}</section>` : ''}
      ${workspace.download ? `<section><h3>Download to phone</h3><p>${escape(workspace.download.name)} · ${(workspace.download.size / 1048576).toFixed(1)} MiB</p><button class="btn-secondary" data-download="true">Save GLB to phone</button></section>` : ''}${workspace.notice ? `<p>${escape(workspace.notice)}</p>` : ''}<div class="workspace-primary">${workspace.stage !== 'Input' && actions[0] ? button(actions[0], true) : ''}</div>${actions.length > 1 ? `<details><summary>More actions</summary>${actions.slice(1).map(action => button(action)).join('')}</details>` : ''}<p role="status" aria-live="polite">Synchronized with desktop.</p>`;
    const slot = this.element.querySelector('#workspace-capture-slot'); if (slot && this.capture) { slot.append(this.capture); this.capture.hidden = workspace.stage !== 'Input'; }
    this.element.querySelectorAll('details').forEach(details => { if (openDetails.has(details.querySelector('summary')?.textContent)) details.open = true; });
    this.installMask(); this.enableActions(!this.sending && this.synchronized);
  }
  private installMask() {
    const canvas = this.element.querySelector<HTMLCanvasElement>('#workspace-mask');
    const source = this.snapshot?.inputs.find(input => input.selected)?.previewData;
    if (!canvas || !source) return;
    const image = new Image(); image.onload = () => { canvas.height = Math.max(1, Math.round(canvas.width * image.height / image.width)); canvas.getContext('2d')?.drawImage(image, 0, 0, canvas.width, canvas.height); }; image.src = source;
    let points: { x: number; y: number }[] | undefined;
    const point = (event: PointerEvent) => { const rect = canvas.getBoundingClientRect(); return { x: Math.min(1, Math.max(0, (event.clientX - rect.left) / rect.width)), y: Math.min(1, Math.max(0, (event.clientY - rect.top) / rect.height)) }; };
    canvas.onpointerdown = event => { if (this.sending || !this.synchronized) return; canvas.setPointerCapture(event.pointerId); points = [point(event)]; };
    canvas.onpointermove = event => { if (points && points.length < 127) points.push(point(event)); };
    canvas.onpointercancel = () => { points = undefined; };
    canvas.onpointerup = event => { if (!points) return; points.push(point(event)); void this.send({ type: 'workspace_action', action: 'mask_stroke', value: { points, radius: 0.035, erase: this.element.querySelector<HTMLInputElement>('#mask-erase')?.checked || false } }); points = undefined; };
  }
}
