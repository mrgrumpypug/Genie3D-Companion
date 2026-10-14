import { ConnectionStatus, PairedDeviceRecord } from '../types';
import { ApiService } from './api';

export type StateListener = (status: ConnectionStatus, message?: string) => void;

export class ConnectionStateMachine {
  private currentStatus: ConnectionStatus = 'unpaired';
  private pairedDevice: PairedDeviceRecord | null = null;
  private listeners: StateListener[] = [];
  private heartbeatTimer: number | null = null;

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
      const isAlive = await ApiService.verifyHeartbeat(this.pairedDevice);
      if (isAlive) {
        this.transition('connected_local');
        this.startHeartbeat();
      } else {
        this.transition('paired_offline', 'Desktop unreachable on local network');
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
      if (!this.pairedDevice) return;
      const ok = await ApiService.verifyHeartbeat(this.pairedDevice);
      if (!ok) {
        if (this.currentStatus === 'connected_local') {
          this.transition('reconnecting', 'Lost heartbeat from desktop');
        } else if (this.currentStatus === 'reconnecting') {
          this.transition('paired_offline', 'Desktop offline');
          this.stopHeartbeat();
        }
      } else {
        if (this.currentStatus === 'reconnecting') {
          this.transition('connected_local');
        }
      }
    }, 5000);
  }

  private stopHeartbeat(): void {
    if (this.heartbeatTimer !== null) {
      clearInterval(this.heartbeatTimer);
      this.heartbeatTimer = null;
    }
  }
}
