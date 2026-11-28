export type MaskTool = 'smart' | 'add' | 'erase' | 'lasso';

export interface MaskPoint {
  x: number;
  y: number;
}

export interface MaskStrokePayload {
  points: MaskPoint[];
  erase: boolean;
  radius: number;
  tool: MaskTool;
}

export interface MaskCanvasOptions {
  imageSrc: string;
  disabled?: boolean;
  onStroke: (payload: MaskStrokePayload) => void;
  onDone?: () => void;
}

function resamplePoints(points: MaskPoint[], maxPoints = 128): MaskPoint[] {
  if (points.length <= maxPoints) return points;
  const result: MaskPoint[] = [];
  const step = (points.length - 1) / (maxPoints - 1);
  for (let i = 0; i < maxPoints; i++) {
    result.push(points[Math.min(points.length - 1, Math.round(i * step))]);
  }
  return result;
}

export class TouchMaskCanvas {
  private tool: MaskTool = 'smart';
  private zoom = 1;
  private panX = 0;
  private panY = 0;
  private pointers = new Map<number, { x: number; y: number }>();
  private activeStroke: MaskPoint[] | null = null;
  private strokeHistory: Array<{ points: MaskPoint[]; tool: MaskTool }> = [];
  private pinchStartDist = 0;
  private pinchStartZoom = 1;
  private pinchStartMid = { x: 0, y: 0 };
  private panStart = { x: 0, y: 0 };
  private baseImage: HTMLImageElement | null = null;

  constructor(private host: HTMLElement, private options: MaskCanvasOptions) {
    this.render();
  }

  public getZoom(): number {
    return this.zoom;
  }

  public getTool(): MaskTool {
    return this.tool;
  }

  public update(options: Partial<MaskCanvasOptions>): void {
    const prevSrc = this.options.imageSrc;
    this.options = { ...this.options, ...options };
    if (options.imageSrc && options.imageSrc !== prevSrc) {
      this.loadImage();
    }
    const bar = this.host.querySelector<HTMLElement>('.mask-pill-bar');
    if (bar) {
      bar.querySelectorAll<HTMLButtonElement>('button[data-mask-tool]').forEach(btn => {
        btn.classList.toggle('is-active', btn.dataset.maskTool === this.tool);
      });
    }
  }

  private render(): void {
    this.host.innerHTML = `
      <div class="mask-editor-shell">
        <div class="mask-viewport" data-mask-viewport="true">
          <div class="mask-transform-layer" data-mask-layer="true">
            <canvas id="workspace-mask" class="mask-canvas" width="480" height="480" aria-label="Touch mask refinement canvas"></canvas>
          </div>
          <span class="mask-zoom-badge" data-mask-zoom="true">1.0×</span>
        </div>
        <div class="mask-pill-bar popup-glass-surface" role="toolbar" aria-label="Mask tools">
          <button type="button" class="mask-pill-btn is-active" data-mask-tool="smart">Smart</button>
          <button type="button" class="mask-pill-btn" data-mask-tool="add">Add</button>
          <button type="button" class="mask-pill-btn" data-mask-tool="erase">Erase</button>
          <button type="button" class="mask-pill-btn" data-mask-tool="lasso">Lasso</button>
          <button type="button" class="mask-pill-btn" data-mask-action="undo">Undo</button>
          <button type="button" class="mask-pill-btn mask-pill-done" data-mask-action="done">Done</button>
        </div>
      </div>`;

    this.host.querySelectorAll<HTMLButtonElement>('[data-mask-tool]').forEach(btn => {
      btn.addEventListener('click', () => {
        this.tool = btn.dataset.maskTool as MaskTool;
        this.host.querySelectorAll<HTMLButtonElement>('[data-mask-tool]').forEach(el => {
          el.classList.toggle('is-active', el === btn);
        });
      });
    });

    this.host.querySelector('[data-mask-action="undo"]')?.addEventListener('click', () => {
      if (this.strokeHistory.length > 0) {
        this.strokeHistory.pop();
        this.redraw();
      } else {
        this.zoom = 1;
        this.panX = 0;
        this.panY = 0;
        this.applyTransform();
      }
    });

    this.host.querySelector('[data-mask-action="done"]')?.addEventListener('click', () => {
      this.zoom = 1;
      this.panX = 0;
      this.panY = 0;
      this.applyTransform();
      this.options.onDone?.();
    });

    this.bindCanvasEvents();
    this.loadImage();
  }

  private loadImage(): void {
    const canvas = this.host.querySelector<HTMLCanvasElement>('#workspace-mask');
    if (!canvas || !this.options.imageSrc) return;
    const image = new Image();
    image.onload = () => {
      this.baseImage = image;
      canvas.height = Math.max(1, Math.round((canvas.width * image.height) / Math.max(1, image.width)));
      this.redraw();
    };
    image.src = this.options.imageSrc;
  }

  private redraw(): void {
    const canvas = this.host.querySelector<HTMLCanvasElement>('#workspace-mask');
    if (!canvas) return;
    const ctx = canvas.getContext('2d');
    if (!ctx) return;
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    if (this.baseImage) {
      ctx.drawImage(this.baseImage, 0, 0, canvas.width, canvas.height);
    }

    const drawPath = (pts: MaskPoint[], tool: MaskTool) => {
      if (pts.length === 0) return;
      ctx.save();
      ctx.lineCap = 'round';
      ctx.lineJoin = 'round';
      ctx.lineWidth = tool === 'lasso' ? 3 : 16;
      ctx.strokeStyle =
        tool === 'erase'
          ? 'rgba(239, 68, 68, 0.72)'
          : tool === 'lasso'
            ? 'rgba(167, 139, 250, 0.9)'
            : 'rgba(96, 165, 250, 0.72)';
      ctx.beginPath();
      ctx.moveTo(pts[0].x * canvas.width, pts[0].y * canvas.height);
      for (let i = 1; i < pts.length; i++) {
        ctx.lineTo(pts[i].x * canvas.width, pts[i].y * canvas.height);
      }
      if (tool === 'lasso' && pts.length > 2) {
        ctx.closePath();
        ctx.fillStyle = 'rgba(167, 139, 250, 0.22)';
        ctx.fill();
      }
      ctx.stroke();
      ctx.restore();
    };

    for (const item of this.strokeHistory) {
      drawPath(item.points, item.tool);
    }
    if (this.activeStroke) {
      drawPath(this.activeStroke, this.tool);
    }
  }

  private applyTransform(): void {
    const layer = this.host.querySelector<HTMLElement>('[data-mask-layer]');
    const badge = this.host.querySelector<HTMLElement>('[data-mask-zoom]');
    if (layer) {
      layer.style.transform = `translate(${this.panX.toFixed(1)}px, ${this.panY.toFixed(1)}px) scale(${this.zoom.toFixed(3)})`;
    }
    if (badge) {
      badge.textContent = `${this.zoom.toFixed(1)}×`;
    }
  }

  private bindCanvasEvents(): void {
    const canvas = this.host.querySelector<HTMLCanvasElement>('#workspace-mask');
    if (!canvas) return;

    const toNormalized = (event: PointerEvent): MaskPoint => {
      const rect = canvas.getBoundingClientRect();
      const w = Math.max(1, rect.width);
      const h = Math.max(1, rect.height);
      return {
        x: Math.min(1, Math.max(0, (event.clientX - rect.left) / w)),
        y: Math.min(1, Math.max(0, (event.clientY - rect.top) / h)),
      };
    };

    const twoFingerMetrics = () => {
      const pts = [...this.pointers.values()];
      const dx = pts[1].x - pts[0].x;
      const dy = pts[1].y - pts[0].y;
      return {
        dist: Math.max(1, Math.hypot(dx, dy)),
        mid: { x: (pts[0].x + pts[1].x) / 2, y: (pts[0].y + pts[1].y) / 2 },
      };
    };

    canvas.addEventListener('pointerdown', event => {
      if (this.options.disabled) return;
      try {
        canvas.setPointerCapture?.(event.pointerId);
      } catch {
        // Synthetic or non-capturable pointer
      }
      this.pointers.set(event.pointerId, { x: event.clientX, y: event.clientY });

      if (this.pointers.size === 1) {
        this.activeStroke = [toNormalized(event)];
        this.redraw();
      } else if (this.pointers.size >= 2) {
        // Switch immediately to 2-finger pinch/pan without committing partial single-finger touch
        this.activeStroke = null;
        this.redraw();
        const metrics = twoFingerMetrics();
        this.pinchStartDist = metrics.dist;
        this.pinchStartZoom = this.zoom;
        this.pinchStartMid = metrics.mid;
        this.panStart = { x: this.panX, y: this.panY };
      }
    });

    canvas.addEventListener('pointermove', event => {
      if (!this.pointers.has(event.pointerId)) return;
      this.pointers.set(event.pointerId, { x: event.clientX, y: event.clientY });

      if (this.pointers.size >= 2) {
        const metrics = twoFingerMetrics();
        const scaleRatio = metrics.dist / Math.max(1, this.pinchStartDist);
        this.zoom = Math.max(1, Math.min(4, this.pinchStartZoom * scaleRatio));
        this.panX = this.panStart.x + (metrics.mid.x - this.pinchStartMid.x);
        this.panY = this.panStart.y + (metrics.mid.y - this.pinchStartMid.y);
        this.applyTransform();
        return;
      }

      if (this.activeStroke) {
        this.activeStroke.push(toNormalized(event));
        this.redraw();
      }
    });

    const endPointer = (event: PointerEvent, commit: boolean) => {
      this.pointers.delete(event.pointerId);
      if (this.pointers.size === 0 && this.activeStroke) {
        if (commit && this.activeStroke.length > 0) {
          this.activeStroke.push(toNormalized(event));
          const points = resamplePoints(this.activeStroke, 128);
          this.strokeHistory.push({ points, tool: this.tool });
          if (this.strokeHistory.length > 24) this.strokeHistory.shift();
          this.options.onStroke({
            points,
            erase: this.tool === 'erase',
            radius: this.tool === 'lasso' ? 0.02 : 0.035,
            tool: this.tool,
          });
        }
        this.activeStroke = null;
        this.redraw();
      }
    };

    canvas.addEventListener('pointerup', event => endPointer(event, true));
    canvas.addEventListener('pointercancel', event => endPointer(event, false));
  }
}
