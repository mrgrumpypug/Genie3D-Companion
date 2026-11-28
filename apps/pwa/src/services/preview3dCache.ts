import {
  PREVIEW_3D_MAX_BYTES,
  isValidSha256Hex,
} from '../../../../packages/pairing-client/workspace';
import type { Preview3DMetadata } from '../../../../packages/pairing-client/workspace';
import type { Preview3DCacheAdapter } from '../../../../packages/pairing-client/workspaceClient';

export const PREVIEW_3D_CACHE_DB_NAME = 'genie3d-preview3d-cache';
export const PREVIEW_3D_CACHE_STORE_NAME = 'previews';
export const PREVIEW_3D_CACHE_MAX_ENTRIES = 32;
export const PREVIEW_3D_CACHE_MAX_BYTES = 64 * 1024 * 1024;

export interface Preview3DCacheEntrySummary {
  sha256: string;
  size: number;
  lastAccessedAt: number;
}

export interface Preview3DCacheStats {
  count: number;
  totalBytes: number;
  maxEntries: number;
  maxBytes: number;
  backend: 'indexeddb' | 'memory';
}

interface StoredPreviewRecord {
  sha256: string;
  bytes: ArrayBuffer;
  size: number;
  meta: Preview3DMetadata;
  lastAccessedAt: number;
}

export const LRUPolicy = {
  selectEvictions(
    existing: Preview3DCacheEntrySummary[],
    incoming?: { sha256: string; size: number },
    maxEntries: number = PREVIEW_3D_CACHE_MAX_ENTRIES,
    maxBytes: number = PREVIEW_3D_CACHE_MAX_BYTES,
  ): string[] {
    const candidates = existing
      .filter(entry => !incoming || entry.sha256 !== incoming.sha256)
      .slice()
      .sort((a, b) => a.lastAccessedAt - b.lastAccessedAt);

    let totalCount = candidates.length + (incoming ? 1 : 0);
    let totalBytes = candidates.reduce((sum, entry) => sum + entry.size, 0) + (incoming?.size ?? 0);

    const evict: string[] = [];
    for (const entry of candidates) {
      if (totalCount <= maxEntries && totalBytes <= maxBytes) break;
      evict.push(entry.sha256);
      totalCount -= 1;
      totalBytes -= entry.size;
    }
    return evict;
  },
};

export interface IndexedDbPreview3DCacheOptions {
  dbName?: string;
  maxEntries?: number;
  maxBytes?: number;
  indexedDBFactory?: IDBFactory | null;
}

function toArrayBufferCopy(bytes: Uint8Array<ArrayBuffer>): ArrayBuffer {
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  return copy.buffer;
}

function idbRequest<T>(request: IDBRequest<T>): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error || new Error('IndexedDB operation failed.'));
  });
}

function idbTransactionDone(tx: IDBTransaction): Promise<void> {
  return new Promise<void>((resolve, reject) => {
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error || new Error('IndexedDB transaction failed.'));
    tx.onabort = () => reject(tx.error || new Error('IndexedDB transaction aborted.'));
  });
}

export class IndexedDbPreview3DCache implements Preview3DCacheAdapter {
  private readonly dbName: string;
  private readonly maxEntries: number;
  private readonly maxBytes: number;
  private readonly idbFactory: IDBFactory | null;
  private readonly memoryFallback = new Map<string, StoredPreviewRecord>();
  private dbPromise: Promise<IDBDatabase> | null = null;
  private useMemoryFallback = false;

  constructor(options: IndexedDbPreview3DCacheOptions = {}) {
    this.dbName = options.dbName || PREVIEW_3D_CACHE_DB_NAME;
    this.maxEntries = options.maxEntries ?? PREVIEW_3D_CACHE_MAX_ENTRIES;
    this.maxBytes = options.maxBytes ?? PREVIEW_3D_CACHE_MAX_BYTES;
    if (options.indexedDBFactory !== undefined) {
      this.idbFactory = options.indexedDBFactory;
    } else if (typeof indexedDB !== 'undefined') {
      this.idbFactory = indexedDB;
    } else {
      this.idbFactory = null;
    }
    if (!this.idbFactory) {
      this.useMemoryFallback = true;
    }
  }

  private async openDb(): Promise<IDBDatabase | null> {
    if (this.useMemoryFallback || !this.idbFactory) return null;
    if (!this.dbPromise) {
      this.dbPromise = new Promise<IDBDatabase>((resolve, reject) => {
        try {
          const req = this.idbFactory!.open(this.dbName, 1);
          req.onupgradeneeded = () => {
            const db = req.result;
            if (!db.objectStoreNames.contains(PREVIEW_3D_CACHE_STORE_NAME)) {
              const store = db.createObjectStore(PREVIEW_3D_CACHE_STORE_NAME, { keyPath: 'sha256' });
              store.createIndex('byLastAccessed', 'lastAccessedAt', { unique: false });
            }
          };
          req.onsuccess = () => {
            const db = req.result;
            db.onversionchange = () => {
              db.close();
              this.dbPromise = null;
            };
            resolve(db);
          };
          req.onerror = () => reject(req.error || new Error('Unable to open IndexedDB cache.'));
        } catch (err) {
          reject(err);
        }
      }).catch(() => {
        this.useMemoryFallback = true;
        this.dbPromise = null;
        return null as unknown as IDBDatabase;
      });
    }
    const db = await this.dbPromise;
    return this.useMemoryFallback ? null : db;
  }

  async get(sha256: string): Promise<Uint8Array<ArrayBuffer> | null> {
    if (!isValidSha256Hex(sha256)) return null;
    const now = Date.now();
    const db = await this.openDb();
    if (!db) {
      const hit = this.memoryFallback.get(sha256);
      if (!hit) return null;
      hit.lastAccessedAt = now;
      return new Uint8Array(hit.bytes.slice(0));
    }

    const tx = db.transaction(PREVIEW_3D_CACHE_STORE_NAME, 'readwrite');
    const store = tx.objectStore(PREVIEW_3D_CACHE_STORE_NAME);
    const record = (await idbRequest(store.get(sha256))) as StoredPreviewRecord | undefined;
    if (!record) {
      await idbTransactionDone(tx);
      return null;
    }
    record.lastAccessedAt = now;
    store.put(record);
    await idbTransactionDone(tx);
    return new Uint8Array(record.bytes.slice(0));
  }

  async set(sha256: string, bytes: Uint8Array<ArrayBuffer>, meta: Preview3DMetadata): Promise<void> {
    if (!isValidSha256Hex(sha256)) {
      throw new Error('Invalid 3D preview sha256 key.');
    }
    if (bytes.byteLength <= 0 || bytes.byteLength > PREVIEW_3D_MAX_BYTES) {
      throw new Error(`3D preview entry size (${bytes.byteLength} B) exceeds allowed limit (${PREVIEW_3D_MAX_BYTES} B).`);
    }

    const now = Date.now();
    const incomingRecord: StoredPreviewRecord = {
      sha256,
      bytes: toArrayBufferCopy(bytes),
      size: bytes.byteLength,
      meta,
      lastAccessedAt: now,
    };

    const db = await this.openDb();
    if (!db) {
      const summaries = [...this.memoryFallback.values()].map(item => ({
        sha256: item.sha256,
        size: item.size,
        lastAccessedAt: item.lastAccessedAt,
      }));
      const evictions = LRUPolicy.selectEvictions(
        summaries,
        { sha256, size: incomingRecord.size },
        this.maxEntries,
        this.maxBytes,
      );
      for (const key of evictions) {
        this.memoryFallback.delete(key);
      }
      this.memoryFallback.set(sha256, incomingRecord);
      return;
    }

    const tx = db.transaction(PREVIEW_3D_CACHE_STORE_NAME, 'readwrite');
    const store = tx.objectStore(PREVIEW_3D_CACHE_STORE_NAME);
    const existing = (await idbRequest(store.getAll())) as StoredPreviewRecord[];
    const evictions = LRUPolicy.selectEvictions(
      existing.map(item => ({
        sha256: item.sha256,
        size: item.size,
        lastAccessedAt: item.lastAccessedAt,
      })),
      { sha256, size: incomingRecord.size },
      this.maxEntries,
      this.maxBytes,
    );
    for (const key of evictions) {
      store.delete(key);
    }
    store.put(incomingRecord);
    await idbTransactionDone(tx);
  }

  async delete(sha256: string): Promise<void> {
    if (!isValidSha256Hex(sha256)) return;
    const db = await this.openDb();
    if (!db) {
      this.memoryFallback.delete(sha256);
      return;
    }
    const tx = db.transaction(PREVIEW_3D_CACHE_STORE_NAME, 'readwrite');
    tx.objectStore(PREVIEW_3D_CACHE_STORE_NAME).delete(sha256);
    await idbTransactionDone(tx);
  }

  async clear(): Promise<void> {
    this.memoryFallback.clear();
    const db = await this.openDb();
    if (!db) return;
    const tx = db.transaction(PREVIEW_3D_CACHE_STORE_NAME, 'readwrite');
    tx.objectStore(PREVIEW_3D_CACHE_STORE_NAME).clear();
    await idbTransactionDone(tx);
  }

  async stats(): Promise<Preview3DCacheStats> {
    const db = await this.openDb();
    if (!db) {
      let totalBytes = 0;
      for (const item of this.memoryFallback.values()) totalBytes += item.size;
      return {
        count: this.memoryFallback.size,
        totalBytes,
        maxEntries: this.maxEntries,
        maxBytes: this.maxBytes,
        backend: 'memory',
      };
    }
    const tx = db.transaction(PREVIEW_3D_CACHE_STORE_NAME, 'readonly');
    const records = (await idbRequest(tx.objectStore(PREVIEW_3D_CACHE_STORE_NAME).getAll())) as StoredPreviewRecord[];
    await idbTransactionDone(tx);
    const totalBytes = records.reduce((sum, item) => sum + item.size, 0);
    return {
      count: records.length,
      totalBytes,
      maxEntries: this.maxEntries,
      maxBytes: this.maxBytes,
      backend: 'indexeddb',
    };
  }
}

export const preview3dCache = new IndexedDbPreview3DCache();
