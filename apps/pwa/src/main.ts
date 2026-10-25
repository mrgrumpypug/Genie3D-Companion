import tokens from '../../../packages/design-tokens/tokens.json';
import { StorageService } from './services/storage';
import { ConnectionStateMachine } from './services/stateMachine';
import { ApiService } from './services/api';
import { CaptureQueueItem, ProjectInfo } from './types';
import { requestPairing } from '../../../packages/pairing-client/client';
import { PEER_SERVICE } from '../../../packages/pairing-client/peerDiscovery';
import { TransferControl } from './services/transferControl';

const escapeText = (value: string) => value.replace(/[&<>"']/g, char => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]!);
const CONNECTION_BUILD = '25 Oct · connection check 2';

class CompanionApp {
  private stateMachine: ConnectionStateMachine;
  private queue: CaptureQueueItem[] = [];
  private currentStream: MediaStream | null = null;
  private projects: ProjectInfo[] = [];
  private selectedProjectId: string | null = null;
  private isProcessingQueue = false;
  private transferControls = new Map<string, TransferControl>();
  private activeJobId: string | null = null;
  private jobPollingTimer: number | null = null;

  constructor() {
    const savedDevice = StorageService.getPairedDevice();
    this.stateMachine = new ConnectionStateMachine(savedDevice);
    this.selectedProjectId = StorageService.getSelectedProject();
    const css = document.documentElement.style;
    for (const [key, value] of Object.entries(tokens.colors.background)) css.setProperty(`--bg-${key}`, value);
    for (const [key, value] of Object.entries(tokens.colors.text)) css.setProperty(`--text-${key}`, value);
    css.setProperty('--font-main', tokens.typography.fontFamily);
    this.initUI();
    this.setupListeners();
    const fields = new URLSearchParams(location.hash.slice(1));
    const code = fields.has('address') ? location.href : fields.get('code');
    if (code) {
      history.replaceState(null, '', location.pathname + location.search);
      this.showCodePairing(code, true);
    }
  }

  private initUI(): void {
    const appEl = document.getElementById('app');
    if (!appEl) return;

    appEl.innerHTML = `
      <header>
        <div class="brand">
          <svg width="24" height="24" viewBox="0 0 24 24" fill="none">
            <path d="M12 2L2 7L12 12L22 7L12 2Z" stroke="#3B82F6" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
            <path d="M2 17L12 22L22 17" stroke="#8B5CF6" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
            <path d="M2 12L12 17L22 12" stroke="#3B82F6" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
          </svg>
          <h1>Genie3D</h1>
        </div>
        <div class="status-badge" id="status-badge">
          <span class="status-dot" id="status-dot"></span>
          <span id="status-text">Unpaired</span>
        </div>
      </header>

      <main><div data-screen="home">
        <section class="card" id="connection-card">
          <div class="card-title">
            <span>Computer Connection</span>
            <button class="btn-secondary" id="btn-pair-toggle">Enter Code / Pair</button>
          </div>
          <div id="connection-details" style="font-size: 0.9rem; color: var(--text-secondary);">
            Not paired yet. Scan the QR code on your Genie3D computer screen, or tap "Enter Code / Pair".
          </div>
          <details style="margin-top:12px;font-size:0.8rem;color:var(--text-secondary)">
            <summary>Connection details</summary>
            <p id="connection-check-details" style="overflow-wrap:anywhere"></p>
            <button class="btn-secondary" id="btn-check-connection">Check connection again</button>
          </details>
        </section>

        <section class="card scan-card">
          <div class="scan-symbol" aria-hidden="true">⌖</div>
          <h2>Send Photos to Genie3D</h2>
          <p>Take photos or choose images from your library. They are sent directly to your computer and verified automatically.</p>
          <input type="file" id="home-camera-input" accept="image/*" capture="environment" style="display: none;" />
          <div style="display: grid; grid-template-columns: 1fr 1fr; gap: 10px; width: 100%; margin-top: 10px;">
            <button class="btn-primary" id="btn-home-camera" style="padding: 14px 10px; font-size: 1rem; font-weight: 700;">📷 Take Photo</button>
            <button class="btn-primary" id="btn-home-gallery" style="padding: 14px 10px; font-size: 1rem; font-weight: 700;">🖼️ Choose Photos</button>
          </div>
          <button class="btn-secondary" id="btn-open-capture" style="margin-top: 10px; width: 100%;">Open Live Camera Viewfinder</button>
        </section>

        <section class="card" id="home-generation-section" style="display: none;">
          <div class="card-title">
            <span>Remote 3D Model Generation</span>
          </div>
          <p style="font-size: 0.9rem; color: var(--text-secondary); margin: 0 0 10px;">
            Your photos are ready on the computer. Tap below to build the 3D model remotely:
          </p>
          <button class="btn-primary" id="btn-home-start-generation" style="width: 100%; padding: 14px; font-size: 1rem; font-weight: 700; border-radius: 10px; background: linear-gradient(100deg, #287fe7, #6b55e8); color: white; border: 0; cursor: pointer;">
            ✨ Generate 3D Model on Desktop
          </button>
          <div id="home-generation-status" style="display: none; margin-top: 10px; font-size: 0.9rem; padding: 10px; border-radius: 8px; background: rgba(59, 130, 246, 0.12); border: 1px solid rgba(59, 130, 246, 0.3);">
            <div id="home-generation-step" style="font-weight: 600; color: #93c5fd;">Starting generation on desktop...</div>
            <div class="queue-progress" style="margin-top: 8px;">
              <div class="queue-progress-bar" id="home-generation-bar" style="width: 0%;"></div>
            </div>
          </div>
        </section>

        <section class="card">
          <div class="card-title">
            <span>TRANSFER QUEUE</span>
            <button class="btn-secondary" id="btn-open-transfers">Details</button>
          </div>
          <p id="home-queue" style="margin: 6px 0 10px; font-weight: 600;">0 pending</p>
          <button class="btn-secondary" id="home-cancel-all">Cancel all transfers</button>
          <div id="home-queue-list" class="queue-list"></div>
        </section>
        </div><div data-screen="projects" hidden>
        <section class="card">
          <div class="card-title">
            <span>Target Project</span>
            <span id="project-count-badge" style="font-size: 0.75rem; color: var(--text-muted);">0 projects</span>
          </div>
          <select id="project-select" style="width: 100%; padding: 8px; background: var(--bg-surface); border: 1px solid var(--border-subtle); color: var(--text-primary); border-radius: 6px;">
            <option value="">Default Intake</option>
          </select>
        </section>

        <p class="screen-note">Secure remote transfers use desktop intake. Project assignment is managed on the desktop.</p>
        </div><div data-screen="capture" hidden>
        <section class="card" style="padding: 10px;">
          <div class="viewfinder-container">
            <p id="camera-feedback" role="status">Open the camera or choose photos from your gallery.</p><video id="viewfinder" autoplay playsinline muted></video>
            <div class="reticle-overlay">
              <div class="reticle-corner tl"></div>
              <div class="reticle-corner tr"></div>
              <div class="reticle-corner bl"></div>
              <div class="reticle-corner br"></div>
              <div class="reticle-center"></div>
            </div>
          </div>
          <div class="shutter-panel">
            <input type="file" id="file-input" accept="image/*,.heic,.heif" multiple style="display: none;" />
            <button class="btn-secondary" id="btn-gallery">Gallery</button>
            <button class="btn-shutter" id="btn-shutter" aria-label="Take Photo"></button>
            <button class="btn-secondary" id="btn-camera-toggle">Flip</button>
          </div>
        </section>

        <button class="btn-secondary" id="btn-capture-queue">View Transfers</button></div><div data-screen="transfers" hidden>
        <section class="card">
          <div class="card-title">
            <span>Upload Queue</span>
            <span id="queue-badge" style="font-size: 0.8rem; color: var(--accent);">0 pending</span>
          </div>
<div class="queue-toolbar"><button class="btn-secondary" id="btn-retry-failed">Retry Failed</button><button class="btn-secondary" id="btn-new-batch">New Batch</button><button class="btn-secondary" id="btn-cancel-all">Cancel all transfers</button></div><div class="queue-list" id="queue-list">
            <div style="font-size: 0.85rem; color: var(--text-muted); text-align: center; padding: 12px;">
              No photos in transfer queue
            </div>
          </div>
        </section>

        <section class="card" id="generation-section" style="display: none;">
          <div class="card-title">
            <span>Remote 3D Reconstruction</span>
          </div>
          <p style="font-size: 0.85rem; color: var(--text-secondary); margin: 0 0 10px;">
            Photos delivered to desktop intake. Trigger 3D mesh generation remotely:
          </p>
          <button class="btn-primary" id="btn-start-generation" style="width: 100%; padding: 12px; font-weight: 700; border-radius: 8px; background: linear-gradient(100deg, #287fe7, #6b55e8); color: white; border: 0; cursor: pointer;">
            Generate 3D Model on Desktop
          </button>
          <div id="generation-status" style="display: none; margin-top: 10px; font-size: 0.85rem; padding: 10px; border-radius: 6px; background: rgba(59, 130, 246, 0.1); border: 1px solid rgba(59, 130, 246, 0.3);">
            <div id="generation-step" style="font-weight: 600; color: #93c5fd;">Starting generation on desktop...</div>
            <div class="queue-progress" style="margin-top: 8px;">
              <div class="queue-progress-bar" id="generation-bar" style="width: 0%;"></div>
            </div>
          </div>
        </section>
        </div><div data-screen="settings" hidden><section class="card"><div class="card-title">DESKTOP CONNECTION</div><p>Enter the desktop pairing code. Compare the verification number on both devices.</p><button class="btn-primary" id="btn-settings-pair">Pair Desktop</button><button class="btn-secondary" id="btn-reconnect">Reconnect</button><button class="btn-secondary" id="btn-forget">Forget Desktop</button></section></div></main>

      <nav aria-label="Companion tabs">
        ${(['home', 'capture', 'projects', 'transfers', 'settings'] as const).map((tab, index) => `<button class="nav-item ${index === 0 ? 'active' : ''}" data-tab="${tab}" aria-current="${index === 0 ? 'page' : 'false'}"><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.7" aria-hidden="true"><path d="${['M3 10 12 3l9 7v11h-6v-7H9v7H3Z', 'M3 7h4l2-3h6l2 3h4v14H3ZM16 14a4 4 0 1 1-8 0 4 4 0 0 1 8 0', 'M3 5h7l2 3h9v13H3Z', 'M3 4h18v16H3ZM3 14h5l2 3h4l2-3h5', 'M12 3v3m0 12v3M3 12h3m12 0h3M6 6l2 2m8 8 2 2M6 18l2-2m8-8 2-2M16 12a4 4 0 1 1-8 0 4 4 0 0 1 8 0'][index]}"/></svg><span>${tab[0].toUpperCase() + tab.slice(1)}</span></button>`).join('')}
      </nav>
    `;

    this.bindEvents();
    this.renderQueue();
  }

  private async startCamera(facingMode: 'environment' | 'user' = 'environment'): Promise<void> {
    const video = document.getElementById('viewfinder') as HTMLVideoElement;
    if (!video) return;

    if (this.currentStream) {
      this.currentStream.getTracks().forEach(t => t.stop());
    }

    try {
      this.currentStream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode, width: { ideal: 1920 }, height: { ideal: 1080 } },
        audio: false,
      });
      video.srcObject = this.currentStream;
      const feedback = document.getElementById('camera-feedback');
      if (feedback) feedback.hidden = true;
    } catch {
      const feedback = document.getElementById('camera-feedback');
      if (feedback) { feedback.hidden = false; feedback.textContent = 'Camera unavailable. Allow camera access or choose photos from Gallery.'; }
    }
  }

  private async normalizeImage(file: File): Promise<File> {
    const name = file.name || 'photo.jpg';
    const isHeic = /\.heic$/i.test(name) || /\.heif$/i.test(name) || file.type === 'image/heic' || file.type === 'image/heif';
    if (!isHeic && ['image/png', 'image/jpeg', 'image/webp'].includes(file.type)) {
      return file;
    }
    const loadImage = () => new Promise<HTMLImageElement>((resolve, reject) => { const image = new Image(); const url = URL.createObjectURL(file); image.onload = () => { URL.revokeObjectURL(url); resolve(image); }; image.onerror = () => { URL.revokeObjectURL(url); reject(new Error('Image decoding unavailable.')); }; image.src = url; });
    try {
      let source: any;
      if (typeof createImageBitmap !== 'undefined') {
        try {
          source = await createImageBitmap(file, { imageOrientation: 'from-image' });
        } catch {
          source = await loadImage();
        }
      } else {
        source = await loadImage();
      }
      const maxEdge = 2400;
      const w = source.width || source.naturalWidth;
      const h = source.height || source.naturalHeight;
      const scale = Math.min(1, maxEdge / Math.max(w, h));
      const width = Math.max(1, Math.round(w * scale));
      const height = Math.max(1, Math.round(h * scale));
      const canvas = document.createElement('canvas');
      canvas.width = width;
      canvas.height = height;
      const ctx = canvas.getContext('2d');
      if (!ctx) return file;
      ctx.fillStyle = '#ffffff';
      ctx.fillRect(0, 0, width, height);
      ctx.drawImage(source, 0, 0, width, height);
      if (typeof source.close === 'function') source.close();

      const blob = await new Promise<Blob | null>(res => canvas.toBlob(res, 'image/jpeg', 0.92));
      if (!blob) return file;
      const safeName = name.replace(/\.[^.]+$/, '').replace(/[^a-zA-Z0-9_-]+/g, '-') + '.jpg';
      return new File([blob], safeName, { type: 'image/jpeg', lastModified: Date.now() });
    } catch {
      return file;
    }
  }

  private bindEvents(): void {
    for (const id of ['btn-cancel-all', 'home-cancel-all']) document.getElementById(id)?.addEventListener('click', () => {
      for (const item of this.queue) if (['pending', 'uploading', 'paused', 'failed', 'waiting_for_connection'].includes(item.status)) this.controlTransfer(item.id, 'cancel');
    });
    for (const id of ['queue-list', 'home-queue-list']) document.getElementById(id)?.addEventListener('click', event => {
      const button = (event.target as Element).closest<HTMLButtonElement>('button[data-transfer]');
      if (button) this.controlTransfer(button.dataset.transfer!, button.dataset.action!);
    });
    document.querySelectorAll<HTMLButtonElement>('[data-tab]').forEach(button => button.addEventListener('click', () => this.showTab(button.dataset.tab!)));
    document.getElementById('btn-open-capture')?.addEventListener('click', () => this.showTab('capture'));
    for (const id of ['btn-open-transfers', 'btn-capture-queue']) document.getElementById(id)?.addEventListener('click', () => this.showTab('transfers'));
    document.getElementById('btn-settings-pair')?.addEventListener('click', () => this.showCodePairing());
    document.getElementById('btn-reconnect')?.addEventListener('click', () => this.stateMachine.connect());
    document.getElementById('btn-forget')?.addEventListener('click', () => { StorageService.clearPairedDevice(); location.reload(); });
    document.getElementById('btn-retry-failed')?.addEventListener('click', () => { for (const item of this.queue) if (item.status === 'failed') { item.status = 'pending'; item.errorMessage = undefined; } this.renderQueue(); void this.processQueue(); });
    document.getElementById('btn-new-batch')?.addEventListener('click', () => { if (this.isProcessingQueue || this.jobPollingTimer || (document.getElementById('btn-start-generation') as HTMLButtonElement)?.disabled) return; for (const item of this.queue) URL.revokeObjectURL(item.previewUrl); this.queue = []; this.renderQueue(); });
    let facing: 'environment' | 'user' = 'environment';
    document.getElementById('btn-camera-toggle')?.addEventListener('click', () => { facing = facing === 'environment' ? 'user' : 'environment'; void this.startCamera(facing); });
    const btnShutter = document.getElementById('btn-shutter');
    const btnGallery = document.getElementById('btn-gallery');
    const btnHomeGallery = document.getElementById('btn-home-gallery');
    const btnHomeCamera = document.getElementById('btn-home-camera');
    const homeCameraInput = document.getElementById('home-camera-input') as HTMLInputElement;
    const fileInput = document.getElementById('file-input') as HTMLInputElement;
    const btnPair = document.getElementById('btn-pair-toggle');
    const btnStartGen = document.getElementById('btn-start-generation');
    const btnHomeStartGen = document.getElementById('btn-home-start-generation');

    btnShutter?.addEventListener('click', () => this.captureFrame());
    btnGallery?.addEventListener('click', () => fileInput?.click());
    btnHomeGallery?.addEventListener('click', () => fileInput?.click());
    btnHomeCamera?.addEventListener('click', () => homeCameraInput?.click());

    const handleFiles = (target: HTMLInputElement) => {
      if (target.files) {
        void (async () => { for (const file of Array.from(target.files || [])) { try { await this.enqueueFile(file); } catch (error) { alert(String(error)); break; } } target.value = ''; })();
      }
    };
    fileInput?.addEventListener('change', e => handleFiles(e.target as HTMLInputElement));
    homeCameraInput?.addEventListener('change', e => handleFiles(e.target as HTMLInputElement));

    btnPair?.addEventListener('click', () => {
      this.showCodePairing();
    });

    btnStartGen?.addEventListener('click', () => void this.triggerRemoteGeneration());
    btnHomeStartGen?.addEventListener('click', () => void this.triggerRemoteGeneration());
  }

  private showTab(tab: string): void {
    document.querySelectorAll<HTMLElement>('[data-screen]').forEach(screen => { screen.hidden = screen.dataset.screen !== tab; });
    document.querySelectorAll<HTMLButtonElement>('[data-tab]').forEach(button => { const active = button.dataset.tab === tab; button.classList.toggle('active', active); button.setAttribute('aria-current', active ? 'page' : 'false'); });
    if (tab === 'capture') void this.startCamera();
    else { this.currentStream?.getTracks().forEach(track => track.stop()); this.currentStream = null; }
    if (tab === 'projects') void this.refreshProjects();
  }

  private setupListeners(): void {
    document.getElementById('btn-check-connection')?.addEventListener('click', () => void this.stateMachine.connect());
    this.stateMachine.addListener((status, msg) => {
      const dot = document.getElementById('status-dot');
      const text = document.getElementById('status-text');
      const details = document.getElementById('connection-details');
      if (!dot || !text || !details) return;

      dot.className = 'status-dot';
      const dev = this.stateMachine.getDevice();
      const checkDetails = document.getElementById('connection-check-details');
      if (checkDetails) {
        const connection = dev?.remote?.service === PEER_SERVICE ? 'Peer connection' : dev?.remote ? 'Direct HTTPS' : dev ? 'Local Wi-Fi connection' : 'Not paired';
        checkDetails.textContent = `${CONNECTION_BUILD}. ${connection}. ${msg || status}.`;
      }
      switch (status) {
        case 'connected_local':
          dot.classList.add('online');
          text.textContent = 'Connected · Local Wi-Fi';
          details.textContent = `Connected to your Genie3D computer on Wi-Fi. Ready to send photos.`;
          this.refreshProjects();
          this.processQueue();
          break;
        case 'connected_remote':
          dot.classList.add('online');
          const route = dev ? ApiService.getConnectionRoute(dev) : 'direct_p2p';
          text.textContent = (route === 'direct_p2p' || route === 'direct_https') ? 'Connected · Direct P2P' : route === 'direct_lan' ? 'Connected · Local' : 'Connected to Computer';
          details.textContent = 'Connected to your Genie3D computer. Choose or take photos below to send them automatically.';
          this.processQueue();
          break;
        case 'connecting':
        case 'authenticating':
          dot.classList.add('warning');
          text.textContent = status === 'connecting' ? 'Connecting...' : 'Authenticating...';
          details.textContent = 'Checking the saved secure connection. Keep Genie3D open on your computer.';
          break;
        case 'reconnecting':
          dot.classList.add('warning');
          text.textContent = 'Reconnecting...';
          details.textContent = msg || 'Reconnecting to your computer...';
          break;
        case 'paired_offline':
          text.textContent = 'Paired / Offline';
          details.textContent = msg ? `Paired, but the connection check failed: ${msg}` : 'Pairing is saved. Checking whether your computer is reachable.';
          break;
        case 'connection_failed':
          dot.classList.add('error');
          text.textContent = 'Failed';
          details.textContent = msg || 'Connection failed';
          break;
        default:
          text.textContent = 'Unpaired';
          details.textContent = 'Not paired yet. Scan the QR code on your Genie3D computer screen, or tap "Enter Code / Pair".';
      }
    });

    if (this.stateMachine.getDevice()) {
      this.stateMachine.connect();
    }
  }

  private showCodePairing(initialCode = '', autoStart = false): void {
    if (document.getElementById('code-pairing')) return;
    const dialog = document.createElement('dialog'); dialog.id = 'code-pairing';
    const cancellation = new AbortController();
    dialog.style.cssText = 'max-width:360px;width:calc(100% - 48px);background:#111827;color:white;border:1px solid #374151;border-radius:22px;padding:24px;text-align:center';
    dialog.innerHTML = `<form><h2>Connect to Genie3D</h2><p>Enter the 8-letter code shown on your computer screen, then confirm the matching 6-digit number.</p><label for="pair-code">Pairing code</label><input id="pair-code" autocomplete="off" autocapitalize="characters" spellcheck="false" maxlength="9" required pattern="[A-Za-z2-9 -]{8,9}" placeholder="XXXX-XXXX" style="width:100%;box-sizing:border-box;text-align:center;text-transform:uppercase;font-size:28px;font-weight:800;letter-spacing:.1em;margin:16px 0" /><p id="pair-feedback" role="status" aria-live="polite" style="font-size:1.05rem;font-weight:700;color:#93c5fd;min-height:1.5em;"></p><button type="submit" style="padding:12px 24px;font-size:1rem;font-weight:700;border-radius:10px;background:#2563eb;color:white;border:0;cursor:pointer;">Connect</button> <button type="button" id="pair-cancel" style="padding:12px 18px;font-size:1rem;border-radius:10px;background:transparent;color:#9ca3af;border:1px solid #374151;cursor:pointer;">Close</button><details style="margin-top:18px"><summary>Existing local pairing link</summary><label for="pair-local">Connection link or JSON</label><input id="pair-local" /><button type="button" id="pair-local-connect">Connect locally</button></details></form>`;
    const input = dialog.querySelector<HTMLInputElement>('#pair-code')!;
    if (initialCode.startsWith('https://')) {
      const fields = new URLSearchParams(new URL(initialCode).hash.slice(1));
      input.value = fields.get('code') || '';
    } else input.value = initialCode;
    const feedback = dialog.querySelector<HTMLParagraphElement>('#pair-feedback')!;
    const submit = dialog.querySelector<HTMLButtonElement>('button[type=submit]')!;
    dialog.querySelector('#pair-cancel')!.addEventListener('click', () => dialog.close());
    dialog.addEventListener('close', () => { cancellation.abort(); dialog.remove(); });
    dialog.querySelector('#pair-local-connect')!.addEventListener('click', () => {
      const value = dialog.querySelector<HTMLInputElement>('#pair-local')!.value;
      if (value) { this.handlePairingInput(value); dialog.close(); }
    });
    const runPair = async () => {
      submit.disabled = true; input.disabled = true; feedback.textContent = 'Connecting to your computer…';
      try {
        const saved = StorageService.getPairedDevice()?.remote;
        const known = saved?.service?.startsWith('direct:https://')
          ? { service: saved.service, desktopPublicKey: saved.desktopPublicKey, tlsPin: saved.tlsPin }
          : undefined;
        const targetCode = initialCode.startsWith('https://') ? initialCode : input.value;
        const isDirect = targetCode.includes('address=') || Boolean(known);
        const remote = await requestPairing(isDirect ? '' : PEER_SERVICE, targetCode, 'Companion Web', number => {
          feedback.innerHTML = `Confirm this number on your computer:<br><strong style="font-size:2rem;letter-spacing:.15em;color:#fff;display:block;margin-top:6px;">${escapeText(number)}</strong>`;
        }, cancellation.signal, known);
        const record = { deviceId: remote.deviceId, deviceName: remote.name, desktopEndpoint: remote.service,
          desktopFingerprint: remote.desktopPublicKey, accessToken: remote.deviceToken, pairedAt: Date.now(), remote };
        StorageService.savePairedDevice(record); this.stateMachine.setPairedDevice(record); dialog.close();
      } catch (error) { feedback.textContent = error instanceof Error ? error.message : 'Pairing failed.'; }
      finally { submit.disabled = false; input.disabled = false; }
    };
    dialog.querySelector('form')!.addEventListener('submit', event => {
      event.preventDefault();
      void runPair();
    });
    document.body.append(dialog); dialog.showModal(); input.focus();
    if (autoStart && input.value.replace(/[ -]/g, '').length === 8) {
      void runPair();
    }
  }

  private handlePairingInput(input: string): void {
    try {
      let endpoint = '';
      let token = '';
      if (input.startsWith('http')) {
        const url = new URL(input);
        endpoint = `${url.protocol}//${url.host}`;
        token = url.searchParams.get('token') || url.hash.replace('#token=', '') || '';
      } else {
        const parsed = JSON.parse(input);
        endpoint = parsed.endpoint;
        token = parsed.sid || parsed.token || '';
      }

      if (endpoint && token) {
        const record = {
          deviceId: crypto.randomUUID(),
          deviceName: 'Companion Web',
          desktopEndpoint: endpoint,
          desktopFingerprint: 'verified',
          accessToken: token,
          pairedAt: Date.now(),
        };
        StorageService.savePairedDevice(record);
        this.stateMachine.setPairedDevice(record);
      }
    } catch (e) {
      alert(`Invalid pairing format: ${String(e)}`);
    }
  }

  private async refreshProjects(): Promise<void> {
    const dev = this.stateMachine.getDevice();
    if (!dev) return;
    try {
      this.projects = await ApiService.fetchProjects(dev);
      const select = document.getElementById('project-select') as HTMLSelectElement;
      const badge = document.getElementById('project-count-badge');
      if (badge) badge.textContent = dev.remote ? 'Managed on desktop' : `${this.projects.length} project(s)`;
      if (select) {
        select.disabled = Boolean(dev.remote);
        select.innerHTML = '<option value="">Default Intake</option>' +
          this.projects.map(p => `<option value="${escapeText(p.id)}">${escapeText(p.name)} (${p.photoCount} photos)</option>`).join('');
      }
    } catch {}
  }

  private captureFrame(): void {
    const video = document.getElementById('viewfinder') as HTMLVideoElement;
    if (!video || !this.currentStream) return;

    const canvas = document.createElement('canvas');
    canvas.width = video.videoWidth || 1920;
    canvas.height = video.videoHeight || 1080;
    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    ctx.drawImage(video, 0, 0, canvas.width, canvas.height);
    canvas.toBlob(blob => {
      if (blob) {
        const filename = `scan-${Date.now()}.jpg`;
        const file = new File([blob], filename, { type: 'image/jpeg', lastModified: Date.now() });
        void this.enqueueFile(file);
      }
    }, 'image/jpeg', 0.95);
  }

  private async enqueueFile(file: File): Promise<void> {
    if (this.queue.length >= 20 || file.size > 32 * 1024 * 1024 || this.queue.reduce((sum, item) => sum + item.file.size, 0) + file.size > 64 * 1024 * 1024) throw new Error('Choose up to 20 photos, 32 MiB each and 64 MiB total.');
    const normalized = await this.normalizeImage(file);
    const previewUrl = URL.createObjectURL(normalized);
    const sha256 = await ApiService.calculateSha256(normalized);
    const item: CaptureQueueItem = {
      id: crypto.randomUUID(),
      file: normalized,
      previewUrl,
      status: 'pending',
      progressPercent: 0,
      sha256,
      targetProjectId: this.selectedProjectId || undefined,
      addedAt: Date.now(),
    };
    this.queue.push(item);
    this.renderQueue();
    this.processQueue();
  }

  private renderQueue(): void {
    const list = document.getElementById('queue-list');
    const homeList = document.getElementById('home-queue-list');
    const badge = document.getElementById('queue-badge');
    const genSection = document.getElementById('generation-section');
    const homeGenSection = document.getElementById('home-generation-section');
    if (!list) return;

    const pending = this.queue.filter(q => ['pending', 'uploading', 'paused', 'importing'].includes(q.status)).length;
    const verified = this.queue.filter(q => q.status === 'uploaded_and_verified').length;
    const retry = document.getElementById('btn-retry-failed') as HTMLButtonElement | null;
    if (retry) retry.disabled = !this.queue.some(item => item.status === 'failed');
    for (const id of ['btn-cancel-all', 'home-cancel-all']) {
      const button = document.getElementById(id) as HTMLButtonElement | null;
      if (button) button.disabled = !this.queue.some(item => ['pending', 'uploading', 'paused', 'failed', 'waiting_for_connection'].includes(item.status));
    }
    if (badge) badge.textContent = `${pending} pending`;
    const homeQueue = document.getElementById("home-queue");
    if (homeQueue) homeQueue.textContent = `${pending} pending · ${verified} sent to computer`;

    if (genSection) genSection.style.display = verified > 0 ? 'block' : 'none';
    if (homeGenSection) homeGenSection.style.display = verified > 0 ? 'block' : 'none';

    if (this.queue.length === 0) {
      list.innerHTML = `<div style="font-size: 0.85rem; color: var(--text-muted); text-align: center; padding: 12px;">No photos in transfer queue</div>`;
      if (homeList) homeList.innerHTML = '';
      return;
    }

    const itemsHtml = this.queue.map(item => `
      <div class="queue-item" data-transfer-row="${item.id}" data-render-state="${item.status}:${escapeText(item.errorMessage || '')}">
        <img class="queue-thumb" src="${item.previewUrl}" alt="thumb" />
        <div class="queue-details">
          <div style="font-weight: 500;">${escapeText(item.file.name)}</div>
          <div class="queue-status" style="color: var(--text-muted); font-size: 0.75rem;">${item.status === 'uploaded_and_verified' ? '✓ Sent to computer' : item.status === 'cancelled' ? 'Cancelled' : item.status === 'paused' ? 'Paused' : item.status === 'failed' ? 'Failed' : item.status === 'importing' ? 'Verifying delivery…' : `${item.status === 'pending' ? 'Waiting' : 'Uploading'} (${item.progressPercent}%)`}</div>
          ${item.errorMessage ? `<p role="alert">${escapeText(item.errorMessage)}</p>` : ''}
          <div class="queue-progress">
            <div class="queue-progress-bar" style="width: ${item.progressPercent}%;"></div>
          </div>
        </div>
        ${['pending', 'uploading', 'paused'].includes(item.status) ? `<div class="queue-file-controls">
          <svg class="transfer-ring" viewBox="0 0 40 40" role="img" aria-label="${item.progressPercent}% uploaded"><circle class="transfer-ring-track" cx="20" cy="20" r="16"/><circle class="transfer-ring-value" cx="20" cy="20" r="16" pathLength="100" stroke-dasharray="100" stroke-dashoffset="${100 - item.progressPercent}"/><text x="20" y="24">${item.progressPercent}%</text></svg>
          <button class="transfer-button" data-transfer="${item.id}" data-action="${item.status === 'paused' ? 'resume' : 'pause'}" aria-label="${item.status === 'paused' ? 'Resume' : 'Pause'} ${escapeText(item.file.name)}" title="${item.status === 'paused' ? 'Resume' : 'Pause'}"><svg viewBox="0 0 24 24" aria-hidden="true">${item.status === 'paused' ? '<path d="m8 5 11 7-11 7z"/>' : '<path d="M7 5h3v14H7zM14 5h3v14h-3z"/>'}</svg></button>
          <button class="transfer-button transfer-stop" data-transfer="${item.id}" data-action="cancel" aria-label="Cancel ${escapeText(item.file.name)}" title="Cancel transfer"><svg viewBox="0 0 24 24" aria-hidden="true"><rect x="6" y="6" width="12" height="12" rx="2"/></svg></button>
        </div>` : ''}
      </div>
    `).join('');

    this.updateQueueRows(list, itemsHtml);
    if (homeList) this.updateQueueRows(homeList, itemsHtml);
  }

  private updateQueueRows(container: HTMLElement, html: string): void {
    const template = document.createElement('template'); template.innerHTML = html;
    const ids = new Set<string>();
    [...template.content.children].forEach((element, index) => {
      const fresh = element as HTMLElement, id = fresh.dataset.transferRow!;
      ids.add(id);
      const existing = [...container.children].find(child => (child as HTMLElement).dataset.transferRow === id) as HTMLElement | undefined;
      let row = fresh;
      if (existing && existing.dataset.renderState === fresh.dataset.renderState) {
        // Keep buttons/focus stable while progress arrives. Recreating animated rows on each
        // chunk makes touch targets move and can swallow clicks before they reach the queue.
        row = existing;
        row.querySelector('.queue-status')!.textContent = fresh.querySelector('.queue-status')!.textContent;
        (row.querySelector('.queue-progress-bar') as HTMLElement).style.width = (fresh.querySelector('.queue-progress-bar') as HTMLElement).style.width;
        const ring = row.querySelector('.transfer-ring'), nextRing = fresh.querySelector('.transfer-ring');
        if (ring && nextRing) {
          ring.setAttribute('aria-label', nextRing.getAttribute('aria-label')!);
          ring.querySelector('text')!.textContent = nextRing.querySelector('text')!.textContent;
          ring.querySelector('.transfer-ring-value')!.setAttribute('stroke-dashoffset', nextRing.querySelector('.transfer-ring-value')!.getAttribute('stroke-dashoffset')!);
        }
      } else if (existing) existing.replaceWith(fresh);
      const at = container.children[index];
      if (at !== row) container.insertBefore(row, at || null);
    });
    for (const child of [...container.children]) if (!ids.has((child as HTMLElement).dataset.transferRow || '')) child.remove();
  }

  private controlTransfer(id: string, action: string): void {
    const item = this.queue.find(value => value.id === id);
    if (!item || ['uploaded_and_verified', 'importing', 'cancelled'].includes(item.status)) return;
    const control = this.transferControls.get(id);
    if (action === 'cancel') {
      item.status = 'cancelled'; item.errorMessage = undefined; control?.cancel();
    } else if (action === 'pause' && ['pending', 'uploading'].includes(item.status)) {
      item.status = 'paused'; control?.pause();
      // A single LAN XHR cannot pause its body; stop it and restart this uncommitted file on resume.
      if (control && !this.stateMachine.getDevice()?.remote) control.cancel();
    } else if (action === 'resume' && item.status === 'paused') {
      item.status = control && !control.signal.aborted ? 'uploading' : 'pending';
      control?.resume();
    }
    this.renderQueue(); void this.processQueue();
  }

  private async processQueue(): Promise<void> {
    if (this.isProcessingQueue) return;
    const device = this.stateMachine.getDevice();
    const status = this.stateMachine.getStatus();
    if (!device || (status !== 'connected_local' && status !== 'connected_remote')) {
      return;
    }

    const next = this.queue.find(q => q.status === 'pending');
    if (!next) return;

    this.isProcessingQueue = true;
    const control = new TransferControl();
    this.transferControls.set(next.id, control);
    next.status = 'uploading';
    this.renderQueue();

    try {
      const receipt = await ApiService.uploadImage(
        device,
        'default-session',
        next.file,
        next.sha256,
        percent => {
          if (next.status === 'cancelled') return;
          next.progressPercent = percent;
          this.renderQueue();
        },
        { signal: control.signal, waitUntilReady: () => control.waitUntilReady(), onCommit: () => { next.status = 'importing'; this.renderQueue(); } },
      );
      next.transferId = receipt.photoId;
      next.status = 'uploaded_and_verified';
      next.progressPercent = 100;
    } catch (e) {
      const currentStatus = this.queue.find(item => item.id === next.id)?.status;
      if (!control.signal.aborted && currentStatus !== 'cancelled' && currentStatus !== 'paused') {
        next.status = 'failed'; next.errorMessage = String(e);
      }
    } finally {
      this.transferControls.delete(next.id);
      this.isProcessingQueue = false;
      this.renderQueue();
      this.processQueue();
    }
  }

  private async triggerRemoteGeneration(): Promise<void> {
    const device = this.stateMachine.getDevice();
    if (!device) return;
    const btn = document.getElementById('btn-start-generation') as HTMLButtonElement | null;
    const homeBtn = document.getElementById('btn-home-start-generation') as HTMLButtonElement | null;
    const statusBox = document.getElementById('generation-status');
    const homeStatusBox = document.getElementById('home-generation-status');
    const stepLabel = document.getElementById('generation-step');
    const homeStepLabel = document.getElementById('home-generation-step');
    const bar = document.getElementById('generation-bar');
    const homeBar = document.getElementById('home-generation-bar');

    const setDisabled = (disabled: boolean) => {
      if (btn) btn.disabled = disabled;
      if (homeBtn) homeBtn.disabled = disabled;
    };
    const setStep = (text: string) => {
      if (stepLabel) stepLabel.textContent = text;
      if (homeStepLabel) homeStepLabel.textContent = text;
    };
    const setProgress = (pct: number) => {
      const width = `${Math.min(100, Math.round(pct))}%`;
      if (bar) bar.style.width = width;
      if (homeBar) homeBar.style.width = width;
    };

    setDisabled(true);
    if (statusBox) statusBox.style.display = 'block';
    if (homeStatusBox) homeStatusBox.style.display = 'block';
    setStep('Submitting 3D generation job to desktop...');

    try {
      const result = await ApiService.startRemoteGeneration(device, this.queue.filter(item => item.status === 'uploaded_and_verified' && item.transferId).map(item => item.transferId!));
      if (typeof result.jobId !== 'string') throw new Error('Desktop did not confirm a generation job.');
      this.activeJobId = result.jobId;
      setStep('Desktop generation submitted. Waiting for progress…');
      setProgress(0);

      if (this.jobPollingTimer) clearInterval(this.jobPollingTimer);
      this.jobPollingTimer = null;
      let polling = false;
      this.jobPollingTimer = window.setInterval(async () => {
        if (polling) return;
        polling = true;
        try {
          const job = await ApiService.fetchJobStatus(device, this.activeJobId || undefined);
          setStep(`Progress: ${job.stepName || 'Generating mesh'} (${Math.round(job.progressPercent ?? 0)}%)`);
          setProgress(job.progressPercent ?? 0);
          if (['failed', 'unknown'].includes(job.state)) throw new Error(job.error || 'Desktop progress unavailable.');
          if (job.state === 'completed') {
            if (this.jobPollingTimer) clearInterval(this.jobPollingTimer);
            this.jobPollingTimer = null;
            setStep('Generation completed on desktop! Open the result there.');
            setDisabled(false);
          }
        } catch (error) {
          setStep('Status unavailable or job failed: ' + String(error) + ' Check the desktop before starting another job.');
          if (this.jobPollingTimer) clearInterval(this.jobPollingTimer);
          this.jobPollingTimer = null;
          setDisabled(false);
        } finally { polling = false; }
      }, 3000);
    } catch (err) {
      setStep('Generation request failed: ' + String(err));
      setDisabled(false);
    }
  }
}

window.addEventListener('DOMContentLoaded', () => {
  new CompanionApp();
});
