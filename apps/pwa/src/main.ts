import { DesktopWorkspace } from './services/desktopWorkspace';
import { StorageService } from './services/storage';
import { PairingVault } from './services/pairingVault';
import { ConnectionStateMachine } from './services/stateMachine';
import { ApiService } from './services/api';
import { prepareImageForUpload } from './services/imageCompression';
import { preview3dCache } from './services/preview3dCache';
import { CaptureQueueItem, ProjectInfo } from './types';
import { closePeerSession, requestPairing } from '../../../packages/pairing-client/client';
import type { UploadMode } from '../../../packages/pairing-client/client';
import { PEER_SERVICE } from '../../../packages/pairing-client/peerDiscovery';
import type { WorkspaceMediaItem, WorkspaceProjectSummary } from '../../../packages/pairing-client/workspace';
import { TransferControl } from './services/transferControl';
import { applyDesignTokens } from './ui/themeTokens';
import { GenerationMiniPlayer } from './ui/generationMiniPlayer';
import { ProjectsDrawerView } from './ui/projectsDrawer';
import { bindDeviceLock, deviceLockScreen, deviceLockSettings } from './ui/deviceLock';

const escapeText = (value: string) =>
  value.replace(/[&<>"']/g, char => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]!);
const CONNECTION_BUILD = 'Native workspace · v2';

const RAW_MEMORY_CAP_BYTES = 128 * 1024 * 1024;
const MAX_QUEUE_COUNT = 20;
const MAX_UPLOAD_ITEM_BYTES = 32 * 1024 * 1024;
const MAX_QUEUE_TOTAL_BYTES = 64 * 1024 * 1024;

function isTransientTransferError(error: unknown): boolean {
  const message = (error instanceof Error ? error.message : String(error)).toLowerCase();
  if (
    /invalid|format|png|jpeg|webp|exceeds|up to 32|too large|checksum|mismatch|unsupported|pair (with|this|again)|unauthorized|forbidden|\b(400|401|403|413|415|422)\b/.test(
      message,
    )
  ) {
    return false;
  }
  return true;
}

function registerServiceWorker(): void {
  if (typeof navigator === 'undefined' || !('serviceWorker' in navigator)) return;
  if (!/^https?:$/.test(location.protocol)) return;
  try {
    const swUrl = new URL('sw.js', document.baseURI).toString();
    void navigator.serviceWorker.register(swUrl, { scope: './' }).catch(() => undefined);
  } catch {
    // Ignore unsupported SW contexts
  }
}

class CompanionApp {
  private pairing = new PairingVault();
  private stateMachine: ConnectionStateMachine;
  private queue: CaptureQueueItem[] = [];
  private currentStream: MediaStream | null = null;
  private projects: ProjectInfo[] = [];
  private syncedProjects: WorkspaceProjectSummary[] = [];
  private syncedMedia: WorkspaceMediaItem[] = [];
  private hubFallbackNotice = '';
  private selectedProjectId: string | null = null;
  private isProcessingQueue = false;
  private transferControls = new Map<string, TransferControl>();
  private workspace?: DesktopWorkspace;
  private miniPlayer?: GenerationMiniPlayer;
  private sidebarHub?: ProjectsDrawerView;
  private projectsTabHub?: ProjectsDrawerView;
  private drawerOpen = false;
  private lastHubFetchAt = 0;

  constructor() {
    applyDesignTokens();
    registerServiceWorker();

    this.stateMachine = new ConnectionStateMachine(this.pairing.device);
    this.selectedProjectId = StorageService.getSelectedProject();
    this.initUI();

    const workspaceEl = document.getElementById('desktop-workspace');
    if (workspaceEl) {
      this.workspace = new DesktopWorkspace(
        workspaceEl,
        () => this.stateMachine.getDevice(),
        () => ['connected_local', 'connected_remote'].includes(this.stateMachine.getStatus()),
        {
          onSnapshot: () => {
            this.updateMiniPlayer();
            this.updateProjectsHubs();
          },
          onAddChoice: choice => {
            if (choice === 'camera') {
              document.getElementById('home-camera-input')?.click();
            } else if (choice === 'library') {
              document.getElementById('file-input')?.click();
            } else if (choice === 'desktop_media') {
              if (window.innerWidth >= 768) {
                document.querySelector<HTMLButtonElement>('#app-sidebar-hub [data-hub-media-toggle]')?.click();
              } else {
                this.setDrawerOpen(true);
                document.querySelector<HTMLButtonElement>('#app-sidebar-hub [data-hub-media-toggle]')?.click();
              }
            }
          },
        },
      );
    }

    this.setupListeners();
    bindDeviceLock(this.pairing, () => this.lockWorkspace(), () => this.resumeWorkspace());
    if (!this.pairing.locked) this.openPairingLink();
  }

  private lockWorkspace(): void {
    const pairingDialog = document.querySelector<HTMLDialogElement>('#code-pairing');
    pairingDialog?.close();
    this.workspace?.closeOptions();
    this.setDrawerOpen(false);
    this.currentStream?.getTracks().forEach(track => track.stop());
    this.currentStream = null;

    for (const [id, control] of this.transferControls) {
      const item = this.queue.find(item => item.id === id);
      if (item?.status === 'importing') continue;
      if (item?.status === 'uploading') item.status = 'waiting_for_connection';
      control.cancel();
    }
    const remote = this.stateMachine.getDevice()?.remote;
    this.stateMachine.clearPairedDevice();
    if (remote && !this.queue.some(item => item.status === 'importing')) closePeerSession(remote.deviceId);
    this.renderQueue();
  }

  private resumeWorkspace(): void {
    const device = this.pairing.device;
    this.lastHubFetchAt = 0;
    if (device) this.stateMachine.setPairedDevice(device);
    if (document.querySelector('[data-screen="capture"]:not([hidden])')) void this.startCamera();
    this.openPairingLink();
  }

  private openPairingLink(): void {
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

    const tabs = ['home', 'capture', 'projects', 'transfers', 'settings'] as const;
    const tabletTabs = ['home', 'capture', 'transfers', 'settings'] as const;
    const navIcons = [
      'M3 10 12 3l9 7v11h-6v-7H9v7H3Z',
      'M3 7h4l2-3h6l2 3h4v14H3ZM16 14a4 4 0 1 1-8 0 4 4 0 0 1 8 0',
      'M3 5h7l2 3h9v13H3Z',
      'M3 4h18v16H3ZM3 14h5l2 3h4l2-3h5',
      'M12 3v3m0 12v3M3 12h3m12 0h3M6 6l2 2m8 8 2 2M6 18l2-2m8-8 2-2M16 12a4 4 0 1 1-8 0 4 4 0 0 1 8 0',
    ];
    const tabLabel = (tab: (typeof tabs)[number]) =>
      tab === 'home' ? 'Workspace' : tab === 'transfers' ? 'Activity' : tab[0].toUpperCase() + tab.slice(1);

    appEl.innerHTML = `
      <div class="app-shell" id="app-shell">
        <header class="app-header">
          <div class="header-left">
            <button type="button" class="icon-touch-btn" id="btn-drawer-toggle" aria-label="Open Projects and Media Library" aria-expanded="false">☰</button>
            <div class="brand">
              <svg width="24" height="24" viewBox="0 0 24 24" fill="none" aria-hidden="true">
                <path d="M12 2L2 7L12 12L22 7L12 2Z" stroke="#60A5FA" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
                <path d="M2 17L12 22L22 17" stroke="#A78BFA" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
                <path d="M2 12L12 17L22 12" stroke="#60A5FA" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
              </svg>
              <h1>Genie3D</h1>
            </div>
          </div>
          <nav class="tablet-nav" aria-label="Tablet sections">
            ${tabletTabs
              .map(
                (tab, idx) =>
                  `<button type="button" class="tablet-nav-btn ${idx === 0 ? 'active' : ''}" data-tab="${tab}" aria-current="${
                    idx === 0 ? 'page' : 'false'
                  }">${tabLabel(tab)}</button>`,
              )
              .join('')}
          </nav>
          <div class="status-badge" id="status-badge">
            <span class="status-dot" id="status-dot"></span>
            <span id="status-text">Unpaired</span>
          </div>
        </header>

        <div class="drawer-scrim" id="drawer-scrim" hidden></div>
        <aside class="app-sidebar" id="app-sidebar" aria-label="Projects and Media Library">
          <div class="sidebar-mobile-header">
            <span>Workspace Hub</span>
            <button type="button" class="icon-touch-btn" id="btn-drawer-close" aria-label="Close Projects drawer">×</button>
          </div>
          <div id="app-sidebar-hub"></div>
        </aside>

        <main class="app-main">
          <div data-screen="home">
            <details class="card" id="connection-card" open>
              <summary>Computer connection</summary>
              <div class="card-title">
                <span>Computer Connection</span>
                <button type="button" class="btn-secondary" id="btn-pair-toggle">Enter Code / Pair</button>
              </div>
              <div id="connection-details" style="font-size: 0.9rem; color: var(--text-secondary);">
                Not paired yet. Scan the QR code on your Genie3D computer screen, or tap "Enter Code / Pair".
              </div>
              <details style="margin-top:12px;font-size:0.8rem;color:var(--text-secondary)">
                <summary>Connection details</summary>
                <p id="connection-check-details" style="overflow-wrap:anywhere"></p>
                <button type="button" class="btn-secondary" id="btn-check-connection">Check connection again</button>
              </details>
            </details>

            <section class="card" id="desktop-workspace"></section>

            <section class="card scan-card" id="workspace-capture" aria-label="Add workspace input">
              <div class="scan-symbol" aria-hidden="true">⌖</div>
              <h2>Add workspace input</h2>
              <p>Photos arrive in desktop intake. Select “Stage in workspace” after receipt.</p>
              <input type="file" id="home-camera-input" accept="image/*" capture="environment" style="display: none;" />
              <div style="display: grid; grid-template-columns: 1fr 1fr; gap: 10px; width: 100%; margin-top: 10px;">
                <button type="button" class="btn-secondary" id="btn-home-camera">Camera</button>
                <button type="button" class="btn-secondary" id="btn-home-gallery">Photos</button>
              </div>
              <button type="button" class="btn-secondary" id="btn-open-capture" style="margin-top: 10px; width: 100%;">Open viewfinder</button>
            </section>

            <section class="card" hidden id="home-generation-section" style="display: none;">
              <div class="card-title">
                <span>Remote 3D Model Generation</span>
              </div>
              <p>Your photos are ready on the computer. Tap below to build the 3D model remotely:</p>
              <button type="button" class="btn-primary" id="btn-home-start-generation" style="width: 100%;">
                Generate 3D Model on Desktop
              </button>
              <div id="home-generation-status" style="display: none; margin-top: 10px;">
                <div id="home-generation-step">Starting generation on desktop...</div>
                <div class="queue-progress"><div class="queue-progress-bar" id="home-generation-bar" style="width: 0%;"></div></div>
              </div>
            </section>

            <section class="card" id="home-activity">
              <div class="card-title">
                <span>Transfers</span>
                <button type="button" class="btn-secondary" id="btn-open-transfers">Details</button>
              </div>
              <p id="home-queue" style="margin: 6px 0 10px; font-weight: 600;">0 pending</p>
              <button type="button" class="btn-secondary" id="home-cancel-all">Cancel all transfers</button>
              <div id="home-queue-list" class="queue-list" hidden></div>
            </section>
          </div>

          <div data-screen="projects" hidden>
            <section class="card">
              <div class="card-title">
                <span>Desktop Projects &amp; Media Library</span>
                <span id="project-count-badge" style="font-size: 0.75rem; color: var(--text-muted);">0 projects</span>
              </div>
              <div id="current-project-summary">Connect to synchronize the current desktop workspace.</div>
              <button type="button" class="btn-secondary" id="btn-project-workspace" style="margin: 8px 0 12px;">Open workspace</button>
              <div id="projects-tab-hub"></div>
              <select id="project-select" hidden style="width: 100%; padding: 8px; margin-top: 8px; background: var(--bg-base); border: 1px solid var(--border-subtle); color: var(--text-primary); border-radius: 8px;">
                <option value="">Default Intake</option>
              </select>
            </section>
          </div>

          <div data-screen="capture" hidden>
            <section class="card" style="padding: 10px;">
              <div class="viewfinder-container">
                <p id="camera-feedback" role="status">Open the camera or choose photos from your gallery.</p>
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
                <input type="file" id="file-input" accept="image/*,.heic,.heif" multiple style="display: none;" />
                <button type="button" class="btn-secondary" id="btn-gallery">Gallery</button>
                <button type="button" class="btn-shutter" id="btn-shutter" aria-label="Take Photo"></button>
                <button type="button" class="btn-secondary" id="btn-camera-toggle">Flip</button>
              </div>
            </section>
            <button type="button" class="btn-secondary" id="btn-capture-queue">View Transfers</button>
          </div>

          <div data-screen="transfers" hidden>
            <section class="card" id="activity-job" hidden></section>
            <button type="button" class="btn-secondary" id="btn-activity-workspace">Open workspace</button>
            <section class="card">
              <div class="card-title">
                <span>Upload Queue</span>
                <span id="queue-badge" style="font-size: 0.8rem; color: var(--accent-blue-light);">0 pending</span>
              </div>
              <div class="queue-toolbar">
                <button type="button" class="btn-secondary" id="btn-retry-failed">Retry Failed</button>
                <button type="button" class="btn-secondary" id="btn-new-batch">New Batch</button>
                <button type="button" class="btn-secondary" id="btn-cancel-all">Cancel all transfers</button>
              </div>
              <div class="queue-list" id="queue-list">
                <div style="font-size: 0.85rem; color: var(--text-muted); text-align: center; padding: 12px;">
                  No photos in transfer queue
                </div>
              </div>
            </section>
            <section class="card" hidden id="generation-section" style="display: none;">
              <div class="card-title"><span>Remote 3D Reconstruction</span></div>
              <p>Photos delivered to desktop intake. Trigger 3D mesh generation remotely:</p>
              <button type="button" class="btn-primary" id="btn-start-generation" style="width: 100%;">
                Generate 3D Model on Desktop
              </button>
              <div id="generation-status" style="display: none; margin-top: 10px;">
                <div id="generation-step">Starting generation on desktop...</div>
                <div class="queue-progress"><div class="queue-progress-bar" id="generation-bar" style="width: 0%;"></div></div>
              </div>
            </section>
          </div>

          <div data-screen="settings" hidden>
            <section class="card">
              <div class="card-title">DESKTOP CONNECTION</div>
              <p>Enter the desktop pairing code. Compare the verification number on both devices.</p>
              <div style="display:flex;flex-wrap:wrap;gap:8px;">
                <button type="button" class="btn-primary" id="btn-settings-pair">Pair Desktop</button>
                <button type="button" class="btn-secondary" id="btn-reconnect">Reconnect</button>
                <button type="button" class="btn-secondary" id="btn-forget">Forget Desktop</button>
              </div>
            </section>

            ${deviceLockSettings}

            <details class="card settings-advanced-card" id="settings-advanced">
              <summary>Advanced</summary>
              <div class="advanced-section">
                <h3>Upload &amp; Bandwidth</h3>
                <p class="advanced-copy">
                  Default 1600px JPEG (q=0.82) compression drastically shrinks upload time over cellular tunnels while preserving detail for 3D reconstruction &amp; Fusion.
                </p>
                <div class="quality-radio-group" role="radiogroup" aria-label="Photo Upload Quality">
                  <label class="quality-option">
                    <input type="radio" name="upload-quality" value="compressed" />
                    <span>
                      <strong>Compressed 1600px (Recommended)</strong>
                      <small>Fast uploads with EXIF orientation baked into pixels</small>
                    </span>
                  </label>
                  <label class="quality-option">
                    <input type="radio" name="upload-quality" value="original" />
                    <span>
                      <strong>Original Quality (Full Resolution)</strong>
                      <small>Transmits raw JPEG/PNG/WebP bytes &amp; full dimensions unmodified</small>
                    </span>
                  </label>
                </div>
                <p class="bandwidth-warning" id="upload-quality-warning" role="note" hidden>
                  Sending full-resolution photos dramatically increases cellular/tunnel upload time and bandwidth usage.
                </p>
              </div>

              <div class="advanced-section">
                <h3>3D Preview Cache</h3>
                <p class="advanced-copy" id="preview-cache-stats">IndexedDB LRU cache (max 32 previews / 64 MiB)</p>
                <button type="button" class="btn-secondary" id="btn-clear-preview-cache">Clear 3D Preview Cache</button>
              </div>
            </details>

            <section class="card">
              <h2>Companion test downloads</h2>
              <p><a href="https://mrgrumpypug.github.io/Genie3D-Companion-Pages/downloads/" target="_blank" rel="noopener">Android APK and unsigned iOS IPA</a></p>
              <p>The IPA requires signing before installation.</p>
            </section>
          </div>
        </main>

        <div class="mini-player-host" id="mini-player-slot" hidden></div>

        <nav class="bottom-nav" aria-label="Companion tabs">
          ${tabs
            .map(
              (tab, index) =>
                `<button type="button" class="nav-item ${index === 0 ? 'active' : ''}" data-tab="${tab}" aria-current="${
                  index === 0 ? 'page' : 'false'
                }"><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.7" aria-hidden="true"><path d="${
                  navIcons[index]
                }"/></svg><span>${tabLabel(tab)}</span></button>`,
            )
            .join('')}
        </nav>
      </div>
      ${deviceLockScreen}
    `;

    const miniSlot = document.getElementById('mini-player-slot');
    if (miniSlot) {
      this.miniPlayer = new GenerationMiniPlayer(miniSlot, {
        onControlTransfer: (id, action) => this.controlTransfer(id, action),
        onOpenWorkspace: () => this.showTab('home'),
        onOpenTransfers: () => this.showTab('transfers'),
      });
    }

    const hubCallbacks = {
      onNewProject: () => void this.createDesktopProject(),
      onOpenProject: (projectId: string) => void this.openDesktopProject(projectId),
      onSelectMedia: (item: WorkspaceMediaItem) => {
        if (item.kind === 'image') {
          void this.workspace?.refresh();
        }
        this.setDrawerOpen(false);
        this.showTab('home');
      },
      onRefresh: () => void this.refreshProjects(true),
    };

    const sidebarHubEl = document.getElementById('app-sidebar-hub');
    if (sidebarHubEl) this.sidebarHub = new ProjectsDrawerView(sidebarHubEl, hubCallbacks);

    const projectsTabHubEl = document.getElementById('projects-tab-hub');
    if (projectsTabHubEl) this.projectsTabHub = new ProjectsDrawerView(projectsTabHubEl, hubCallbacks);

    this.initAdvancedSettingsControls();
    this.bindEvents();
    this.renderQueue();
    this.updateProjectsHubs();
  }

  private initAdvancedSettingsControls(): void {
    const mode = StorageService.getUploadMode();
    const radios = document.querySelectorAll<HTMLInputElement>('input[name="upload-quality"]');
    const warning = document.getElementById('upload-quality-warning');
    const syncWarning = (current: UploadMode) => {
      if (warning) warning.hidden = current !== 'original';
    };

    radios.forEach(radio => {
      radio.checked = radio.value === mode;
      radio.addEventListener('change', () => {
        if (!radio.checked) return;
        const selected: UploadMode = radio.value === 'original' ? 'original' : 'compressed';
        StorageService.setUploadMode(selected);
        syncWarning(selected);
      });
    });
    syncWarning(mode);

    const refreshCacheStats = async () => {
      const statsEl = document.getElementById('preview-cache-stats');
      if (!statsEl) return;
      try {
        const stats = await preview3dCache.stats();
        statsEl.textContent = `${stats.count} cached preview(s) · ${(stats.totalBytes / 1048576).toFixed(2)} MiB / 64 MiB (${stats.backend})`;
      } catch {
        statsEl.textContent = '3D preview cache ready';
      }
    };

    document.getElementById('settings-advanced')?.addEventListener('toggle', e => {
      if ((e.target as HTMLDetailsElement).open) {
        void refreshCacheStats();
      }
    });

    document.getElementById('btn-clear-preview-cache')?.addEventListener('click', () => {
      void preview3dCache.clear().then(refreshCacheStats);
    });
  }

  private setDrawerOpen(open: boolean): void {
    this.drawerOpen = open;
    const sidebar = document.getElementById('app-sidebar');
    const scrim = document.getElementById('drawer-scrim');
    const toggle = document.getElementById('btn-drawer-toggle');
    sidebar?.classList.toggle('is-open', open);
    if (scrim) scrim.hidden = !open;
    toggle?.setAttribute('aria-expanded', String(open));
    if (open) {
      void this.refreshProjects(true);
    }
  }

  private updateMiniPlayer(): void {
    const snap = this.workspace?.getSnapshot();
    this.miniPlayer?.update({
      job: snap?.job,
      project: snap?.project,
      queue: this.queue,
    });
  }

  private updateProjectsHubs(): void {
    const status = this.stateMachine.getStatus();
    const connected = status === 'connected_local' || status === 'connected_remote';
    const snap = this.workspace?.getSnapshot();
    const payload = {
      connected,
      activeProjectName: snap?.project || '',
      projects: this.syncedProjects,
      media: this.syncedMedia,
      unsupportedNotice: this.hubFallbackNotice,
    };
    this.sidebarHub?.setData(payload);
    this.projectsTabHub?.setData(payload);
  }

  private async startCamera(facingMode: 'environment' | 'user' = 'environment'): Promise<void> {
    const video = document.getElementById('viewfinder') as HTMLVideoElement;
    if (!video || this.pairing.locked) return;

    if (this.currentStream) {
      this.currentStream.getTracks().forEach(t => t.stop());
    }

    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode, width: { ideal: 1920 }, height: { ideal: 1080 } },
        audio: false,
      });
      if (this.pairing.locked) {
        stream.getTracks().forEach(track => track.stop());
        return;
      }
      this.currentStream = stream;
      video.srcObject = this.currentStream;
      const feedback = document.getElementById('camera-feedback');
      if (feedback) feedback.hidden = true;
    } catch {
      const feedback = document.getElementById('camera-feedback');
      if (feedback) {
        feedback.hidden = false;
        feedback.textContent = 'Camera unavailable. Allow camera access or choose photos from Gallery.';
      }
    }
  }

  private bindEvents(): void {
    document.getElementById('btn-drawer-toggle')?.addEventListener('click', () => this.setDrawerOpen(!this.drawerOpen));
    document.getElementById('btn-drawer-close')?.addEventListener('click', () => this.setDrawerOpen(false));
    document.getElementById('drawer-scrim')?.addEventListener('click', () => this.setDrawerOpen(false));

    for (const id of ['btn-cancel-all', 'home-cancel-all']) {
      document.getElementById(id)?.addEventListener('click', () => {
        for (const item of this.queue) {
          if (['pending', 'uploading', 'paused', 'failed', 'waiting_for_connection'].includes(item.status)) {
            this.controlTransfer(item.id, 'cancel');
          }
        }
      });
    }
    for (const id of ['queue-list', 'home-queue-list']) {
      document.getElementById(id)?.addEventListener('click', event => {
        const button = (event.target as Element).closest<HTMLButtonElement>('button[data-transfer]');
        if (button) this.controlTransfer(button.dataset.transfer!, button.dataset.action!);
      });
    }
    document.querySelectorAll<HTMLButtonElement>('[data-tab]').forEach(button =>
      button.addEventListener('click', () => this.showTab(button.dataset.tab!)),
    );
    document.getElementById('btn-activity-workspace')?.addEventListener('click', () => this.showTab('home'));
    document.getElementById('btn-project-workspace')?.addEventListener('click', () => this.showTab('home'));
    document.getElementById('btn-open-capture')?.addEventListener('click', () => this.showTab('capture'));
    for (const id of ['btn-open-transfers', 'btn-capture-queue']) {
      document.getElementById(id)?.addEventListener('click', () => this.showTab('transfers'));
    }
    document.getElementById('btn-settings-pair')?.addEventListener('click', () => this.showCodePairing());
    document.getElementById('btn-reconnect')?.addEventListener('click', () => this.stateMachine.connect());
    document.getElementById('btn-forget')?.addEventListener('click', async () => {
      try {
        await this.pairing.save(null);
        location.reload();
      } catch (error) {
        alert(error instanceof Error ? error.message : 'Could not forget the desktop.');
      }
    });
    document.getElementById('btn-retry-failed')?.addEventListener('click', () => {
      const connStatus = this.stateMachine.getStatus();
      const online = connStatus === 'connected_local' || connStatus === 'connected_remote';
      for (const item of this.queue) {
        if (item.status === 'failed') {
          item.status = online ? 'pending' : 'waiting_for_connection';
          item.errorMessage = undefined;
        }
      }
      this.renderQueue();
      if (online) {
        void this.processQueue();
      } else if (this.stateMachine.getDevice()) {
        void this.stateMachine.connect();
      }
    });
    document.getElementById('btn-new-batch')?.addEventListener('click', () => {
      if (this.isProcessingQueue || (document.getElementById('btn-start-generation') as HTMLButtonElement)?.disabled) return;
      for (const item of this.queue) URL.revokeObjectURL(item.previewUrl);
      this.queue = [];
      this.renderQueue();
    });
    let facing: 'environment' | 'user' = 'environment';
    document.getElementById('btn-camera-toggle')?.addEventListener('click', () => {
      facing = facing === 'environment' ? 'user' : 'environment';
      void this.startCamera(facing);
    });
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
        void (async () => {
          for (const file of Array.from(target.files || [])) {
            try {
              await this.enqueueFile(file);
            } catch (error) {
              alert(String(error));
              break;
            }
          }
          target.value = '';
        })();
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
    document.querySelectorAll<HTMLElement>('[data-screen]').forEach(screen => {
      screen.hidden = screen.dataset.screen !== tab;
    });
    document.querySelectorAll<HTMLButtonElement>('[data-tab]').forEach(button => {
      const active = button.dataset.tab === tab;
      button.classList.toggle('active', active);
      button.setAttribute('aria-current', active ? 'page' : 'false');
    });
    if (tab === 'capture') void this.startCamera();
    else {
      this.currentStream?.getTracks().forEach(track => track.stop());
      this.currentStream = null;
    }
    if (tab === 'projects') void this.refreshProjects(true);
  }

  private setupListeners(): void {
    document.getElementById('btn-check-connection')?.addEventListener('click', () => void this.stateMachine.connect());
    this.stateMachine.addListener((status, msg) => {
      const dot = document.getElementById('status-dot');
      const text = document.getElementById('status-text');
      const details = document.getElementById('connection-details');
      if (!dot || !text || !details) return;

      void this.workspace?.refresh();
      dot.className = 'status-dot';
      const dev = this.stateMachine.getDevice();
      const connectionCard = document.getElementById('connection-card') as HTMLDetailsElement | null;
      if (connectionCard) {
        const online = status === 'connected_local' || status === 'connected_remote';
        if (connectionCard.dataset.online !== String(online)) connectionCard.open = !online;
        connectionCard.dataset.online = String(online);
      }
      const checkDetails = document.getElementById('connection-check-details');
      if (checkDetails) {
        const connection =
          dev?.remote?.service === PEER_SERVICE
            ? 'Peer connection'
            : dev?.remote
              ? 'Direct HTTPS'
              : dev
                ? 'Local Wi-Fi connection'
                : 'Not paired';
        checkDetails.textContent = `${CONNECTION_BUILD}. ${connection}. ${msg || status}.`;
      }
      switch (status) {
        case 'connected_local':
          dot.classList.add('online');
          text.textContent = 'Remote online';
          details.textContent = `Connected to your Genie3D computer on Wi-Fi. Ready to send photos.`;
          void this.refreshProjects();
          void this.processQueue();
          break;
        case 'connected_remote':
          dot.classList.add('online');
          text.textContent = 'Remote online';
          details.textContent = 'Connected to your Genie3D computer. Choose or take photos below to send them automatically.';
          void this.refreshProjects();
          void this.processQueue();
          break;
        case 'connecting':
        case 'authenticating':
        case 'reconnecting':
          dot.classList.add('warning');
          text.textContent = 'Connecting…';
          details.textContent = 'Checking the saved secure connection. Keep Genie3D open on your computer.';
          break;
        case 'paired_offline':
        case 'connection_failed':
          text.textContent = 'Remote offline';
          details.textContent = 'Paired · Will connect automatically when Genie3D is open.';
          break;
        default:
          text.textContent = 'Unpaired';
          details.textContent = 'Not paired yet. Scan the QR code on your Genie3D computer screen, or tap "Enter Code / Pair".';
      }
      this.updateProjectsHubs();
      this.updateMiniPlayer();
    });

    if (this.stateMachine.getDevice()) {
      void this.stateMachine.connect();
    }
  }

  private showCodePairing(initialCode = '', autoStart = false): void {
    if (this.pairing.locked || document.getElementById('code-pairing')) return;
    const dialog = document.createElement('dialog');
    dialog.id = 'code-pairing';
    const cancellation = new AbortController();
    dialog.style.cssText =
      'max-width:360px;width:calc(100% - 32px);margin:auto;background:#13151E;color:#F8FAFC;border:1px solid rgba(210,225,255,0.2);border-radius:24px;padding:24px;text-align:center';
    dialog.innerHTML = `<form><h2>Connect to Genie3D</h2><p style="margin:8px 0;color:#E2E8F0">Enter the 8-letter code shown on your computer screen, then confirm the matching 6-digit number.</p><label for="pair-code">Pairing code</label><input id="pair-code" autocomplete="off" autocapitalize="characters" spellcheck="false" maxlength="9" required pattern="[A-Za-z2-9 -]{8,9}" placeholder="XXXX-XXXX" style="width:100%;box-sizing:border-box;text-align:center;text-transform:uppercase;font-size:28px;font-weight:800;letter-spacing:.1em;margin:16px 0;min-height:48px;background:#07070E;color:#F8FAFC;border:1px solid rgba(59,130,246,0.35);border-radius:12px" /><p id="pair-feedback" role="status" aria-live="polite" style="font-size:1.05rem;font-weight:700;color:#93c5fd;min-height:1.5em;"></p><div style="display:flex;gap:8px;justify-content:center"><button type="submit" class="btn-primary">Connect</button><button type="button" id="pair-cancel" class="btn-secondary">Close</button></div><details style="margin-top:18px;text-align:left"><summary>Existing local pairing link</summary><label for="pair-local">Connection link or JSON</label><input id="pair-local" style="width:100%;min-height:44px;margin:8px 0;padding:8px;background:#07070E;color:#F8FAFC;border:1px solid rgba(59,130,246,0.2);border-radius:8px" /><button type="button" id="pair-local-connect" class="btn-secondary">Connect locally</button></details></form>`;

    const input = dialog.querySelector<HTMLInputElement>('#pair-code')!;
    if (initialCode.startsWith('https://')) {
      const fields = new URLSearchParams(new URL(initialCode).hash.slice(1));
      input.value = fields.get('code') || '';
    } else input.value = initialCode;

    const feedback = dialog.querySelector<HTMLParagraphElement>('#pair-feedback')!;
    const submit = dialog.querySelector<HTMLButtonElement>('button[type=submit]')!;
    dialog.querySelector('#pair-cancel')!.addEventListener('click', () => dialog.close());
    dialog.addEventListener('close', () => {
      cancellation.abort();
      dialog.remove();
    });
    dialog.querySelector('#pair-local-connect')!.addEventListener('click', async () => {
      const value = dialog.querySelector<HTMLInputElement>('#pair-local')!.value;
      if (!value) return;
      try {
        await this.handlePairingInput(value);
        dialog.close();
      } catch (error) {
        feedback.textContent = error instanceof Error ? error.message : 'Local pairing failed.';
      }
    });

    const runPair = async () => {
      submit.disabled = true;
      input.disabled = true;
      feedback.textContent = 'Connecting to your computer…';
      try {
        const saved = this.pairing.device?.remote;
        const known = saved?.service?.startsWith('direct:https://')
          ? { service: saved.service, desktopPublicKey: saved.desktopPublicKey, tlsPin: saved.tlsPin }
          : undefined;
        const targetCode = initialCode.startsWith('https://') ? initialCode : input.value;
        const isDirect = targetCode.includes('address=') || Boolean(known);
        const remote = await requestPairing(
          isDirect ? '' : PEER_SERVICE,
          targetCode,
          'Companion Web',
          number => {
            feedback.innerHTML = `Confirm this number on your computer:<br><strong style="font-size:2rem;letter-spacing:.15em;color:#fff;display:block;margin-top:6px;">${escapeText(
              number,
            )}</strong>`;
          },
          cancellation.signal,
          known,
        );
        const record = {
          deviceId: remote.deviceId,
          deviceName: remote.name,
          desktopEndpoint: remote.service,
          desktopFingerprint: remote.desktopPublicKey,
          accessToken: remote.deviceToken,
          pairedAt: Date.now(),
          remote,
        };
        cancellation.signal.throwIfAborted();
        await this.pairing.save(record);
        this.stateMachine.setPairedDevice(record);
        dialog.close();
      } catch (error) {
        feedback.textContent = error instanceof Error ? error.message : 'Pairing failed.';
      } finally {
        submit.disabled = false;
        input.disabled = false;
      }
    };

    dialog.querySelector('form')!.addEventListener('submit', event => {
      event.preventDefault();
      void runPair();
    });
    document.body.append(dialog);
    dialog.showModal();
    input.focus();
    if (autoStart && input.value.replace(/[ -]/g, '').length === 8) {
      void runPair();
    }
  }

  private async handlePairingInput(input: string): Promise<void> {
    let endpoint: string;
    let token: string;
    if (input.startsWith('http')) {
      const url = new URL(input);
      endpoint = `${url.protocol}//${url.host}`;
      token = url.searchParams.get('token') || url.hash.replace('#token=', '');
    } else {
      const parsed = JSON.parse(input);
      endpoint = parsed.endpoint;
      token = parsed.sid || parsed.token;
    }
    if (!endpoint || !token) throw new Error('Enter a connection link with its pairing token.');
    const record = {
      deviceId: crypto.randomUUID(),
      deviceName: 'Companion Web',
      desktopEndpoint: endpoint,
      desktopFingerprint: 'verified',
      accessToken: token,
      pairedAt: Date.now(),
    };
    await this.pairing.save(record);
    this.stateMachine.setPairedDevice(record);
  }

  private async refreshProjects(force = false): Promise<void> {
    const dev = this.stateMachine.getDevice();
    if (!dev) return;
    if (!force && Date.now() - this.lastHubFetchAt < 5000) return;
    this.lastHubFetchAt = Date.now();

    try {
      if (dev.remote) {
        const select = document.getElementById('project-select');
        if (select) select.hidden = true;
        const badge = document.getElementById('project-count-badge');
        try {
          const [projReply, mediaReply] = await Promise.all([
            ApiService.fetchWorkspaceProjects(dev, { offset: 0, limit: 20 }),
            ApiService.fetchWorkspaceMediaList(dev, { offset: 0, limit: 20, kind: 'all' }).catch(() => ({
              items: [],
              total: 0,
              offset: 0,
              limit: 20,
              hasMore: false,
            })),
          ]);
          this.syncedProjects = projReply.projects;
          this.syncedMedia = mediaReply.items;
          this.hubFallbackNotice = '';
          if (badge) badge.textContent = `${projReply.total} project(s)`;
        } catch {
          this.syncedProjects = [];
          this.syncedMedia = [];
          this.hubFallbackNotice = 'Project list sync requires Genie3D Desktop v2+. Current workspace stays active.';
          if (badge) badge.textContent = 'Current workspace';
          await this.workspace?.refresh();
        }
        this.updateProjectsHubs();
        return;
      }

      this.projects = await ApiService.fetchProjects(dev);
      this.syncedProjects = this.projects.map(p => ({
        id: p.id,
        name: p.name,
        updatedAt: p.updatedAt,
        photoCount: p.photoCount,
      }));
      this.hubFallbackNotice = '';
      const select = document.getElementById('project-select') as HTMLSelectElement;
      const badge = document.getElementById('project-count-badge');
      if (badge) badge.textContent = `${this.projects.length} project(s)`;
      if (select) {
        select.hidden = false;
        select.disabled = false;
        select.innerHTML =
          '<option value="">Default Intake</option>' +
          this.projects
            .map(p => `<option value="${escapeText(p.id)}">${escapeText(p.name)} (${p.photoCount} photos)</option>`)
            .join('');
      }
      this.updateProjectsHubs();
    } catch {
      this.updateProjectsHubs();
    }
  }

  private async openDesktopProject(projectId: string): Promise<void> {
    const dev = this.stateMachine.getDevice();
    if (!dev?.remote) {
      StorageService.setSelectedProject(projectId);
      this.selectedProjectId = projectId;
      return;
    }
    try {
      const snap = this.workspace?.getSnapshot();
      const reply = await ApiService.openWorkspaceProject(dev, {
        projectId,
        revision: snap?.revision,
        selectedIds: snap?.inputs.filter(i => i.selected).map(i => i.id),
      });
      this.workspace?.applyAuthoritativeSnapshot(reply.workspace);
      this.setDrawerOpen(false);
      this.showTab('home');
      void this.refreshProjects(true);
    } catch (error) {
      this.hubFallbackNotice = error instanceof Error ? error.message : String(error);
      this.updateProjectsHubs();
    }
  }

  private async createDesktopProject(): Promise<void> {
    const dev = this.stateMachine.getDevice();
    if (!dev?.remote) return;
    try {
      const snap = this.workspace?.getSnapshot();
      const reply = await ApiService.createWorkspaceProject(dev, {
        revision: snap?.revision,
        selectedIds: snap?.inputs.filter(i => i.selected).map(i => i.id),
      });
      this.workspace?.applyAuthoritativeSnapshot(reply.workspace);
      this.setDrawerOpen(false);
      this.showTab('home');
      void this.refreshProjects(true);
    } catch (error) {
      this.hubFallbackNotice = error instanceof Error ? error.message : String(error);
      this.updateProjectsHubs();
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
    canvas.toBlob(
      blob => {
        if (blob) {
          const filename = `scan-${Date.now()}.jpg`;
          const file = new File([blob], filename, { type: 'image/jpeg', lastModified: Date.now() });
          void this.enqueueFile(file);
        }
      },
      'image/jpeg',
      0.95,
    );
  }

  private async enqueueFile(file: File): Promise<void> {
    if (file.size > RAW_MEMORY_CAP_BYTES) {
      throw new Error('Selected photo exceeds the 128 MiB browser decoding safety limit.');
    }

    const mode = StorageService.getUploadMode();
    const prepared = await prepareImageForUpload(file, mode);
    const outFile = prepared.file;

    if (
      this.queue.length >= MAX_QUEUE_COUNT ||
      outFile.size > MAX_UPLOAD_ITEM_BYTES ||
      this.queue.reduce((sum, item) => sum + item.file.size, 0) + outFile.size > MAX_QUEUE_TOTAL_BYTES
    ) {
      throw new Error('Choose up to 20 photos, 32 MiB each and 64 MiB total.');
    }

    const previewUrl = URL.createObjectURL(outFile);
    const sha256 = await ApiService.calculateSha256(outFile);
    const connStatus = this.stateMachine.getStatus();
    const isConnected = connStatus === 'connected_local' || connStatus === 'connected_remote';
    const item: CaptureQueueItem = {
      id: crypto.randomUUID(),
      file: outFile,
      previewUrl,
      status: isConnected ? 'pending' : 'waiting_for_connection',
      progressPercent: 0,
      sha256,
      targetProjectId: this.selectedProjectId || undefined,
      uploadMetadata: prepared.metadata,
      addedAt: Date.now(),
    };
    this.queue.push(item);
    this.renderQueue();
    if (isConnected) {
      void this.processQueue();
    } else if (this.stateMachine.getDevice() && (connStatus === 'paired_offline' || connStatus === 'connection_failed')) {
      void this.stateMachine.connect();
    }
  }

  private renderQueue(): void {
    const list = document.getElementById('queue-list');
    const homeList = document.getElementById('home-queue-list');
    const badge = document.getElementById('queue-badge');
    const genSection = document.getElementById('generation-section');
    const homeGenSection = document.getElementById('home-generation-section');
    if (!list) return;

    const pending = this.queue.filter(q =>
      ['pending', 'waiting_for_connection', 'uploading', 'paused', 'importing'].includes(q.status),
    ).length;
    const verified = this.queue.filter(q => q.status === 'uploaded_and_verified').length;
    const retry = document.getElementById('btn-retry-failed') as HTMLButtonElement | null;
    if (retry) retry.disabled = !this.queue.some(item => item.status === 'failed');
    for (const id of ['btn-cancel-all', 'home-cancel-all']) {
      const button = document.getElementById(id) as HTMLButtonElement | null;
      if (button) {
        button.disabled = !this.queue.some(item =>
          ['pending', 'uploading', 'paused', 'failed', 'waiting_for_connection'].includes(item.status),
        );
      }
    }
    if (badge) badge.textContent = `${pending} pending`;
    const homeQueue = document.getElementById('home-queue');
    if (homeQueue) homeQueue.textContent = `${pending} pending · ${verified} sent to computer`;

    if (genSection) genSection.style.display = verified > 0 ? 'block' : 'none';
    if (homeGenSection) homeGenSection.style.display = verified > 0 ? 'block' : 'none';

    this.updateMiniPlayer();

    if (this.queue.length === 0) {
      list.innerHTML = `<div style="font-size: 0.85rem; color: var(--text-muted); text-align: center; padding: 12px;">No photos in transfer queue</div>`;
      if (homeList) homeList.innerHTML = '';
      return;
    }

    const itemsHtml = this.queue
      .map(
        item => `
      <div class="queue-item" data-transfer-row="${item.id}" data-render-state="${item.status}:${escapeText(item.errorMessage || '')}">
        <img class="queue-thumb" src="${item.previewUrl}" alt="thumb" />
        <div class="queue-details">
          <div style="font-weight: 500;">${escapeText(item.file.name)}</div>
          <div class="queue-status" style="color: var(--text-muted); font-size: 0.75rem;">${
            item.status === 'uploaded_and_verified'
              ? '✓ Sent to computer'
              : item.status === 'cancelled'
                ? 'Cancelled'
                : item.status === 'paused'
                  ? 'Paused'
                  : item.status === 'failed'
                    ? 'Failed'
                    : item.status === 'importing'
                      ? 'Verifying delivery…'
                      : item.status === 'waiting_for_connection'
                        ? 'Queued · Waiting for connection'
                        : `${item.status === 'pending' ? 'Waiting' : 'Uploading'} (${item.progressPercent}%)`
          }${
            item.uploadMetadata
              ? ` · ${item.uploadMetadata.encodedWidth}×${item.uploadMetadata.encodedHeight} · ${(
                  (item.uploadMetadata.encodedBytes || item.file.size) / 1024
                ).toFixed(0)} KiB (${item.uploadMetadata.uploadMode})`
              : ''
          }</div>
          ${item.errorMessage ? `<p role="alert">${escapeText(item.errorMessage)}</p>` : ''}
          <div class="queue-progress">
            <div class="queue-progress-bar" style="width: ${item.progressPercent}%;"></div>
          </div>
        </div>
        ${
          ['pending', 'waiting_for_connection', 'uploading', 'paused'].includes(item.status)
            ? `<div class="queue-file-controls">
          <svg class="transfer-ring" viewBox="0 0 40 40" role="img" aria-label="${item.progressPercent}% uploaded"><circle class="transfer-ring-track" cx="20" cy="20" r="16"/><circle class="transfer-ring-value" cx="20" cy="20" r="16" pathLength="100" stroke-dasharray="100" stroke-dashoffset="${
                100 - item.progressPercent
              }"/><text x="20" y="24">${item.progressPercent}%</text></svg>
          <button type="button" class="transfer-button" data-transfer="${item.id}" data-action="${
                item.status === 'paused' ? 'resume' : 'pause'
              }" aria-label="${item.status === 'paused' ? 'Resume' : 'Pause'} ${escapeText(item.file.name)}" title="${
                item.status === 'paused' ? 'Resume' : 'Pause'
              }"><svg viewBox="0 0 24 24" aria-hidden="true">${
                item.status === 'paused' ? '<path d="m8 5 11 7-11 7z"/>' : '<path d="M7 5h3v14H7zM14 5h3v14h-3z"/>'
              }</svg></button>
          <button type="button" class="transfer-button transfer-stop" data-transfer="${item.id}" data-action="cancel" aria-label="Cancel ${escapeText(
                item.file.name,
              )}" title="Cancel transfer"><svg viewBox="0 0 24 24" aria-hidden="true"><rect x="6" y="6" width="12" height="12" rx="2"/></svg></button>
        </div>`
            : ''
        }
      </div>
    `,
      )
      .join('');

    this.updateQueueRows(list, itemsHtml);
    if (homeList) this.updateQueueRows(homeList, itemsHtml);
  }

  private updateQueueRows(container: HTMLElement, html: string): void {
    const template = document.createElement('template');
    template.innerHTML = html;
    const ids = new Set<string>();
    [...template.content.children].forEach((element, index) => {
      const fresh = element as HTMLElement;
      const id = fresh.dataset.transferRow!;
      ids.add(id);
      const existing = [...container.children].find(
        child => (child as HTMLElement).dataset.transferRow === id,
      ) as HTMLElement | undefined;
      let row = fresh;
      if (existing && existing.dataset.renderState === fresh.dataset.renderState) {
        row = existing;
        row.querySelector('.queue-status')!.textContent = fresh.querySelector('.queue-status')!.textContent;
        (row.querySelector('.queue-progress-bar') as HTMLElement).style.width = (
          fresh.querySelector('.queue-progress-bar') as HTMLElement
        ).style.width;
        const ring = row.querySelector('.transfer-ring');
        const nextRing = fresh.querySelector('.transfer-ring');
        if (ring && nextRing) {
          ring.setAttribute('aria-label', nextRing.getAttribute('aria-label')!);
          ring.querySelector('text')!.textContent = nextRing.querySelector('text')!.textContent;
          ring.querySelector('.transfer-ring-value')!.setAttribute(
            'stroke-dashoffset',
            nextRing.querySelector('.transfer-ring-value')!.getAttribute('stroke-dashoffset')!,
          );
        }
      } else if (existing) {
        existing.replaceWith(fresh);
      }
      const at = container.children[index];
      if (at !== row) container.insertBefore(row, at || null);
    });
    for (const child of [...container.children]) {
      if (!ids.has((child as HTMLElement).dataset.transferRow || '')) child.remove();
    }
  }

  private controlTransfer(id: string, action: string): void {
    const item = this.queue.find(value => value.id === id);
    if (!item || ['uploaded_and_verified', 'importing', 'cancelled'].includes(item.status)) return;
    const control = this.transferControls.get(id);
    if (action === 'cancel') {
      item.status = 'cancelled';
      item.errorMessage = undefined;
      control?.cancel();
    } else if (action === 'pause' && ['pending', 'waiting_for_connection', 'uploading'].includes(item.status)) {
      item.status = 'paused';
      control?.pause();
      if (control && !this.stateMachine.getDevice()?.remote) control.cancel();
    } else if (action === 'resume' && item.status === 'paused') {
      const connStatus = this.stateMachine.getStatus();
      const online = connStatus === 'connected_local' || connStatus === 'connected_remote';
      item.status = control && !control.signal.aborted ? 'uploading' : online ? 'pending' : 'waiting_for_connection';
      control?.resume();
    }
    this.renderQueue();
    void this.processQueue();
  }

  private async processQueue(): Promise<void> {
    if (this.isProcessingQueue) return;
    const device = this.stateMachine.getDevice();
    const status = this.stateMachine.getStatus();
    if (!device || (status !== 'connected_local' && status !== 'connected_remote')) {
      return;
    }

    const next = this.queue.find(q => q.status === 'pending' || q.status === 'waiting_for_connection');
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
        {
          transferId: next.id,
          signal: control.signal,
          waitUntilReady: () => control.waitUntilReady(),
          onCommit: () => {
            next.status = 'importing';
            this.renderQueue();
          },
          metadata: next.uploadMetadata,
        },
      );
      next.transferId = receipt.photoId;
      next.status = 'uploaded_and_verified';
      next.progressPercent = 100;
    } catch (e) {
      const currentStatus = this.queue.find(item => item.id === next.id)?.status;
      if (!control.signal.aborted && currentStatus !== 'cancelled' && currentStatus !== 'paused') {
        if (isTransientTransferError(e)) {
          next.status = 'waiting_for_connection';
          next.errorMessage = undefined;
          void this.stateMachine.connect();
        } else {
          next.status = 'failed';
          next.errorMessage = String(e);
        }
      }
    } finally {
      this.transferControls.delete(next.id);
      this.isProcessingQueue = false;
      this.renderQueue();
      if (this.pairing.locked && device.remote) closePeerSession(device.remote.deviceId);
      if (next.status !== 'waiting_for_connection' || control.signal.aborted) {
        void this.processQueue();
      }
    }
  }

  private async triggerRemoteGeneration(): Promise<void> {
    this.showTab('home');
    await this.workspace?.refresh();
  }
}

window.addEventListener('DOMContentLoaded', () => {
  new CompanionApp();
});
