import { fromBase64, toBase64 } from '../../../../packages/pairing-client/client';
import type { PairedDeviceRecord } from '../types';

export const PAIRING_STORAGE_KEY = 'genie3d_paired_device';
const PROTECTION = 'genie3d-passkey-v1';
const encoder = new TextEncoder();
const context = encoder.encode(PROTECTION);

interface Enrollment {
  credentialId: string;
  salt: string;
}

interface SealedPairing extends Enrollment {
  protection: typeof PROTECTION;
  iv: string;
  ciphertext: string;
}

type PrfInputs = AuthenticationExtensionsClientInputs & { prf: { eval: { first: BufferSource } } };
type PrfOutputs = AuthenticationExtensionsClientOutputs & {
  prf?: { enabled?: boolean; results?: { first: ArrayBuffer } };
};

function randomBytes(length: number) {
  return crypto.getRandomValues(new Uint8Array(length));
}

function prf(salt: string): PrfInputs {
  return { prf: { eval: { first: fromBase64(salt) } } };
}

export async function platformVerificationAvailable(): Promise<boolean> {
  if (!window.isSecureContext || !window.PublicKeyCredential || !crypto.subtle) return false;
  try {
    return await PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable();
  } catch {
    return false;
  }
}

export async function createLockPasskey(): Promise<Enrollment> {
  const salt = toBase64(randomBytes(32));
  const credential = await navigator.credentials.create({
    publicKey: {
      challenge: randomBytes(32),
      rp: { id: location.hostname, name: 'Genie3D Companion' },
      user: { id: randomBytes(32), name: 'Genie3D Companion', displayName: 'Companion device lock' },
      pubKeyCredParams: [{ type: 'public-key', alg: -7 }, { type: 'public-key', alg: -257 }],
      authenticatorSelection: {
        authenticatorAttachment: 'platform',
        residentKey: 'required',
        userVerification: 'required',
      },
      attestation: 'none',
      extensions: prf(salt),
      timeout: 60_000,
    },
  }) as PublicKeyCredential | null;
  const output = (credential?.getClientExtensionResults() as PrfOutputs | undefined)?.prf;
  if (!credential) throw new Error('Passkey setup was cancelled.');
  if (!output?.enabled && !output?.results?.first) {
    throw new Error('This passkey provider does not support encrypted device lock.');
  }
  return { credentialId: toBase64(new Uint8Array(credential.rawId)), salt };
}

async function verifiedKey(enrollment: Enrollment): Promise<CryptoKey> {
  const credential = await navigator.credentials.get({
    publicKey: {
      challenge: randomBytes(32),
      rpId: location.hostname,
      allowCredentials: [{ type: 'public-key', id: fromBase64(enrollment.credentialId), transports: ['internal'] }],
      userVerification: 'required',
      extensions: prf(enrollment.salt),
      timeout: 60_000,
    },
  }) as PublicKeyCredential | null;
  if (!credential || toBase64(new Uint8Array(credential.rawId)) !== enrollment.credentialId) {
    throw new Error('Choose the Companion device-lock passkey.');
  }
  const response = credential.response as AuthenticatorAssertionResponse;
  const flags = new Uint8Array(response.authenticatorData)[32];
  const secret = (credential.getClientExtensionResults() as PrfOutputs).prf?.results?.first;
  if ((flags & 0x05) !== 0x05 || secret?.byteLength !== 32) {
    throw new Error('This passkey could not verify and unlock Companion.');
  }
  try {
    const material = await crypto.subtle.importKey('raw', secret, 'HKDF', false, ['deriveKey']);
    return await crypto.subtle.deriveKey(
      { name: 'HKDF', hash: 'SHA-256', salt: fromBase64(enrollment.salt), info: context },
      material, { name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt'],
    );
  } finally {
    new Uint8Array(secret).fill(0);
  }
}

async function seal(enrollment: Enrollment, key: CryptoKey, record: PairedDeviceRecord | null): Promise<SealedPairing> {
  const iv = randomBytes(12);
  const ciphertext = await crypto.subtle.encrypt(
    { name: 'AES-GCM', iv, additionalData: context }, key, encoder.encode(JSON.stringify(record)),
  );
  return { ...enrollment, protection: PROTECTION, iv: toBase64(iv), ciphertext: toBase64(new Uint8Array(ciphertext)) };
}

const OPT_OUT_PREFERENCE = 'genie3d.reconnect-verification-disabled';

export class PairingVault {
  private optedOut = (() => {
    try { return localStorage.getItem(OPT_OUT_PREFERENCE) === 'true'; }
    catch { return false; }
  })();
  private stored = this.read();
  private record: PairedDeviceRecord | null = this.enabled ? null : this.stored as PairedDeviceRecord | null;
  private key: CryptoKey | null = null;
  private generation = 0;

  get enabled(): boolean {
    return Boolean(this.stored && 'protection' in this.stored);
  }

  get locked(): boolean {
    return this.enabled && !this.key;
  }

  get needsSetup(): boolean {
    return Boolean(this.record && !this.enabled && !this.optedOut);
  }

  get device(): PairedDeviceRecord | null {
    return this.record;
  }

  async enable(enrollment: Enrollment): Promise<void> {
    const generation = this.generation;
    const key = await verifiedKey(enrollment);
    const sealed = await seal(enrollment, key, this.record);
    this.write(sealed, generation);
    this.key = key;
    this.optedOut = false;
    localStorage.removeItem(OPT_OUT_PREFERENCE);
  }

  async unlock(): Promise<void> {
    const sealed = this.stored as SealedPairing;
    if (sealed.protection !== PROTECTION) throw new Error('This device lock needs a newer Companion version.');
    const generation = this.generation;
    const key = await verifiedKey(sealed);
    const decrypted = await crypto.subtle.decrypt(
      { name: 'AES-GCM', iv: fromBase64(sealed.iv), additionalData: context }, key, fromBase64(sealed.ciphertext),
    );
    this.assertCurrent(generation);
    this.record = JSON.parse(new TextDecoder().decode(decrypted));
    this.key = key;
  }

  lock(): void {
    this.generation++;
    this.record = null;
    this.key = null;
  }

  async save(record: PairedDeviceRecord | null): Promise<void> {
    const generation = this.generation;
    if (this.locked) throw new Error('Unlock Companion to change the desktop connection.');
    const stored = this.key ? await seal(this.stored as SealedPairing, this.key, record) : record;
    try {
      this.write(stored, generation);
    } catch (error) {
      // An unprotected pairing can still work for this session if the browser blocks storage.
      if (this.enabled || !(error instanceof DOMException) || !['QuotaExceededError', 'SecurityError'].includes(error.name)) {
        throw error;
      }
    }
    this.record = record;
  }

  disable(): void {
    if (this.locked) throw new Error('Unlock Companion to turn off device lock.');
    if (this.enabled) this.write(this.record, this.generation);
    this.key = null;
    try { localStorage.setItem(OPT_OUT_PREFERENCE, 'true'); } catch { /* valid for the current page */ }
    this.optedOut = true;
  }

  reset(): void {
    this.write(null, this.generation);
    this.lock();
  }

  private read(): SealedPairing | PairedDeviceRecord | null {
    try {
      const raw = localStorage.getItem(PAIRING_STORAGE_KEY);
      const value = raw ? JSON.parse(raw) : null;
      return value && typeof value === 'object' ? value : null;
    } catch {
      return null;
    }
  }

  private assertCurrent(generation: number): void {
    if (generation !== this.generation || JSON.stringify(this.read()) !== JSON.stringify(this.stored)) {
      throw new Error('The saved connection changed. Open Companion again and retry.');
    }
  }

  private write(value: SealedPairing | PairedDeviceRecord | null, generation: number): void {
    this.assertCurrent(generation);
    if (value) localStorage.setItem(PAIRING_STORAGE_KEY, JSON.stringify(value));
    else localStorage.removeItem(PAIRING_STORAGE_KEY);
    this.stored = value;
  }
}
