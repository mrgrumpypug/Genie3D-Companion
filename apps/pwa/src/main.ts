import { StorageService } from './services/storage';
import { ConnectionStateMachine } from './services/stateMachine';
import { ApiService } from './services/api';
import { CaptureQueueItem, ProjectInfo } from './types';

class CompanionApp {
  private stateMachine: ConnectionStateMachine;
  private queue: CaptureQueueItem[] = [];
  private currentStream: MediaStream | null = null;
  private projects: ProjectInfo[] = [];
  private selectedProjectId: string | null = null;
  private isProcessingQueue = false;

  constructor() {
    const savedDevice = StorageService.getPairedDevice();
    this.stateMachine = new ConnectionStateMachine(savedDevice);
    this.selectedProjectId = StorageService.getSelectedProject();
    this.initUI();
    this.setupListeners();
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

      <main>
        <section class="card" id="connection-card">
          <div class="card-title">
            <span>Desktop Connection</span>
            <button class="btn-secondary" id="btn-pair-toggle">Pair / Setup</button>
          </div>
          <div id="connection-details" style="font-size: 0.85rem; color: var(--text-secondary);">
            Not paired. Click "Pair / Setup" to connect with Genie3D Desktop.
          </div>
        </section>

        <section class="card">
          <div class="card-title">
            <span>Target Project</span>
            <span id="project-count-badge" style="font-size: 0.75rem; color: var(--text-muted);">0 projects</span>
          </div>
          <select id="project-select" style="width: 100%; padding: 8px; background: var(--bg-surface); border: 1px solid var(--border-subtle); color: var(--text-primary); border-radius: 6px;">
            <option value="">Default Intake</option>
          </select>
        </section>

        <section class="card" style="padding: 10px;">
          <div class="viewfinder-container">
            <video id="viewfinder" autoplay playsinline muted></video>
            <div class="reticle-overlay">
              <div class="reticle-corner tl"></div>
              <div class="reticle-corner tr"></div>
              <div class="reticle-corner bl"></div>
              <div class="reticle-corner br"></div>
              <div class="reticle-center"></div>
            </div>
          </div>
          <div class="shutter-panel">
            <input type="file" id="file-input" accept="image/*" multiple style="display: none;" />
            <button class="btn-secondary" id="btn-gallery">Gallery</button>
            <button class="btn-shutter" id="btn-shutter" aria-label="Take Photo"></button>
            <button class="btn-secondary" id="btn-camera-toggle">Flip</button>
          </div>
        </section>

        <section class="card">
          <div class="card-title">
            <span>Upload Queue</span>
            <span id="queue-badge" style="font-size: 0.8rem; color: var(--accent);">0 pending</span>
          </div>
          <div class="queue-list" id="queue-list">
            <div style="font-size: 0.85rem; color: var(--text-muted); text-align: center; padding: 12px;">
              No photos in transfer queue
            </div>
          </div>
        </section>
      </main>

      <nav>
        <button class="nav-item active">
          <span>📷</span>
          <span>Capture</span>
        </button>
        <button class="nav-item" id="nav-projects">
          <span>📁</span>
          <span>Projects</span>
        </button>
        <button class="nav-item" id="nav-settings">
          <span>⚙️</span>
          <span>Settings</span>
        </button>
      </nav>
    `;

    this.startCamera();
    this.bindEvents();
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
    } catch {
      console.warn('Camera preview unavailable; manual gallery file import remains supported.');
    }
  }

  private bindEvents(): void {
    const btnShutter = document.getElementById('btn-shutter');
    const btnGallery = document.getElementById('btn-gallery');
    const fileInput = document.getElementById('file-input') as HTMLInputElement;
    const btnPair = document.getElementById('btn-pair-toggle');

    btnShutter?.addEventListener('click', () => this.captureFrame());
    btnGallery?.addEventListener('click', () => fileInput?.click());
    fileInput?.addEventListener('change', (e) => {
      const target = e.target as HTMLInputElement;
      if (target.files) {
        Array.from(target.files).forEach(f => this.enqueueFile(f));
      }
    });

    btnPair?.addEventListener('click', () => {
      const code = prompt('Enter Genie3D Pairing URL or JSON:');
      if (code) this.handlePairingInput(code);
    });
  }

  private setupListeners(): void {
    this.stateMachine.addListener((status, msg) => {
      const dot = document.getElementById('status-dot');
      const text = document.getElementById('status-text');
      const details = document.getElementById('connection-details');
      if (!dot || !text || !details) return;

      dot.className = 'status-dot';
      switch (status) {
        case 'connected_local':
          dot.classList.add('online');
          text.textContent = 'Connected Local';
          details.textContent = `Connected to ${this.stateMachine.getDevice()?.desktopEndpoint}`;
          this.refreshProjects();
          this.processQueue();
          break;
        case 'connected_remote':
          dot.classList.add('online');
          text.textContent = 'Connected Remote';
          this.processQueue();
          break;
        case 'connecting':
        case 'authenticating':
          dot.classList.add('warning');
          text.textContent = status === 'connecting' ? 'Connecting...' : 'Authenticating...';
          break;
        case 'reconnecting':
          dot.classList.add('warning');
          text.textContent = 'Reconnecting...';
          details.textContent = msg || 'Reconnecting...';
          break;
        case 'paired_offline':
          text.textContent = 'Paired / Offline';
          details.textContent = `Paired with ${this.stateMachine.getDevice()?.desktopEndpoint} (Offline)`;
          break;
        case 'connection_failed':
          dot.classList.add('error');
          text.textContent = 'Failed';
          details.textContent = msg || 'Connection failed';
          break;
        default:
          text.textContent = 'Unpaired';
          details.textContent = 'Not paired with any Genie3D desktop.';
      }
    });

    if (this.stateMachine.getDevice()) {
      this.stateMachine.connect();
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
      if (badge) badge.textContent = `${this.projects.length} project(s)`;
      if (select) {
        select.innerHTML = '<option value="">Default Intake</option>' +
          this.projects.map(p => `<option value="${p.id}">${p.name} (${p.photoCount} photos)</option>`).join('');
      }
    } catch {
      // Endpoint might not have projects yet
    }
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
        this.enqueueFile(file);
      }
    }, 'image/jpeg', 0.95);
  }

  private async enqueueFile(file: File): Promise<void> {
    const previewUrl = URL.createObjectURL(file);
    const sha256 = await ApiService.calculateSha256(file);
    const item: CaptureQueueItem = {
      id: crypto.randomUUID(),
      file,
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
    const badge = document.getElementById('queue-badge');
    if (!list) return;

    const pending = this.queue.filter(q => q.status === 'pending' || q.status === 'uploading').length;
    if (badge) badge.textContent = `${pending} pending`;

    if (this.queue.length === 0) {
      list.innerHTML = `<div style="font-size: 0.85rem; color: var(--text-muted); text-align: center; padding: 12px;">No photos in transfer queue</div>`;
      return;
    }

    list.innerHTML = this.queue.map(item => `
      <div class="queue-item">
        <img class="queue-thumb" src="${item.previewUrl}" alt="thumb" />
        <div class="queue-details">
          <div style="font-weight: 500;">${item.file.name}</div>
          <div style="color: var(--text-muted); font-size: 0.75rem;">Status: ${item.status} (${item.progressPercent}%)</div>
          <div class="queue-progress">
            <div class="queue-progress-bar" style="width: ${item.progressPercent}%;"></div>
          </div>
        </div>
      </div>
    `).join('');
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
    next.status = 'uploading';
    this.renderQueue();

    try {
      await ApiService.uploadImage(
        device,
        'default-session',
        next.file,
        next.sha256,
        percent => {
          next.progressPercent = percent;
          this.renderQueue();
        }
      );
      next.status = 'uploaded_and_verified';
      next.progressPercent = 100;
    } catch (e) {
      next.status = 'failed';
      next.errorMessage = String(e);
    } finally {
      this.isProcessingQueue = false;
      this.renderQueue();
      this.processQueue();
    }
  }
}

window.addEventListener('DOMContentLoaded', () => {
  new CompanionApp();
});
