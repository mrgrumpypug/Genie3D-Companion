import { ConnectionStatus, PairedDeviceRecord } from '../types';
import { ApiService } from './api';

export type StateListener = (status: ConnectionStatus, message?: string) => void;

export class ConnectionStateMachine {
  private currentStatus: ConnectionStatus = 'unpaired';
  private pairedDevice: PairedDeviceRecord | null = null;
  private listeners: StateListener[] = [];
  private heartbeatTimer: ReturnType<typeof setInterval> | null = null;
  private checkingHeartbeat = false;
  private lastFailure = '';
  private removeEnvListeners: (() => void) | null = null;
  private activeConnect: Promise<void> | null = null;
  private connectingDevice: PairedDeviceRecord | null = null;

  constructor(initialDevice: PairedDeviceRecord | null, private session?: {
    permitsConnection: () => boolean;
    onContact: () => void;
  }) {
    if (initialDevice) {
      this.pairedDevice = initialDevice;
      this.transition('paired_offline');
    } else {
      this.transition('unpaired');
    }
    this.ensureEnvironmentListeners();
  }

  private ensureEnvironmentListeners(): void {
    if (this.removeEnvListeners) return;
    const cleanups: Array<() => void> = [];
    const reconnectIfNeeded = () => {
      if (this.pairedDevice && (this.currentStatus === 'paired_offline' || this.currentStatus === 'reconnecting')) {
        void this.connect();
      }
    };
    if (typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
      const onOnline = () => reconnectIfNeeded();
      window.addEventListener('online', onOnline);
      cleanups.push(() => {
        if (typeof window !== 'undefined' && typeof window.removeEventListener === 'function') {
          window.removeEventListener('online', onOnline);
        }
      });
    }
    if (typeof document !== 'undefined' && typeof document.addEventListener === 'function') {
      const onVisibility = () => {
        if (typeof document !== 'undefined' && !document.hidden) reconnectIfNeeded();
      };
      document.addEventListener('visibilitychange', onVisibility);
      cleanups.push(() => {
        if (typeof document !== 'undefined' && typeof document.removeEventListener === 'function') {
          document.removeEventListener('visibilitychange', onVisibility);
        }
      });
    }
    const conn = typeof navigator !== 'undefined' ? (navigator as any)?.connection : undefined;
    if (conn && typeof conn.addEventListener === 'function') {
      const onChange = () => reconnectIfNeeded();
      conn.addEventListener('change', onChange);
      cleanups.push(() => {
        if (typeof conn.removeEventListener === 'function') {
          conn.removeEventListener('change', onChange);
        }
      });
    }
    if (cleanups.length > 0) {
      this.removeEnvListeners = () => {
        for (const cleanup of cleanups) cleanup();
      };
    }
  }

  public getStatus(): ConnectionStatus {
    return this.currentStatus;
  }

  public getDevice(): PairedDeviceRecord | null {
    return this.pairedDevice;
  }

  public addListener(listener: StateListener): () => void {
    this.listeners.push(listener);
    listener(this.currentStatus);
    return () => {
      this.listeners = this.listeners.filter(l => l !== listener);
    };
  }

  private transition(newStatus: ConnectionStatus, message?: string): void {
    this.currentStatus = newStatus;
    for (const listener of this.listeners) {
      listener(newStatus, message);
    }
  }

  public setPairedDevice(device: PairedDeviceRecord): void {
    this.pairedDevice = device;
    this.ensureEnvironmentListeners();
    this.transition('paired_offline');
    void this.connect();
  }

  public clearPairedDevice(): void {
    this.pairedDevice = null;
    this.disconnect();
  }

  public async connect(): Promise<void> {
    if (!this.pairedDevice) {
      this.transition('unpaired');
      return;
    }
    if (this.session && !this.session.permitsConnection()) return;
    this.ensureEnvironmentListeners();
    if (this.activeConnect && this.connectingDevice === this.pairedDevice) {
      return this.activeConnect;
    }

    const device = this.pairedDevice;
    this.connectingDevice = device;
    const run = this.runConnect(device).finally(() => {
      if (this.activeConnect === run) {
        this.activeConnect = null;
        this.connectingDevice = null;
      }
    });
    this.activeConnect = run;
    return run;
  }

  private async runConnect(device: PairedDeviceRecord): Promise<void> {
    this.transition('connecting');
    try {
      this.transition('authenticating');
      const isAlive = await ApiService.verifyHeartbeat(device, message => { this.lastFailure = message; });
      if (this.pairedDevice !== device) return;
      if (isAlive) {
        this.session?.onContact();
        this.lastFailure = '';
        this.transition(device.remote ? 'connected_remote' : 'connected_local');
        this.startHeartbeat();
      } else {
        this.transition('paired_offline', this.lastFailure || (device.remote ? 'Computer has not answered the secure connection check' : 'Desktop unreachable on local network'));
        this.startHeartbeat();
      }
    } catch (error) {
      if (this.pairedDevice !== device) return;
      this.lastFailure = error instanceof Error ? error.message : 'Network request failed';
      this.transition('paired_offline', this.lastFailure);
      this.startHeartbeat();
    }
  }

  public disconnect(): void {
    this.stopHeartbeat();
    this.removeEnvListeners?.();
    this.removeEnvListeners = null;
    this.activeConnect = null;
    this.connectingDevice = null;
    if (this.pairedDevice) {
      this.transition('paired_offline');
    } else {
      this.transition('unpaired');
    }
  }

  private startHeartbeat(): void {
    this.stopHeartbeat();
    const setTimer = typeof window !== 'undefined' && typeof window.setInterval === 'function' ? window.setInterval : setInterval;
    this.heartbeatTimer = setTimer(async () => {
      if (!this.pairedDevice || this.checkingHeartbeat || (this.session && !this.session.permitsConnection())) return;
      this.checkingHeartbeat = true;
      const device = this.pairedDevice;
      try {
      const ok = await ApiService.verifyHeartbeat(this.pairedDevice, message => { this.lastFailure = message; });
      if (this.pairedDevice !== device) return;
      if (!ok) {
        if (this.currentStatus === 'connected_local' || this.currentStatus === 'connected_remote') {
          this.transition('reconnecting', this.lastFailure || 'Lost heartbeat from desktop');
        } else if (this.currentStatus === 'reconnecting') {
          this.transition('paired_offline', this.lastFailure || 'Desktop offline');
        } else if (this.currentStatus === 'paired_offline') {
          this.transition('paired_offline', this.lastFailure || 'Computer has not answered the secure connection check');
        }
      } else {
        this.session?.onContact();
        this.lastFailure = '';
        if (this.currentStatus === 'reconnecting' || this.currentStatus === 'paired_offline') {
          this.transition(this.pairedDevice.remote ? 'connected_remote' : 'connected_local');
        } else if (this.currentStatus === 'connected_remote') {
          this.transition('connected_remote');
        }
      }
      } finally { this.checkingHeartbeat = false; }
    }, 5000);
  }

  private stopHeartbeat(): void {
    if (this.heartbeatTimer !== null) {
      clearInterval(this.heartbeatTimer);
      this.heartbeatTimer = null;
    }
  }
}
