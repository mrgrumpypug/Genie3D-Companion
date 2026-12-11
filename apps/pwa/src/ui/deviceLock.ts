import { createLockPasskey, PAIRING_STORAGE_KEY, PairingVault, platformVerificationAvailable } from '../services/pairingVault';

export const deviceLockSettings = `
  <section class="card" aria-labelledby="device-lock-title">
    <h2 id="device-lock-title" class="card-title">Device lock</h2>
    <p id="device-lock-details">Require your device's screen lock to open Companion.</p>
    <div class="device-lock-actions">
      <button type="button" class="btn-primary" id="device-lock-enable" hidden>Set up device lock</button>
      <button type="button" class="btn-primary" id="device-lock-now" hidden>Lock now</button>
      <button type="button" class="btn-secondary" id="device-lock-cancel" hidden>Cancel setup</button>
      <button type="button" class="btn-secondary" id="device-lock-disable" hidden>Turn off</button>
    </div>
    <p id="device-lock-setup-status" role="status" class="device-lock-status"></p>
  </section>`;

export const deviceLockScreen = `
  <dialog id="device-lock-screen" aria-labelledby="device-locked-title">
    <div class="device-lock-content">
      <img src="./icon-192.png" width="64" height="64" alt="" />
      <h1 id="device-locked-title">Companion is locked</h1>
      <p>Use your device’s screen lock to continue.</p>
      <button type="button" class="btn-primary" id="device-lock-unlock" autofocus>Unlock Companion</button>
      <p id="device-lock-unlock-status" role="status" class="device-lock-status"></p>
      <button type="button" class="btn-secondary" id="device-lock-reset">Reset lock and pair again</button>
    </div>
  </dialog>`;

export function bindDeviceLock(vault: PairingVault, onLock: () => void, onUnlock: () => void): void {
  const shell = document.getElementById('app-shell')!;
  const dialog = document.querySelector<HTMLDialogElement>('#device-lock-screen')!;
  const setup = document.querySelector<HTMLButtonElement>('#device-lock-enable')!;
  const cancel = document.querySelector<HTMLButtonElement>('#device-lock-cancel')!;
  const lockNow = document.querySelector<HTMLButtonElement>('#device-lock-now')!;
  const disable = document.querySelector<HTMLButtonElement>('#device-lock-disable')!;
  const unlock = document.querySelector<HTMLButtonElement>('#device-lock-unlock')!;
  const reset = document.querySelector<HTMLButtonElement>('#device-lock-reset')!;
  const details = document.getElementById('device-lock-details')!;
  const setupStatus = document.getElementById('device-lock-setup-status')!;
  const unlockStatus = document.getElementById('device-lock-unlock-status')!;
  let enrollment: Awaited<ReturnType<typeof createLockPasskey>> | undefined;
  let available = false;

  const render = () => {
    setup.hidden = vault.enabled || !available;
    setup.textContent = enrollment ? 'Confirm device lock' : 'Set up device lock';
    cancel.hidden = !enrollment;
    lockNow.hidden = disable.hidden = !vault.enabled;
    details.textContent = vault.enabled
      ? 'Companion locks when you leave it. Your saved desktop pairing is encrypted.'
      : available
        ? 'Use Face ID, Touch ID, or your device passcode, depending on your device.'
        : 'Device lock requires a secure browser and a supported screen lock.';
    shell.hidden = vault.locked;
    if (vault.locked && !dialog.open) dialog.showModal();
    else if (!vault.locked && dialog.open) dialog.close();
  };

  const lock = () => {
    if (!vault.enabled || vault.locked) return;
    vault.lock();
    unlockStatus.textContent = '';
    render();
    onLock();
  };

  setup.addEventListener('click', async () => {
    setup.disabled = cancel.disabled = true;
    setupStatus.textContent = '';
    try {
      if (enrollment) {
        await vault.enable(enrollment);
        enrollment = undefined;
        setupStatus.textContent = 'Device lock is on.';
        if (document.hidden) lock();
      } else {
        enrollment = await createLockPasskey();
        setupStatus.textContent = 'Confirm your passkey before saving device lock.';
      }
    } catch (error) {
      setupStatus.textContent = error instanceof DOMException && error.name === 'NotAllowedError'
        ? 'Verification stopped. Try again when you’re ready.'
        : error instanceof Error ? error.message : 'Device lock could not be set up.';
    } finally {
      setup.disabled = cancel.disabled = false;
      render();
    }
  });
  cancel.addEventListener('click', () => {
    enrollment = undefined;
    setupStatus.textContent = '';
    render();
  });
  disable.addEventListener('click', () => {
    try {
      vault.disable();
      setupStatus.textContent = 'Device lock is off.';
      render();
      setup.focus();
    } catch {
      setupStatus.textContent = 'Could not turn off device lock. Try again.';
    }
  });
  lockNow.addEventListener('click', lock);

  unlock.addEventListener('click', async () => {
    unlock.disabled = reset.disabled = true;
    unlockStatus.textContent = '';
    try {
      await vault.unlock();
      if (document.hidden) {
        vault.lock();
        return;
      }
      render();
      onUnlock();
    } catch (error) {
      unlockStatus.textContent = error instanceof DOMException && error.name === 'OperationError'
        ? 'Could not unlock Companion. This passkey could not decrypt the saved pairing.'
        : 'Could not unlock Companion. Try again or reset the lock to pair again.';
    } finally {
      unlock.disabled = reset.disabled = false;
      if (vault.locked) unlock.focus();
    }
  });
  reset.addEventListener('click', () => {
    if (!window.confirm('Reset device lock and remove this browser’s saved desktop pairing?')) return;
    try {
      vault.reset();
      location.reload();
    } catch {
      unlockStatus.textContent = 'Could not reset the device lock. Try again.';
    }
  });
  dialog.addEventListener('cancel', event => event.preventDefault());

  document.addEventListener('visibilitychange', () => { if (document.hidden) lock(); });
  window.addEventListener('pagehide', lock);
  window.addEventListener('storage', event => {
    if (event.storageArea !== localStorage || (event.key !== PAIRING_STORAGE_KEY && event.key !== null)) return;
    if (!vault.enabled && !event.newValue?.includes('"protection":')) return;
    lock();
    location.reload();
  });

  render();
  void platformVerificationAvailable().then(supported => {
    available = supported;
    render();
  });
}
