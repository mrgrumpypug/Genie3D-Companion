import { ApiService } from '../services/api';
import type { PairedDeviceRecord } from '../types';
import type { WorkspaceCommand, WorkspaceSnapshot } from '../../../../packages/pairing-client/workspace';
const escape = (value: unknown) => String(value ?? '').replace(/[&<>"']/g, char => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]!);
export class DesktopWorkspace {
  private snapshot?: WorkspaceSnapshot;
  private incoming?: WorkspaceSnapshot;
  private draftDirty = false;
  private epoch = 0;
  private loading = false;
  private sending = false;
  private synchronized = false;
  private deviceId = '';
  constructor(private element: HTMLElement, private device: () => PairedDeviceRecord | null, private connected: () => boolean) {
    this.element.innerHTML = '<h2>Desktop workspace</h2><p>Connect to your desktop to review its current workspace.</p>';
    window.setInterval(() => void this.refresh(), 2500);
    this.element.addEventListener('click', event => {
      const target = (event.target as HTMLElement).closest<HTMLButtonElement>('button');
      if (!target) return;
      if (target.dataset.refresh) { this.draftDirty = false; this.snapshot = this.incoming || this.snapshot; this.incoming = undefined; this.render(); void this.refresh(); }
      if (target.dataset.action) void this.send({ type: 'workspace_action', action: target.dataset.action });
      if (target.dataset.stage) void this.send({ type: 'workspace_edit', field: 'stage_received', value: target.dataset.stage });
      if (target.dataset.savePrompt) void this.send({ type: 'workspace_edit', field: 'prompt', value: this.element.querySelector<HTMLTextAreaElement>('textarea')?.value || '' });
    });
    this.element.addEventListener('input', event => { if ((event.target as HTMLElement).tagName === 'TEXTAREA') this.draftDirty = true; });
    this.element.addEventListener('change', event => {
      const input = event.target as HTMLInputElement;
      if (input.dataset.field && this.snapshot) {
        const field = this.snapshot.fields.find(field => field.id === input.dataset.field);
        void this.send({ type: 'workspace_edit', field: input.dataset.field, value: typeof field?.value === 'boolean' ? input.checked : typeof field?.value === 'number' ? Number(input.value) : input.value });
      }
    });
  }
  async refresh() {
    if (this.loading || this.sending) return;
    const device = this.device();
    if (!device || !this.connected()) { this.synchronized = false; this.setMessage('Connection lost. Desktop work may still be running. Reconnect to synchronize.'); this.enableActions(false); return; }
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
    this.epoch++;
    this.sending = true; this.enableActions(false); this.setMessage('Awaiting desktop acknowledgement…');
    try {
      const reply = await ApiService.workspace(device, { ...command, revision: workspace.revision, operationId: crypto.randomUUID(), selectedIds: workspace.inputs.filter(input => input.selected).map(input => input.id) });
      if (this.device()?.deviceId !== device.deviceId) return;
      if (reply.conflict) { this.incoming = reply.workspace; this.setMessage(reply.message || 'Workspace changed. Refresh and review; your edit has not been applied.'); }
      else { this.draftDirty = false; this.snapshot = reply.workspace; this.incoming = undefined; this.render(); this.setMessage('Desktop acknowledged.'); }
    } catch (error) { this.synchronized = false; this.setMessage(`${String(error)} Refresh before trying another operation. An interrupted request may have reached desktop.`); }
    finally { this.sending = false; this.enableActions(this.synchronized); }
  }
  private enableActions(enabled: boolean) { this.element.querySelectorAll<HTMLButtonElement | HTMLInputElement | HTMLSelectElement>('button[data-action],button[data-stage],button[data-save-prompt],input[data-field],select[data-field]').forEach(input => { input.disabled = !enabled || input.dataset.unavailable === 'true' || Boolean(this.snapshot?.busy); }); }
  private setMessage(message: string) { const status = this.element.querySelector('[role=status]'); if (status) status.textContent = message; else this.element.insertAdjacentHTML('beforeend', `<p role="status">${escape(message)}</p>`); }
  private render() {
    const workspace = this.snapshot; if (!workspace) return;
    const mask = workspace.actions.find(action => action.id === 'mask_stroke');
    const fields = workspace.fields.map(field => `<label class="workspace-field">${escape(field.label)}${field.readOnly ? `<span>${escape(field.value)}</span>` : field.options ? `<select data-field="${escape(field.id)}">${field.options.map(option => `<option value="${escape(option.id)}" ${option.id === field.value ? 'selected' : ''}>${escape(option.label)}</option>`).join('')}</select>` : typeof field.value === 'boolean' ? `<input type="checkbox" data-field="${escape(field.id)}" ${field.value ? 'checked' : ''}>` : `<input type="${typeof field.value === 'number' ? 'number' : 'text'}" data-field="${escape(field.id)}" value="${escape(field.value)}" min="${field.min ?? ''}" max="${field.max ?? ''}" step="${field.step ?? 'any'}">`}</label>`).join('');
    const actions = workspace.actions.filter(action => action.id !== 'mask_stroke' && !action.id.startsWith('select:') && !action.id.startsWith('include:'));
    const button = (action: typeof actions[number], primary = false) => `<button class="${primary ? 'btn-primary' : 'btn-secondary'}" data-action="${escape(action.id)}" data-unavailable="${!action.enabled}" ${!action.enabled ? 'disabled' : ''}>${escape(action.label)}</button>${!action.enabled && action.reason ? `<p>${escape(action.reason)}</p>` : ''}`;
    this.element.innerHTML = `<div class="card-title"><span>Desktop workspace</span><button class="btn-secondary" data-refresh="true">Refresh</button></div><h2>${escape(workspace.project || 'Untitled project')}</h2><p>${escape(workspace.mode)} · ${escape(workspace.stage)}</p>
      ${workspace.stage === 'Input' ? `<label>Prompt<textarea maxlength="4000" rows="3">${escape(workspace.prompt)}</textarea></label><button class="btn-secondary" data-save-prompt="true">Apply prompt</button>` : workspace.prompt ? `<p>${escape(workspace.prompt)}</p>` : ''}
      <div class="workspace-inputs">${workspace.inputs.map(input => `<article class="workspace-input">${input.previewData ? `<img src="${escape(input.previewData)}" alt="${escape(input.name)}" loading="lazy">` : ''}<div><strong>${escape(input.name)}</strong><p>${input.role === 'received' ? 'Received on desktop · not staged' : input.selected ? 'Staged / selected' : 'Not selected'}</p>${input.role === 'received' && workspace.stage === 'Input' ? `<button class="btn-secondary" data-stage="${escape(input.id)}">Stage in workspace</button>` : ''}${workspace.actions.filter(action => action.id === `select:${input.id}` || action.id === `include:${input.id}`).map(action => button(action)).join('')}</div></article>`).join('') || '<p>No inputs staged in desktop workspace.</p>'}</div>
      ${mask?.enabled ? '<details><summary>Refine mask</summary><p>Draw on the preview to refine the desktop mask.</p><label><input id="mask-erase" type="checkbox"> Erase</label><canvas id="workspace-mask" width="480" height="480" aria-label="Mask brush preview"></canvas></details>' : ''}
      ${fields ? `<details><summary>Settings</summary>${fields}</details>` : ''}
      ${workspace.job ? `<section><h3>Job ${escape(workspace.job.id)}</h3><p>${escape(workspace.job.state)}${workspace.job.progress !== undefined ? ` · ${Math.round(workspace.job.progress * 100)}%` : ''}</p>${workspace.job.progress !== undefined ? `<progress max="1" value="${workspace.job.progress}"></progress>` : ''}</section>` : ''}
      <p>${escape(workspace.notice)}</p>${actions[0] ? button(actions[0], true) : ''}${actions.length > 1 ? `<details><summary>More actions</summary>${actions.slice(1).map(action => button(action)).join('')}</details>` : ''}<p role="status" aria-live="polite">Synchronized with desktop.</p>`;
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
