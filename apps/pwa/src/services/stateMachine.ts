import { ConnectionStatus, PairedDeviceRecord } from '../types';
import { ApiService } from './api';

export type StateListener = (status: ConnectionStatus, message?: string) => void;

export class ConnectionStateMachine {
  private currentStatus: ConnectionStatus = 'unpaired';
  private pairedDevice: PairedDeviceRecord | null = null;
  private listeners: StateListener[] = [];
  private heartbeatTimer: number | null = null;
  private checkingHeartbeat = false;
  private lastFailure = '';

  constructor(initialDevice: PairedDeviceRecord | null) {
    if (initialDevice) {
      this.pairedDevice = initialDevice;
      this.transition('paired_offline');
    } else {
      this.transition('unpaired');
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
    this.transition('paired_offline');
    this.connect();
  }

  public async connect(): Promise<void> {
    if (!this.pairedDevice) {
      this.transition('unpaired');
      return;
    }

    this.transition('connecting');
    try {
      this.transition('authenticating');
      const isAlive = await ApiService.verifyHeartbeat(this.pairedDevice, message => { this.lastFailure = message; });
      if (isAlive) {
        this.lastFailure = '';
        this.transition(this.pairedDevice.remote ? 'connected_remote' : 'connected_local');
        this.startHeartbeat();
      } else {
        this.transition('paired_offline', this.lastFailure || (this.pairedDevice.remote ? 'Computer has not answered the secure connection check' : 'Desktop unreachable on local network'));
        if (this.pairedDevice.remote) this.startHeartbeat();
      }
    } catch {
      this.transition('connection_failed', 'Network request failed');
    }
  }

  public disconnect(): void {
    this.stopHeartbeat();
    if (this.pairedDevice) {
      this.transition('paired_offline');
    } else {
      this.transition('unpaired');
    }
  }

  private startHeartbeat(): void {
    this.stopHeartbeat();
    this.heartbeatTimer = window.setInterval(async () => {
      if (!this.pairedDevice || this.checkingHeartbeat) return;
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
          if (!this.pairedDevice.remote) this.stopHeartbeat();
        } else if (this.currentStatus === 'paired_offline') {
          this.transition('paired_offline', this.lastFailure || 'Computer has not answered the secure connection check');
        }
      } else {
        this.lastFailure = '';
        if (this.currentStatus === 'reconnecting' || (this.pairedDevice.remote && this.currentStatus === 'paired_offline')) {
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
