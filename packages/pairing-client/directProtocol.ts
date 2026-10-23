// Addressed, direct-only transport. No directory, DNS discovery service, STUN or relay.
export const DIRECT_PREFIX = 'direct:';
export function directAddress(value: string): string {
  const url = new URL(value.startsWith(DIRECT_PREFIX) ? value.slice(DIRECT_PREFIX.length) : value);
  if (url.protocol !== 'https:' || url.username || url.password || url.search || url.hash || url.pathname !== '/') {
    throw new Error('Enter the computer HTTPS address shown in Genie3D.');
  }
  return url.origin;
}
export function directInvitation(input: string, address = ''): { service: string; code: string; publicKey: string } {
  let code = input, publicKey = '';
  const manual = /^(https:\/\/\S+)\s+([A-Za-z2-9 -]+)$/.exec(input.trim());
  if (manual) { address = manual[1]; code = manual[2]; }
  else if (input.startsWith('https://')) {
    const url = new URL(input), fields = new URLSearchParams(url.hash.slice(1));
    address = fields.get('address') || '';
    code = fields.get('code') || '';
    publicKey = fields.get('key') || '';
  }
  if (!address) throw new Error('Scan the desktop QR or enter its HTTPS address and pairing code. A code alone cannot locate the computer without a directory.');
  code = code.replace(/[ -]/g, '').toUpperCase();
  if (!/^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{8}$/.test(code)) throw new Error('Enter the eight-character pairing code.');
  if (publicKey && !/^[A-Za-z0-9+/]{87}=$/.test(publicKey)) throw new Error('Invalid desktop public key.');
  return { service: DIRECT_PREFIX + directAddress(address), code, publicKey };
}
