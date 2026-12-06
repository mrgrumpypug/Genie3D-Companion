import type { PreviewEditState } from '../../../../packages/pairing-client/workspace';
import { DEFAULT_PREVIEW_EDIT_STATE } from '../../../../packages/pairing-client/workspace';

interface GoctHeader {
  gridSize: number;
  cellPx: number;
  normalCellPx?: number;
  albedoOffset: number;
  albedoBytes: number;
  hasNormals: boolean;
  normalOffset: number;
  normalBytes: number;
}

function parseGoct(bytes: Uint8Array): { header: GoctHeader; albedoBlob: Blob; normalBlob: Blob | null } {
  if (bytes.byteLength < 10 || String.fromCharCode(bytes[0], bytes[1], bytes[2], bytes[3]) !== 'GOCT') {
    throw new Error('Invalid GOCT container.');
  }
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const version = view.getUint16(4, true);
  if (version !== 1) throw new Error(`Unsupported GOCT version ${version}`);
  const headerLen = view.getUint32(6, true);
  if (headerLen <= 0 || 10 + headerLen > bytes.byteLength) throw new Error('Corrupt GOCT header.');
  const header = JSON.parse(new TextDecoder().decode(bytes.subarray(10, 10 + headerLen))) as GoctHeader;
  const payloadStart = 10 + headerLen;
  const albedoBytes = bytes.slice(payloadStart + header.albedoOffset, payloadStart + header.albedoOffset + header.albedoBytes);
  const albedoBlob = new Blob([albedoBytes], { type: 'image/webp' });
  let normalBlob: Blob | null = null;
  if (header.hasNormals && header.normalBytes > 0) {
    const nBytes = bytes.slice(payloadStart + header.normalOffset, payloadStart + header.normalOffset + header.normalBytes);
    normalBlob = new Blob([nBytes], { type: 'image/webp' });
  }
  return { header, albedoBlob, normalBlob };
}

export class OctahedralImpostorViewer {
  private container: HTMLElement | null = null;
  private canvas: HTMLCanvasElement | null = null;
  private gl: WebGL2RenderingContext | null = null;
  private program: WebGLProgram | null = null;
  private albedoTex: WebGLTexture | null = null;
  private normalTex: WebGLTexture | null = null;
  private hasNormals = false;
  private gridSize = 8;
  private loadedSha256 = '';
  private yaw = 0.45;
  private pitch = 0.28;
  private zoom = 1.0;
  private velYaw = 0;
  private velPitch = 0;
  private dragging = false;
  private lastX = 0;
  private lastY = 0;
  private editState: PreviewEditState = { ...DEFAULT_PREVIEW_EDIT_STATE };
  private rafId: number | null = null;
  private lastTime = 0;
  private disposed = false;

  public getLoadedSha256(): string {
    return this.loadedSha256;
  }

  public mount(container: HTMLElement): void {
    if (this.disposed || this.container === container) return;
    this.container = container;
    container.style.background = 'radial-gradient(ellipse at center, #0a0a18 0%, #050508 100%)';
    container.innerHTML = '';

    const canvas = document.createElement('canvas');
    canvas.className = 'preview3d-canvas';
    canvas.style.width = '100%';
    canvas.style.height = '100%';
    canvas.style.display = 'block';
    canvas.style.touchAction = 'none';
    container.appendChild(canvas);
    this.canvas = canvas;

    const gl = canvas.getContext('webgl2', { alpha: true, premultipliedAlpha: true });
    if (gl) {
      this.gl = gl;
      this.initGl(gl);
    }

    canvas.addEventListener('pointerdown', e => {
      this.dragging = true;
      this.lastX = e.clientX;
      this.lastY = e.clientY;
      this.velYaw = 0;
      this.velPitch = 0;
      canvas.setPointerCapture(e.pointerId);
    });
    canvas.addEventListener('pointermove', e => {
      if (!this.dragging) return;
      const dx = e.clientX - this.lastX;
      const dy = e.clientY - this.lastY;
      this.lastX = e.clientX;
      this.lastY = e.clientY;
      const scale = 4.0 / Math.max(Math.min(canvas.clientWidth, canvas.clientHeight), 120);
      this.yaw -= dx * scale;
      this.pitch = Math.min(1.48, Math.max(-1.48, this.pitch + dy * scale));
      this.velYaw = -dx * scale * 0.25;
      this.velPitch = dy * scale * 0.25;
      this.requestDraw();
    });
    canvas.addEventListener('pointerup', () => { this.dragging = false; this.requestDraw(); });
    canvas.addEventListener('wheel', e => {
      e.preventDefault();
      this.zoom = Math.min(3.0, Math.max(0.65, this.zoom * (e.deltaY > 0 ? 0.92 : 1.08)));
      this.requestDraw();
    }, { passive: false });
    canvas.addEventListener('dblclick', () => this.resetCamera());
  }

  private initGl(gl: WebGL2RenderingContext): void {
    const vs = `#version 300 es
      out vec2 vUV;
      void main() {
        vec2 pos[4] = vec2[](vec2(-1,-1), vec2(1,-1), vec2(-1,1), vec2(1,1));
        vec2 uv[4]  = vec2[](vec2(0,1),  vec2(1,1),  vec2(0,0),  vec2(1,0));
        gl_Position = vec4(pos[gl_VertexID], 0.0, 1.0);
        vUV = uv[gl_VertexID];
      }`;
    const fs = `#version 300 es
      precision highp float;
      in vec2 vUV;
      out vec4 fragColor;
      uniform sampler2D uAlbedo;
      uniform sampler2D uNormal;
      uniform vec3 uViewDir;
      uniform float uZoom;
      uniform float uGridSize;
      uniform float uHasNormals;
      uniform float uTexturesOn;
      uniform float uMatMode;
      uniform float uLightMode;
      uniform vec3 uTint;
      uniform float uHasTint;
      uniform vec2 uAspect;

      vec2 octEncode(vec3 d) {
        float denom = abs(d.x) + abs(d.y) + abs(d.z);
        if (denom < 1e-6) return vec2(0.0);
        vec2 uv = vec2(d.x, d.z) / denom;
        if (d.y < 0.0) {
          uv = vec2((1.0 - abs(uv.y)) * (uv.x >= 0.0 ? 1.0 : -1.0),
                    (1.0 - abs(uv.x)) * (uv.y >= 0.0 ? 1.0 : -1.0));
        }
        return clamp(uv, -1.0, 1.0);
      }

      vec4 sampleCell(sampler2D tex, vec2 cell, vec2 localUV) {
        vec2 c = clamp(cell, vec2(0.0), vec2(uGridSize - 1.0));
        vec2 l = clamp(localUV, vec2(0.004), vec2(0.996));
        float u = (c.x + l.x) / uGridSize;
        float v = ((uGridSize - 1.0 - c.y) + l.y) / uGridSize;
        return texture(tex, vec2(u, v));
      }

      void main() {
        vec2 centered = (vUV - 0.5) * uAspect / max(uZoom, 0.35) + 0.5;
        if (centered.x < 0.0 || centered.x > 1.0 || centered.y < 0.0 || centered.y > 1.0) discard;
        vec2 oct = octEncode(normalize(uViewDir));
        float maxIdx = uGridSize - 1.0;
        vec2 gp = (oct * 0.5 + 0.5) * maxIdx;
        vec2 i00 = clamp(floor(gp), vec2(0.0), vec2(maxIdx));
        vec2 i11 = min(i00 + 1.0, vec2(maxIdx));
        vec2 f = clamp(gp - i00, 0.0, 1.0);
        vec2 c1 = f.x > f.y ? vec2(i11.x, i00.y) : vec2(i00.x, i11.y);
        float w0 = f.x > f.y ? 1.0 - f.x : 1.0 - f.y;
        float w1 = abs(f.x - f.y);
        float w2 = f.x > f.y ? f.y : f.x;

        vec4 alb = sampleCell(uAlbedo, i00, centered) * w0 + sampleCell(uAlbedo, c1, centered) * w1 + sampleCell(uAlbedo, i11, centered) * w2;
        if (alb.a < 0.04) discard;
        vec3 base = alb.rgb / max(alb.a, 0.001);
        if (uTexturesOn < 0.5 || uMatMode == 1.0) base = vec3(0.66, 0.69, 0.74);
        if (uHasTint > 0.5) base *= uTint;

        if (uHasNormals > 0.5) {
          vec4 nMix = sampleCell(uNormal, i00, centered) * w0 + sampleCell(uNormal, c1, centered) * w1 + sampleCell(uNormal, i11, centered) * w2;
          vec3 N = normalize(nMix.rgb * 2.0 - 1.0);
          vec3 V = normalize(uViewDir);
          float amb = uLightMode == 1.0 ? 0.55 : (uLightMode == 2.0 ? 0.16 : 0.34);
          float keyInt = uLightMode == 1.0 ? 0.62 : (uLightMode == 2.0 ? 1.25 : 0.92);
          float rimInt = uLightMode == 1.0 ? 0.25 : (uLightMode == 2.0 ? 0.72 : 0.45);
          vec3 keyDir = normalize(vec3(0.55, 0.72, 0.42));
          vec3 rimDir = normalize(vec3(-0.65, 0.40, -0.64));
          float ndl = max(dot(N, keyDir), 0.0);
          float rim = pow(1.0 - max(dot(N, V), 0.0), 2.5) * max(dot(N, rimDir) * 0.5 + 0.5, 0.0);
          float specPow = uMatMode == 3.0 ? 64.0 : (uMatMode == 2.0 ? 8.0 : 24.0);
          float specInt = uMatMode == 3.0 ? 0.55 : (uMatMode == 2.0 ? 0.04 : 0.16);
          float spec = pow(max(dot(N, normalize(keyDir + V)), 0.0), specPow) * specInt;
          vec3 lit = base * (amb + ndl * keyInt) + vec3(0.65, 0.55, 0.98) * (rim * rimInt) + vec3(spec);
          fragColor = vec4(clamp(lit, 0.0, 1.0) * alb.a, alb.a);
        } else {
          fragColor = vec4(base * alb.a, alb.a);
        }
      }`;

    const compile = (type: number, src: string) => {
      const sh = gl.createShader(type)!;
      gl.shaderSource(sh, src);
      gl.compileShader(sh);
      return sh;
    };
    const prog = gl.createProgram()!;
    gl.attachShader(prog, compile(gl.VERTEX_SHADER, vs));
    gl.attachShader(prog, compile(gl.FRAGMENT_SHADER, fs));
    gl.linkProgram(prog);
    this.program = prog;
  }

  public async loadGoct(bytes: Uint8Array, sha256: string, initialState: PreviewEditState = DEFAULT_PREVIEW_EDIT_STATE): Promise<void> {
    if (this.disposed) return;
    const { header, albedoBlob, normalBlob } = parseGoct(bytes);
    this.gridSize = header.gridSize;
    this.hasNormals = Boolean(normalBlob);
    this.loadedSha256 = sha256;

    if (this.gl) {
      const loadTex = async (blob: Blob): Promise<WebGLTexture> => {
        const bmp = await createImageBitmap(blob);
        const gl = this.gl!;
        const tex = gl.createTexture()!;
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, bmp);
        bmp.close();
        return tex;
      };
      if (this.albedoTex) this.gl.deleteTexture(this.albedoTex);
      if (this.normalTex) this.gl.deleteTexture(this.normalTex);
      this.albedoTex = await loadTex(albedoBlob);
      this.normalTex = normalBlob ? await loadTex(normalBlob) : null;
    }

    this.applyEditState(initialState);
    this.requestDraw();
  }

  public applyEditState(state: PreviewEditState): void {
    this.editState = { ...state };
    this.requestDraw();
  }

  public resetCamera(): void {
    this.yaw = 0.45;
    this.pitch = 0.28;
    this.zoom = 1.0;
    this.velYaw = 0;
    this.velPitch = 0;
    this.requestDraw();
  }

  private requestDraw(): void {
    if (this.rafId !== null || this.disposed) return;
    this.lastTime = performance.now();
    const tick = (now: number) => {
      this.rafId = null;
      if (this.disposed) return;
      const dt = Math.min(0.05, Math.max(0.001, (now - this.lastTime) / 1000));
      this.lastTime = now;
      let keepGoing = false;
      if (this.editState.spin) {
        this.yaw += dt * 0.65;
        keepGoing = true;
      }
      if (!this.dragging && (Math.abs(this.velYaw) > 0.001 || Math.abs(this.velPitch) > 0.001)) {
        this.yaw += this.velYaw * dt * 6;
        this.pitch = Math.min(1.48, Math.max(-1.48, this.pitch + this.velPitch * dt * 6));
        this.velYaw *= 0.88;
        this.velPitch *= 0.88;
        keepGoing = true;
      }
      this.drawFrame();
      if (keepGoing) this.requestDraw();
    };
    this.rafId = requestAnimationFrame(tick);
  }

  private drawFrame(): void {
    const gl = this.gl;
    const canvas = this.canvas;
    const prog = this.program;
    if (!gl || !canvas || !prog || !this.albedoTex) return;
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const w = Math.max(1, Math.round((canvas.clientWidth || 320) * dpr));
    const h = Math.max(1, Math.round((canvas.clientHeight || 280) * dpr));
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
    }
    gl.viewport(0, 0, w, h);
    gl.clearColor(0, 0, 0, 0);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    gl.useProgram(prog);

    const ty = this.yaw + (this.editState.yawDeg * Math.PI) / 180;
    const tp = Math.min(1.48, Math.max(-1.48, this.pitch + (this.editState.pitchDeg * Math.PI) / 180));
    const vx = Math.cos(tp) * Math.sin(ty);
    const vy = Math.sin(tp);
    const vz = Math.cos(tp) * Math.cos(ty);
    const aspect = w / h;

    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, this.albedoTex);
    gl.uniform1i(gl.getUniformLocation(prog, 'uAlbedo'), 0);
    gl.activeTexture(gl.TEXTURE1);
    gl.bindTexture(gl.TEXTURE_2D, this.normalTex || this.albedoTex);
    gl.uniform1i(gl.getUniformLocation(prog, 'uNormal'), 1);

    gl.uniform3f(gl.getUniformLocation(prog, 'uViewDir'), vx, vy, vz);
    gl.uniform1f(gl.getUniformLocation(prog, 'uZoom'), this.zoom);
    gl.uniform1f(gl.getUniformLocation(prog, 'uGridSize'), this.gridSize);
    gl.uniform1f(gl.getUniformLocation(prog, 'uHasNormals'), this.hasNormals ? 1 : 0);
    gl.uniform1f(gl.getUniformLocation(prog, 'uTexturesOn'), this.editState.textures ? 1 : 0);
    const matMap: Record<string, number> = { original: 0, clay: 1, matte: 2, gloss: 3 };
    const lightMap: Record<string, number> = { studio: 0, soft: 1, dramatic: 2 };
    gl.uniform1f(gl.getUniformLocation(prog, 'uMatMode'), matMap[this.editState.materialPreset] ?? 0);
    gl.uniform1f(gl.getUniformLocation(prog, 'uLightMode'), lightMap[this.editState.lighting] ?? 0);
    gl.uniform2f(gl.getUniformLocation(prog, 'uAspect'), aspect >= 1 ? aspect : 1, aspect >= 1 ? 1 : 1 / aspect);
    const tint = this.editState.tintHex;
    if (tint && /^#[0-9a-fA-F]{6}$/.test(tint)) {
      const r = parseInt(tint.slice(1, 3), 16) / 255;
      const g = parseInt(tint.slice(3, 5), 16) / 255;
      const b = parseInt(tint.slice(5, 7), 16) / 255;
      gl.uniform3f(gl.getUniformLocation(prog, 'uTint'), r, g, b);
      gl.uniform1f(gl.getUniformLocation(prog, 'uHasTint'), 1);
    } else {
      gl.uniform3f(gl.getUniformLocation(prog, 'uTint'), 1, 1, 1);
      gl.uniform1f(gl.getUniformLocation(prog, 'uHasTint'), 0);
    }
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
  }

  public dispose(): void {
    this.disposed = true;
    if (this.rafId !== null) cancelAnimationFrame(this.rafId);
    if (this.gl) {
      if (this.albedoTex) this.gl.deleteTexture(this.albedoTex);
      if (this.normalTex) this.gl.deleteTexture(this.normalTex);
      if (this.program) this.gl.deleteProgram(this.program);
    }
    this.container = null;
    this.canvas = null;
  }
}
