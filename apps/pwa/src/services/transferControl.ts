// One file's pause gate and cancellation lifetime. No transport or queue ownership here.
export class TransferControl {
  private controller = new AbortController();
  private waiting = new Set<() => void>();
  paused = false;
  get signal(): AbortSignal { return this.controller.signal; }
  pause(): void { if (!this.signal.aborted) this.paused = true; }
  resume(): void { this.paused = false; for (const wake of this.waiting) wake(); this.waiting.clear(); }
  cancel(): void { this.controller.abort(new DOMException('Transfer cancelled.', 'AbortError')); this.resume(); }
  async waitUntilReady(): Promise<void> {
    this.signal.throwIfAborted();
    if (this.paused) await new Promise<void>(resolve => this.waiting.add(resolve));
    this.signal.throwIfAborted();
  }
}
