import * as THREE from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js';
import type {
  PreviewEditState,
  PreviewLightingPreset,
} from '../../../../packages/pairing-client/workspace';
import { DEFAULT_PREVIEW_EDIT_STATE } from '../../../../packages/pairing-client/workspace';

interface MaterialSnapshot {
  material: THREE.Material;
  color: THREE.Color | null;
  roughness: number | null;
  metalness: number | null;
  vertexColors: boolean;
  emissive: THREE.Color | null;
  opacity: number;
  transparent: boolean;
  depthWrite: boolean;
  map: THREE.Texture | null;
}

const LIGHTING_PROFILES: Record<
  PreviewLightingPreset,
  { ambient: number; hemi: number; key: number; rim: number; floor: number }
> = {
  studio: { ambient: 0.35, hemi: 0.45, key: 0.85, rim: 0.3, floor: 0.15 },
  soft: { ambient: 0.65, hemi: 0.7, key: 0.55, rim: 0.2, floor: 0.1 },
  dramatic: { ambient: 0.12, hemi: 0.15, key: 1.3, rim: 0.55, floor: 0.25 },
};

function disposeObjectTree(root: THREE.Object3D): void {
  const textures = new Set<THREE.Texture>();
  root.traverse(node => {
    const mesh = node as THREE.Mesh;
    if (mesh.geometry) {
      mesh.geometry.dispose();
    }
    const mats = Array.isArray(mesh.material)
      ? mesh.material
      : mesh.material
        ? [mesh.material]
        : [];
    for (const mat of mats) {
      const anyMat = mat as unknown as Record<string, unknown>;
      for (const key of ['map', 'normalMap', 'roughnessMap', 'metalnessMap', 'aoMap', 'emissiveMap']) {
        const tex = anyMat[key];
        if (tex && typeof (tex as THREE.Texture).dispose === 'function') {
          textures.add(tex as THREE.Texture);
        }
      }
      mat.dispose();
    }
  });
  for (const tex of textures) {
    tex.dispose();
  }
}

export class Preview3DViewer {
  private container: HTMLElement | null = null;
  private renderer: THREE.WebGLRenderer | null = null;
  private scene = new THREE.Scene();
  private camera = new THREE.PerspectiveCamera(45, 1, 0.01, 100);
  private controls: OrbitControls | null = null;
  private outerGroup = new THREE.Group();
  private pivotGroup = new THREE.Group();
  private modelRoot: THREE.Object3D | null = null;
  private gridHelper: THREE.GridHelper | null = null;
  private ambientLight = new THREE.AmbientLight(0xffffff, 0.35);
  private hemiLight = new THREE.HemisphereLight(0xffffff, 0x334155, 0.45);
  private keyLight = new THREE.DirectionalLight(0xffffff, 0.85);
  private rimLight = new THREE.DirectionalLight(0xa78bfa, 0.3);
  private floorLight = new THREE.PointLight(0x3b82f6, 0.15, 6);
  private materialSnapshots: MaterialSnapshot[] = [];
  private editState: PreviewEditState = { ...DEFAULT_PREVIEW_EDIT_STATE };
  private baselineAngles = { pitchDeg: 0, yawDeg: 0, rollDeg: 0 };
  private floorY = -0.5;
  private loadedSha256 = '';
  private rafId: number | null = null;
  private lastTick = 0;
  private resizeObserver: ResizeObserver | null = null;
  private webglAvailable = false;
  private fallbackEl: HTMLElement | null = null;
  private disposed = false;

  constructor() {
    this.camera.position.set(0, 1.5, 4);
    this.keyLight.position.set(5, 8, 5);
    this.rimLight.position.set(-4, 3, -4);
    this.floorLight.position.set(0, this.floorY - 0.95, 0);

    this.scene.add(this.ambientLight);
    this.scene.add(this.hemiLight);
    this.scene.add(this.keyLight);
    this.scene.add(this.rimLight);
    this.scene.add(this.floorLight);

    this.gridHelper = new THREE.GridHelper(20, 66, 0x3b82f6, 0x1e293b);
    this.gridHelper.position.y = this.floorY - 0.002;
    const gridMat = this.gridHelper.material;
    if (Array.isArray(gridMat)) {
      gridMat.forEach(mat => {
        mat.transparent = true;
        mat.opacity = 0.55;
      });
    } else {
      gridMat.transparent = true;
      gridMat.opacity = 0.55;
    }
    this.scene.add(this.gridHelper);

    this.outerGroup.add(this.pivotGroup);
    this.scene.add(this.outerGroup);
  }

  public isWebGLAvailable(): boolean {
    return this.webglAvailable;
  }

  public getLoadedSha256(): string {
    return this.loadedSha256;
  }

  public mount(container: HTMLElement): void {
    if (this.disposed) return;
    if (this.container === container) {
      this.resize();
      return;
    }

    this.container = container;
    container.style.background = 'radial-gradient(ellipse at center, #0a0a18 0%, #050508 100%)';
    container.innerHTML = '';

    try {
      const renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true, powerPreference: 'high-performance' });
      renderer.setClearColor(0x050508, 0);
      renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
      renderer.toneMapping = THREE.ACESFilmicToneMapping;
      renderer.toneMappingExposure = 0.95;
      renderer.domElement.className = 'preview3d-canvas';
      renderer.domElement.style.width = '100%';
      renderer.domElement.style.height = '100%';
      renderer.domElement.style.display = 'block';
      renderer.domElement.style.touchAction = 'none';
      container.appendChild(renderer.domElement);

      const controls = new OrbitControls(this.camera, renderer.domElement);
      controls.enableDamping = true;
      controls.dampingFactor = 0.07;
      controls.minDistance = 0.5;
      controls.maxDistance = 20;
      controls.target.set(0, 0, 0);
      controls.update();

      this.renderer = renderer;
      this.controls = controls;
      this.webglAvailable = true;
      this.fallbackEl = null;
      this.resize();

      if (typeof ResizeObserver === 'function') {
        this.resizeObserver?.disconnect();
        this.resizeObserver = new ResizeObserver(() => this.resize());
        this.resizeObserver.observe(container);
      }

      this.startLoop();
    } catch {
      this.webglAvailable = false;
      this.renderer = null;
      this.controls = null;
      const fallback = document.createElement('div');
      fallback.className = 'preview3d-fallback';
      fallback.setAttribute('role', 'status');
      fallback.innerHTML =
        '<strong>3D Viewport Ready (Software Fallback)</strong><span>WebGL context unavailable in this environment. Cached GLB &amp; light-edit sync remain active.</span>';
      container.appendChild(fallback);
      this.fallbackEl = fallback;
    }
  }

  public async loadGlb(
    bytes: Uint8Array,
    sha256: string,
    initialState: PreviewEditState = DEFAULT_PREVIEW_EDIT_STATE,
  ): Promise<void> {
    if (this.disposed) return;

    this.baselineAngles = {
      pitchDeg: initialState.pitchDeg,
      yawDeg: initialState.yawDeg,
      rollDeg: initialState.rollDeg,
    };

    if (!this.webglAvailable) {
      this.loadedSha256 = sha256;
      this.applyEditState(initialState);
      if (this.fallbackEl) {
        const span = this.fallbackEl.querySelector('span');
        if (span) {
          span.textContent = `GLB loaded (${(bytes.byteLength / 1024).toFixed(1)} KiB · ${sha256.slice(0, 8)}). WebGL unavailable in this headless context.`;
        }
      }
      return;
    }

    const loader = new GLTFLoader();
    const copy = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
    const gltf = await new Promise<{ scene: THREE.Group }>((resolve, reject) => {
      loader.parse(copy, '', resolve, reject);
    });

    if (this.disposed) {
      disposeObjectTree(gltf.scene);
      return;
    }

    if (this.modelRoot) {
      this.pivotGroup.remove(this.modelRoot);
      disposeObjectTree(this.modelRoot);
      this.modelRoot = null;
    }
    this.materialSnapshots = [];

    const root = gltf.scene;
    root.updateMatrixWorld(true);
    const box = new THREE.Box3().setFromObject(root);
    const size = new THREE.Vector3();
    const center = new THREE.Vector3();
    box.getSize(size);
    box.getCenter(center);

    const maxDim = Math.max(size.x, size.y, size.z) || 1.0;
    const scale = 2.0 / maxDim;
    root.scale.setScalar(scale);
    root.position.sub(center.multiplyScalar(scale));
    this.floorY = -(size.y * scale) / 2;

    root.traverse(node => {
      const mesh = node as THREE.Mesh;
      if (!mesh.isMesh) return;
      if (mesh.geometry && !mesh.geometry.getAttribute('normal')) {
        mesh.geometry.computeVertexNormals();
      }
      const mats = Array.isArray(mesh.material)
        ? mesh.material
        : mesh.material
          ? [mesh.material]
          : [];
      for (const mat of mats) {
        mat.side = THREE.DoubleSide;
        const std = mat as THREE.MeshStandardMaterial;
        this.materialSnapshots.push({
          material: mat,
          color: std.color ? std.color.clone() : null,
          roughness: typeof std.roughness === 'number' ? std.roughness : null,
          metalness: typeof std.metalness === 'number' ? std.metalness : null,
          vertexColors: Boolean(mat.vertexColors),
          emissive: std.emissive ? std.emissive.clone() : null,
          opacity: typeof mat.opacity === 'number' ? mat.opacity : 1,
          transparent: Boolean(mat.transparent),
          depthWrite: Boolean(mat.depthWrite),
          map: std.map ?? null,
        });
      }
    });

    this.modelRoot = root;
    this.pivotGroup.position.set(0, 0, 0);
    this.pivotGroup.rotation.set(0, 0, 0);
    this.pivotGroup.add(root);
    this.outerGroup.rotation.set(0, 0, 0);
    this.loadedSha256 = sha256;

    this.regroundFloor();
    this.applyEditState(initialState);
    this.resetCamera();
  }

  public applyEditState(state: PreviewEditState): void {
    this.editState = { ...state };

    const deltaPitch = THREE.MathUtils.degToRad(state.pitchDeg - this.baselineAngles.pitchDeg);
    const deltaYaw = THREE.MathUtils.degToRad(state.yawDeg - this.baselineAngles.yawDeg);
    const deltaRoll = THREE.MathUtils.degToRad(state.rollDeg - this.baselineAngles.rollDeg);
    this.pivotGroup.rotation.set(deltaPitch, deltaYaw, deltaRoll, 'XYZ');
    this.pivotGroup.position.set(0, 0, 0);

    if (this.modelRoot) {
      this.pivotGroup.updateMatrixWorld(true);
      const box = new THREE.Box3().setFromObject(this.pivotGroup);
      if (!box.isEmpty()) {
        const size = new THREE.Vector3();
        const center = new THREE.Vector3();
        box.getSize(size);
        box.getCenter(center);
        this.pivotGroup.position.set(-center.x, -center.y, -center.z);
        this.floorY = -size.y / 2;
        this.regroundFloor();
      }
    }

    const profile = LIGHTING_PROFILES[state.lighting] || LIGHTING_PROFILES.studio;
    this.ambientLight.intensity = profile.ambient;
    this.hemiLight.intensity = profile.hemi;
    this.keyLight.intensity = profile.key;
    this.rimLight.intensity = profile.rim;
    this.floorLight.intensity = profile.floor;

    const tintColor = state.tintHex ? new THREE.Color(state.tintHex) : null;
    for (const snap of this.materialSnapshots) {
      const mat = snap.material as THREE.MeshStandardMaterial;
      mat.wireframe = Boolean(state.wireframe);

      // Restore base first
      if (snap.color && mat.color) mat.color.copy(snap.color);
      if (snap.emissive && mat.emissive) mat.emissive.copy(snap.emissive);
      if (snap.roughness !== null && typeof mat.roughness === 'number') mat.roughness = snap.roughness;
      if (snap.metalness !== null && typeof mat.metalness === 'number') mat.metalness = snap.metalness;
      mat.vertexColors = snap.vertexColors;
      mat.opacity = snap.opacity;
      mat.transparent = snap.transparent;
      mat.depthWrite = snap.depthWrite;
      if ('map' in mat) {
        mat.map = state.textures ? snap.map : null;
      }

      if (!state.textures && state.materialPreset === 'original') {
        if (mat.color) mat.color.set(tintColor ?? '#9ca3af');
        if (typeof mat.roughness === 'number') mat.roughness = 0.65;
        if (typeof mat.metalness === 'number') mat.metalness = 0.05;
        mat.vertexColors = false;
        if (mat.emissive) mat.emissive.setHex(0x000000);
      } else if (state.materialPreset === 'clay') {
        if ('map' in mat) mat.map = null;
        if (mat.color) mat.color.set(tintColor ?? '#9ca3af');
        if (typeof mat.roughness === 'number') mat.roughness = 0.65;
        if (typeof mat.metalness === 'number') mat.metalness = 0.05;
        mat.vertexColors = false;
        if (mat.emissive) mat.emissive.setHex(0x000000);
      } else if (state.materialPreset === 'matte') {
        if (tintColor && mat.color) mat.color.copy(tintColor);
        if (typeof mat.roughness === 'number') mat.roughness = 0.92;
        if (typeof mat.metalness === 'number') mat.metalness = 0.02;
      } else if (state.materialPreset === 'gloss') {
        if (tintColor && mat.color) mat.color.copy(tintColor);
        if (typeof mat.roughness === 'number') mat.roughness = 0.18;
        if (typeof mat.metalness === 'number') mat.metalness = 0.25;
      } else if (tintColor && mat.color) {
        mat.color.copy(tintColor);
      }

      mat.needsUpdate = true;
    }

    if (!state.spin) {
      // Keep current angle when paused; no forced snap needed
    }
    this.renderFrame();
  }

  public resetCamera(): void {
    this.camera.position.set(0, 1.5, 4);
    if (this.controls) {
      this.controls.target.set(0, 0, 0);
      this.controls.update();
    } else {
      this.camera.lookAt(0, 0, 0);
    }
    this.renderFrame();
  }

  public resize(): void {
    if (!this.container || !this.renderer) return;
    const rect = this.container.getBoundingClientRect();
    const width = Math.max(1, Math.round(rect.width || this.container.clientWidth || 320));
    const height = Math.max(1, Math.round(rect.height || this.container.clientHeight || 280));
    this.camera.aspect = width / height;
    this.camera.updateProjectionMatrix();
    this.renderer.setSize(width, height, false);
    this.renderFrame();
  }

  private regroundFloor(): void {
    if (this.gridHelper) {
      this.gridHelper.position.y = this.floorY - 0.002;
    }
    this.floorLight.position.set(0, this.floorY - 0.95, 0);
  }

  private renderFrame(): void {
    if (!this.renderer || !this.webglAvailable) return;
    this.renderer.render(this.scene, this.camera);
  }

  private startLoop(): void {
    if (this.rafId !== null) return;
    this.lastTick = performance.now();
    const tick = (now: number) => {
      if (this.disposed || !this.renderer) return;
      const delta = Math.min(0.1, Math.max(0, (now - this.lastTick) / 1000));
      this.lastTick = now;
      if (this.editState.spin) {
        this.outerGroup.rotation.y += delta * 0.12;
      }
      this.controls?.update();
      this.renderFrame();
      this.rafId = requestAnimationFrame(tick);
    };
    this.rafId = requestAnimationFrame(tick);
  }

  public dispose(): void {
    this.disposed = true;
    if (this.rafId !== null) {
      cancelAnimationFrame(this.rafId);
      this.rafId = null;
    }
    this.resizeObserver?.disconnect();
    this.resizeObserver = null;
    this.controls?.dispose();
    this.controls = null;
    if (this.modelRoot) {
      disposeObjectTree(this.modelRoot);
      this.modelRoot = null;
    }
    if (this.gridHelper) {
      this.gridHelper.geometry.dispose();
      const mats = Array.isArray(this.gridHelper.material)
        ? this.gridHelper.material
        : [this.gridHelper.material];
      mats.forEach(mat => mat.dispose());
      this.gridHelper = null;
    }
    this.renderer?.dispose();
    this.renderer = null;
    this.materialSnapshots = [];
    this.container = null;
  }
}
