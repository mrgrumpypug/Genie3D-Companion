import type {
  WorkspaceMediaItem,
  WorkspaceMediaKind,
  WorkspaceProjectSummary,
} from '../../../../packages/pairing-client/workspace';

export interface ProjectsDrawerCallbacks {
  onNewProject: () => void;
  onOpenProject: (projectId: string) => void;
  onSelectMedia: (item: WorkspaceMediaItem) => void;
  onRefresh: () => void;
}

const escapeHtml = (value: unknown): string =>
  String(value ?? '').replace(/[&<>"']/g, ch => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]!));

export class ProjectsDrawerView {
  private projects: WorkspaceProjectSummary[] = [];
  private media: WorkspaceMediaItem[] = [];
  private query = '';
  private viewMode: 'list' | 'grid' = 'list';
  private mediaOpen = false;
  private mediaKind: 'all' | WorkspaceMediaKind = 'all';
  private unsupportedNotice = '';
  private connected = false;
  private activeProjectName = '';

  constructor(private host: HTMLElement, private callbacks: ProjectsDrawerCallbacks) {
    this.host.addEventListener('click', event => {
      const target = (event.target as HTMLElement).closest<HTMLElement>('button');
      if (!target) return;
      if (target.dataset.hubNew === 'true') this.callbacks.onNewProject();
      else if (target.dataset.hubRefresh === 'true') this.callbacks.onRefresh();
      else if (target.dataset.hubView) {
        this.viewMode = target.dataset.hubView as 'list' | 'grid';
        this.render();
      } else if (target.dataset.hubMediaToggle === 'true') {
        this.mediaOpen = !this.mediaOpen;
        this.render();
      } else if (target.dataset.mediaFilter) {
        this.mediaKind = target.dataset.mediaFilter as 'all' | WorkspaceMediaKind;
        this.render();
      } else if (target.dataset.openProject) {
        this.callbacks.onOpenProject(target.dataset.openProject);
      } else if (target.dataset.selectMedia) {
        const found = this.media.find(m => m.id === target.dataset.selectMedia);
        if (found) this.callbacks.onSelectMedia(found);
      }
    });

    this.host.addEventListener('input', event => {
      const input = event.target as HTMLInputElement;
      if (input.dataset.hubSearch === 'true') {
        this.query = input.value;
        this.render();
      }
    });

    this.render();
  }

  public setData(params: {
    connected: boolean;
    activeProjectName?: string;
    projects?: WorkspaceProjectSummary[];
    media?: WorkspaceMediaItem[];
    unsupportedNotice?: string;
  }): void {
    this.connected = params.connected;
    if (params.activeProjectName !== undefined) this.activeProjectName = params.activeProjectName;
    if (params.projects) this.projects = params.projects;
    if (params.media) this.media = params.media;
    this.unsupportedNotice = params.unsupportedNotice || '';
    this.render();
  }

  private render(): void {
    const q = this.query.trim().toLowerCase();
    const filteredProjects = this.projects.filter(
      p => !q || p.name.toLowerCase().includes(q) || (p.stage || '').toLowerCase().includes(q),
    );
    const filteredMedia = this.media.filter(
      m =>
        (this.mediaKind === 'all' || m.kind === this.mediaKind) &&
        (!q || m.name.toLowerCase().includes(q)),
    );

    const projectsMarkup = !this.connected
      ? `<p class="hub-empty">Pair &amp; connect to sync desktop projects.</p>`
      : this.unsupportedNotice
        ? `<div class="hub-fallback">
            <strong>${escapeHtml(this.activeProjectName || 'Current Desktop Project')}</strong>
            <p>${escapeHtml(this.unsupportedNotice)}</p>
          </div>`
        : filteredProjects.length === 0
          ? `<p class="hub-empty">No matching projects.</p>`
          : this.viewMode === 'grid'
            ? `<div class="project-folder-grid">${filteredProjects
                .map(
                  p => `<button type="button" class="futuristic-folder-container ${p.isActive ? 'is-active' : ''}" data-open-project="${escapeHtml(p.id)}">
                    <span class="folder-tab" aria-hidden="true"></span>
                    <span class="folder-body">
                      <strong>${escapeHtml(p.name)}</strong>
                      <small>${p.photoCount} photos · ${escapeHtml(p.stage || 'Input')}</small>
                    </span>
                  </button>`,
                )
                .join('')}</div>`
            : `<div class="project-list">${filteredProjects
                .map(
                  p => `<button type="button" class="project-list-row ${p.isActive ? 'is-active' : ''}" data-open-project="${escapeHtml(p.id)}">
                    <span class="project-list-name">${escapeHtml(p.name)}</span>
                    <small class="project-list-meta">${p.photoCount} · ${escapeHtml(p.stage || 'Input')}</small>
                  </button>`,
                )
                .join('')}</div>`;

    const mediaMarkup = this.mediaOpen
      ? `<div class="hub-media-body">
          <div class="hub-media-filters" role="group" aria-label="Filter media">
            ${(['all', 'image', 'mesh', 'concept'] as const)
              .map(
                kind =>
                  `<button type="button" class="pill-chip ${this.mediaKind === kind ? 'is-active' : ''}" data-media-filter="${kind}">${
                    kind[0].toUpperCase() + kind.slice(1)
                  }</button>`,
              )
              .join('')}
          </div>
          ${
            filteredMedia.length === 0
              ? '<p class="hub-empty">No desktop media items available.</p>'
              : `<div class="hub-media-list">${filteredMedia
                  .map(
                    item => `<button type="button" class="hub-media-row" data-select-media="${escapeHtml(item.id)}">
                      ${
                        item.previewData
                          ? `<img src="${escapeHtml(item.previewData)}" alt="" class="hub-media-thumb">`
                          : `<span class="hub-media-badge">${escapeHtml(item.kind.toUpperCase())}</span>`
                      }
                      <span class="hub-media-name">${escapeHtml(item.name)}</span>
                    </button>`,
                  )
                  .join('')}</div>`
          }
        </div>`
      : '';

    this.host.innerHTML = `
      <div class="project-hub-shell">
        <div class="project-hub-actions">
          <button type="button" class="btn-primary hub-new-btn" data-hub-new="true" ${!this.connected ? 'disabled' : ''}>+ New project</button>
          <button type="button" class="btn-secondary hub-refresh-btn" data-hub-refresh="true" aria-label="Refresh projects" ${!this.connected ? 'disabled' : ''}>↻</button>
        </div>
        <div class="hub-search-wrap">
          <input type="search" class="hub-search-input" data-hub-search="true" value="${escapeHtml(this.query)}" placeholder="Search projects &amp; media…" aria-label="Search projects and media" />
        </div>
        <div class="hub-section-bar">
          <span class="hub-section-title">Projects</span>
          <div class="hub-view-toggle" role="group" aria-label="Project layout">
            <button type="button" class="pill-chip ${this.viewMode === 'list' ? 'is-active' : ''}" data-hub-view="list">List</button>
            <button type="button" class="pill-chip ${this.viewMode === 'grid' ? 'is-active' : ''}" data-hub-view="grid">Grid</button>
          </div>
        </div>
        ${projectsMarkup}
        <div class="hub-media-section">
          <button type="button" class="hub-media-toggle" data-hub-media-toggle="true" aria-expanded="${this.mediaOpen}">
            <span>Media Library</span>
            <span>${this.mediaOpen ? '▾' : '▸'}</span>
          </button>
          ${mediaMarkup}
        </div>
      </div>`;
  }
}
