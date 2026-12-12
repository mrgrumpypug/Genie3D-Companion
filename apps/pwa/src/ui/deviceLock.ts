import { createLockPasskey, PAIRING_STORAGE_KEY, PairingVault, platformVerificationAvailable } from '../services/pairingVault';

const sessionWindow = 15 * 60 * 1000;

export const deviceLockSettings = `
  <details class="card" aria-labelledby="device-lock-title">
    <summary id="device-lock-title">Reconnect verification</summary>
    <p id="device-lock-details"></p>
    <div class="device-lock-actions">
      <button type="button" class="btn-primary" id="device-lock-enable" hidden>Enable reconnect verification</button>
      <button type="button" class="btn-primary" id="device-lock-now" hidden>Lock now</button>
      <button type="button" class="btn-secondary" id="device-lock-cancel" hidden>Cancel setup</button>
    </div>
    <p id="device-lock-setup-status" role="status" class="device-lock-status"></p>
  </details>`;

export const deviceLockScreen = `
  <dialog id="device-lock-screen" aria-labelledby="device-locked-title">
    <div class="device-lock-content">
      <img src="./icon-192.png" width="64" height="64" alt="" />
      <h1 id="device-locked-title">Verify to reconnect</h1>
      <p id="device-locked-description">Use your device’s screen lock to reconnect.</p>
      <button type="button" class="btn-primary" id="device-lock-unlock" autofocus>Verify device</button>
      <label class="reconnect-opt-out">
        <input type="checkbox" id="device-lock-opt-out" />
        I don’t want to be bothered, I don’t care about security
      </label>
      <button type="button" class="btn-secondary" id="device-lock-confirm-opt-out" hidden>Verify and turn off future checks</button>
      <p id="device-lock-unlock-status" role="status" class="device-lock-status"></p>
      <button type="button" class="btn-secondary" id="device-lock-reset">Reset lock and pair again</button>
    </div>
  </dialog>`;

export function bindDeviceLock(vault: PairingVault, onLock: () => void, onUnlock: () => void) {
  const shell = document.getElementById('app-shell')!;
  const dialog = document.querySelector<HTMLDialogElement>('#device-lock-screen')!;
  const setup = document.querySelector<HTMLButtonElement>('#device-lock-enable')!;
  const cancel = document.querySelector<HTMLButtonElement>('#device-lock-cancel')!;
  const lockNow = document.querySelector<HTMLButtonElement>('#device-lock-now')!;
  const unlock = document.querySelector<HTMLButtonElement>('#device-lock-unlock')!;
  const optOut = document.querySelector<HTMLInputElement>('#device-lock-opt-out')!;
  const confirmOptOut = document.querySelector<HTMLButtonElement>('#device-lock-confirm-opt-out')!;
  const reset = document.querySelector<HTMLButtonElement>('#device-lock-reset')!;
  const details = document.getElementById('device-lock-details')!;
  const setupStatus = document.getElementById('device-lock-setup-status')!;
  const unlockStatus = document.getElementById('device-lock-unlock-status')!;
  const description = document.getElementById('device-locked-description')!;
  let enrollment: Awaited<ReturnType<typeof createLockPasskey>> | undefined;
  let available: boolean | undefined;
  let busy = false;
  let backgroundedAt: number | undefined;
  let lastContact = Date.now();

  const render = () => {
    setup.hidden = vault.enabled || available !== true;
    setup.textContent = enrollment ? 'Confirm passkey' : 'Enable reconnect verification';
    cancel.hidden = !enrollment;
    lockNow.hidden = !vault.enabled;
    details.textContent = vault.enabled
      ? 'Require your screen lock when your connection expires or you return after 15 minutes away.'
      : 'Use your device’s screen lock to protect your saved pairing.';
    const showing = vault.locked || vault.needsSetup;
    shell.hidden = showing;
    description.textContent = vault.needsSetup
      ? 'Set up a device passkey to protect your saved desktop connection.'
      : 'Use your device’s screen lock to reconnect.';
    unlock.textContent = vault.needsSetup ? enrollment ? 'Confirm passkey' : 'Set up passkey' : 'Verify device';
    confirmOptOut.textContent = vault.needsSetup ? 'Continue with checks off' : 'Verify and turn off future checks';
    setup.disabled = cancel.disabled = optOut.disabled = confirmOptOut.disabled = reset.disabled = busy;
    unlock.disabled = busy || (vault.needsSetup && available !== true);
    confirmOptOut.hidden = !optOut.checked;
    reset.hidden = !vault.locked;
    if (showing && !dialog.open) dialog.showModal();
    else if (!showing && dialog.open) {
      dialog.close();
      optOut.checked = false;
    }
  };

  const lock = () => {
    if (!vault.enabled || vault.locked) return;
    vault.lock();
    unlockStatus.textContent = '';
    optOut.checked = false;
    render();
    onLock();
  };

  const verify = async (op: 'setup' | 'unlock' | 'disable', status: HTMLElement) => {
    if (busy) return;
    busy = true;
    status.textContent = '';
    render();
    try {
      if (op === 'setup') {
        if (!enrollment) {
          enrollment = await createLockPasskey();
          status.textContent = 'Confirm your passkey to protect this pairing.';
          return;
        }
        await vault.enable(enrollment);
        enrollment = undefined;
      } else if (vault.locked) {
        await vault.unlock();
      }
      if (op === 'disable') {
        vault.disable();
        enrollment = undefined;
      }
      if (document.hidden && vault.enabled) {
        lock();
        return;
      }
      lastContact = Date.now();
      backgroundedAt = undefined;
      render();
      onUnlock();
    } catch (error) {
      status.textContent = error instanceof DOMException && error.name === 'NotAllowedError'
        ? 'Verification stopped. Try again when you’re ready.'
        : error instanceof Error ? error.message : 'Device verification failed.';
    } finally {
      busy = false;
      render();
    }
  };

  setup.addEventListener('click', () => void verify('setup', setupStatus));
  cancel.addEventListener('click', () => { enrollment = undefined; setupStatus.textContent = ''; render(); });
  lockNow.addEventListener('click', lock);
  unlock.addEventListener('click', () => void verify(vault.needsSetup ? 'setup' : 'unlock', unlockStatus));
  optOut.addEventListener('change', render);
  confirmOptOut.addEventListener('click', () => void verify('disable', unlockStatus));
  reset.addEventListener('click', () => {
    if (!window.confirm('Reset reconnect verification and remove this browser’s saved desktop pairing?')) return;
    try {
      vault.reset();
      location.reload();
    } catch {
      unlockStatus.textContent = 'Could not reset the device lock. Try again.';
    }
  });
  dialog.addEventListener('cancel', event => event.preventDefault());

  const expired = (since: number) => Date.now() - since >= sessionWindow || Date.now() < since;
  const permitsConnection = () => {
    if (vault.enabled && !vault.locked && (expired(lastContact) || (backgroundedAt !== undefined && expired(backgroundedAt)))) lock();
    return !vault.locked && !vault.needsSetup;
  };
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) backgroundedAt = Date.now();
    else {
      permitsConnection();
      backgroundedAt = undefined;
    }
  }, true);
  window.addEventListener('pagehide', lock);
  window.addEventListener('storage', event => {
    if (event.storageArea !== localStorage || (event.key !== PAIRING_STORAGE_KEY && event.key !== null)) return;
    lock();
    location.reload();
  });

  render();
  void platformVerificationAvailable().then(supported => {
    available = supported;
    if (!supported && vault.needsSetup) unlockStatus.textContent = 'Device verification needs a supported browser and passkey provider.';
    render();
  });
  return { refresh: render, permitsConnection, markContact: () => { lastContact = Date.now(); } };
}
