import http from 'node:http';
import { randomBytes, randomInt, createHash, timingSafeEqual, createPublicKey } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';
import { fileURLToPath } from 'node:url';

const secret = () => randomBytes(32).toString('base64url');
const hash = value => createHash('sha256').update(value).digest('hex');
const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const code = () => Array.from({ length: 8 }, () => alphabet[randomInt(alphabet.length)]).join('');
const normalize = value => String(value || '').toUpperCase().replace(/[ -]/g, '');
const tokenMatches = (token, digest) => typeof token === 'string' && typeof digest === 'string'
  && timingSafeEqual(Buffer.from(hash(token)), Buffer.from(digest));
const publicKey = value => {
  if (typeof value !== 'string' || !/^[A-Za-z0-9+/]{87}=$/.test(value)) return false;
  const raw = Buffer.from(value, 'base64');
  if (raw.length !== 65 || raw[0] !== 4) return false;
  try {
    createPublicKey({ format: 'jwk', key: { kty: 'EC', crv: 'P-256', x: raw.subarray(1, 33).toString('base64url'), y: raw.subarray(33).toString('base64url') } });
    return true;
  } catch { return false; }
};
const fail = (status, message) => { throw Object.assign(new Error(message), { status }); };

// Single-instance, persistent store. Only credential hashes and opaque encrypted messages
// are stored. Client keys never leave their endpoints. A reverse proxy must terminate TLS.
export function createPairingService({ database = ':memory:', origins = [], now = Date.now,
  codeTtl = 600_000, messageTtl = 120_000, maxDesktops = 10000 } = {}) {
  const db = new DatabaseSync(database);
  db.exec(`PRAGMA journal_mode=WAL;
    CREATE TABLE IF NOT EXISTS desktops(id TEXT PRIMARY KEY, auth TEXT, seen INTEGER);
    CREATE TABLE IF NOT EXISTS codes(code TEXT PRIMARY KEY, desktop TEXT UNIQUE, pub TEXT, expires INTEGER);
    CREATE TABLE IF NOT EXISTS devices(id TEXT PRIMARY KEY, desktop TEXT, auth TEXT, name TEXT, pub TEXT,
      desktopPub TEXT, state TEXT, expires INTEGER);
    CREATE TABLE IF NOT EXISTS messages(id TEXT PRIMARY KEY, device TEXT, desktop TEXT, payload TEXT,
      reply TEXT, expires INTEGER);
    CREATE INDEX IF NOT EXISTS messages_desktop ON messages(desktop);
    CREATE INDEX IF NOT EXISTS devices_desktop ON devices(desktop);`);
  const run = (sql, ...args) => db.prepare(sql).run(...args);
  const one = (sql, ...args) => db.prepare(sql).get(...args);
  const all = (sql, ...args) => db.prepare(sql).all(...args);
  const limits = new Map();
  function limit(key, ceiling, duration = 60000) {
    const at = now();
    if (limits.size >= 20000 && !limits.has(key)) fail(503, 'Service busy; try later.');
    let entry = limits.get(key);
    if (!entry || entry.until <= at) { entry = { count: 0, until: at + duration }; limits.set(key, entry); }
    if (++entry.count > ceiling) fail(429, 'Too many attempts; try later.');
  }
  function collect() {
    const at = now();
    run('DELETE FROM codes WHERE expires <= ?', at);
    run("DELETE FROM devices WHERE state != 'approved' AND expires <= ?", at);
    run('DELETE FROM messages WHERE expires <= ?', at);
    // Unclaimed registrations do not fill the database forever.
    run('DELETE FROM desktops WHERE seen < ? AND id NOT IN (SELECT desktop FROM devices) AND id NOT IN (SELECT desktop FROM codes)', at - 86400000);
    for (const [key, entry] of limits) if (entry.until <= at) limits.delete(key);
  }
  const timer = setInterval(collect, 30000);
  timer.unref();
  const server = http.createServer(async (req, res) => {
    const origin = req.headers.origin;
    const headers = { 'Content-Type': 'application/json', 'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer', Vary: 'Origin' };
    if (origin && origins.includes(origin)) headers['Access-Control-Allow-Origin'] = origin;
    const send = (status, body) => { res.writeHead(status, headers); res.end(JSON.stringify(body)); };
    try {
      if (origin && !origins.includes(origin)) fail(403, 'Origin not allowed.');
      if (req.method === 'OPTIONS') {
        headers['Access-Control-Allow-Methods'] = 'GET, POST, DELETE, OPTIONS';
        headers['Access-Control-Allow-Headers'] = 'Authorization, Content-Type';
        return send(204, {});
      }
      // Do not trust X-Forwarded-For supplied by clients. Edge rate limits supplement this
      // conservative socket-IP budget when a reverse proxy combines client addresses.
      const ip = req.socket.remoteAddress || 'unknown';
      limit(`all:${ip}`, 2400);
      collect();
      const path = new URL(req.url, 'http://service').pathname;
      if (path === '/health' && req.method === 'GET') return send(200, { status: 'ok', protocol: 2 });
      const parts = path.split('/').filter(Boolean);
      if (parts[0] !== 'v2') fail(404, 'Not found.');
      const auth = req.headers.authorization?.replace(/^Bearer /, '') || '';
      const desktopAuth = id => {
        const record = one('SELECT * FROM desktops WHERE id = ?', id);
        if (!record || !tokenMatches(auth, record.auth)) fail(401, 'Unauthorized.');
        run('UPDATE desktops SET seen = ? WHERE id = ?', now(), id);
        return record;
      };
      const deviceAuth = (id, approved = true) => {
        const record = one('SELECT * FROM devices WHERE id = ?', id);
        if (!record || !tokenMatches(auth, record.auth)) fail(401, 'Unauthorized or expired.');
        if (approved && record.state !== 'approved') fail(403, 'Desktop approval required.');
        return record;
      };
      let body = {};
      if (req.method === 'POST') {
        if (!req.headers['content-type']?.startsWith('application/json')) fail(415, 'JSON required.');
        let length = 0; const chunks = [];
        for await (const chunk of req) {
          length += chunk.length;
          if (length > 800000) fail(413, 'Message too large.');
          chunks.push(chunk);
        }
        try { body = JSON.parse(Buffer.concat(chunks).toString('utf8')); }
        catch { fail(400, 'Invalid JSON.'); }
        if (!body || typeof body !== 'object' || Array.isArray(body)) fail(400, 'Object required.');
      }
      if (path === '/v2/desktops' && req.method === 'POST') {
        limit(`register:${ip}`, 10, 3600000);
        if (one('SELECT COUNT(*) AS n FROM desktops').n >= maxDesktops) fail(503, 'Service full.');
        const id = secret(); const token = secret();
        run('INSERT INTO desktops VALUES (?, ?, ?)', id, hash(token), now());
        return send(201, { desktopId: id, desktopToken: token });
      }
      if (parts[1] === 'desktops' && parts[2]) {
        const desktop = parts[2]; desktopAuth(desktop);
        if (parts.length === 4 && parts[3] === 'codes' && req.method === 'POST') {
          limit(`code:${desktop}`, 20);
          if (!publicKey(body.publicKey)) fail(400, 'P-256 public key required.');
          let value; do { value = code(); } while (one('SELECT code FROM codes WHERE code = ?', value));
          run('DELETE FROM codes WHERE desktop = ?', desktop);
          run("DELETE FROM devices WHERE desktop = ? AND state = 'pending'", desktop);
          const expiresAt = now() + codeTtl;
          run('INSERT INTO codes VALUES (?, ?, ?, ?)', value, desktop, body.publicKey, expiresAt);
          return send(201, { code: `${value.slice(0, 4)}-${value.slice(4)}`, expiresAt });
        }
        if (parts.length === 4 && parts[3] === 'requests' && req.method === 'GET') {
          return send(200, all("SELECT id, name, pub AS publicKey, expires AS expiresAt FROM devices WHERE desktop = ? AND state = 'pending'", desktop));
        }
        if (parts.length === 6 && parts[3] === 'requests' && parts[5] === 'decision' && req.method === 'POST') {
          const device = one('SELECT * FROM devices WHERE desktop = ? AND id = ?', desktop, parts[4]);
          if (!device) fail(404, 'Request expired or already decided.');
          if (typeof body.approved !== 'boolean') fail(400, 'Decision required.');
          if (device.state === (body.approved ? 'approved' : 'rejected')) return send(200, { approved: body.approved });
          if (device.state !== 'pending') fail(409, 'Request already decided.');
          run('UPDATE devices SET state = ? WHERE id = ?', body.approved ? 'approved' : 'rejected', device.id);
          if (body.approved) {
            run('DELETE FROM codes WHERE desktop = ?', desktop);
            run("UPDATE devices SET state = 'rejected' WHERE desktop = ? AND state = 'pending'", desktop);
          }
          return send(200, { approved: body.approved });
        }
        if (parts.length === 4 && parts[3] === 'devices' && req.method === 'GET') {
          return send(200, all("SELECT id, name, pub AS publicKey FROM devices WHERE desktop = ? AND state = 'approved'", desktop));
        }
        if (parts.length === 5 && parts[3] === 'devices' && req.method === 'DELETE') {
          run('DELETE FROM messages WHERE desktop = ? AND device = ?', desktop, parts[4]);
          run('DELETE FROM devices WHERE desktop = ? AND id = ?', desktop, parts[4]);
          return send(200, { revoked: true });
        }
        if (parts.length === 4 && parts[3] === 'messages' && req.method === 'GET') {
          return send(200, all('SELECT id, device, payload FROM messages WHERE desktop = ? AND reply IS NULL LIMIT 8', desktop));
        }
        if (parts.length === 5 && parts[3] === 'messages' && req.method === 'POST') {
          if (typeof body.payload !== 'string' || body.payload.length > 790000) fail(400, 'Encrypted payload required.');
          const prior = one('SELECT reply FROM messages WHERE desktop = ? AND id = ?', desktop, parts[4]);
          if (prior?.reply) {
            if (prior.reply !== body.payload) fail(409, 'Message already answered.');
            return send(200, { delivered: true });
          }
          const result = run('UPDATE messages SET reply = ?, payload = ? WHERE desktop = ? AND id = ? AND reply IS NULL', body.payload, '', desktop, parts[4]);
          if (!result.changes) fail(404, 'Message expired or already answered.');
          return send(200, { delivered: true });
        }
        if (parts.length === 3 && req.method === 'DELETE') {
          run('DELETE FROM messages WHERE desktop = ?', desktop);
          run('DELETE FROM devices WHERE desktop = ?', desktop);
          run('DELETE FROM codes WHERE desktop = ?', desktop);
          run('DELETE FROM desktops WHERE id = ?', desktop);
          return send(200, { revoked: true });
        }
      }
      if (path === '/v2/requests' && req.method === 'POST') {
        limit(`attempt:${ip}`, 12);
        const entry = one('SELECT * FROM codes WHERE code = ?', normalize(body.code));
        if (!entry) fail(404, 'Code invalid or expired.');
        if (!publicKey(body.publicKey) || typeof body.deviceName !== 'string' || !body.deviceName.trim() || body.deviceName.length > 60) fail(400, 'Device name and P-256 public key required.');
        if (one('SELECT COUNT(*) AS n FROM devices WHERE desktop = ?', entry.desktop).n >= 20) fail(429, 'Device limit reached; remove a device first.');
        const id = secret(); const token = secret();
        run('INSERT INTO devices VALUES (?, ?, ?, ?, ?, ?, ?, ?)', id, entry.desktop, hash(token), body.deviceName.trim(), body.publicKey, entry.pub, 'pending', entry.expires);
        return send(201, { requestId: id, deviceToken: token, desktopPublicKey: entry.pub, expiresAt: entry.expires });
      }
      if (parts[1] === 'requests' && parts.length === 3 && req.method === 'GET') {
        const device = deviceAuth(parts[2], false);
        return send(200, { status: device.state, deviceId: device.id });
      }
      if (parts[1] === 'requests' && parts.length === 3 && req.method === 'DELETE') {
        const device = deviceAuth(parts[2], false);
        run('DELETE FROM messages WHERE device = ?', device.id);
        run('DELETE FROM devices WHERE id = ?', device.id);
        return send(200, { cancelled: true });
      }
      if (parts[1] === 'devices' && parts[2]) {
        const device = deviceAuth(parts[2]);
        if (parts.length === 4 && parts[3] === 'status' && req.method === 'GET') {
          const desktop = one('SELECT seen FROM desktops WHERE id = ?', device.desktop);
          return send(200, { connected: Boolean(desktop && now() - desktop.seen < 15000) });
        }
        if (parts.length === 4 && parts[3] === 'messages' && req.method === 'POST') {
          limit(`message:${device.id}`, 120);
          if (typeof body.id !== 'string' || !/^[a-zA-Z0-9_-]{16,80}$/.test(body.id) || typeof body.payload !== 'string' || body.payload.length > 790000) fail(400, 'Message ID and encrypted payload required.');
          const existing = one('SELECT device FROM messages WHERE id = ?', body.id);
          if (existing) {
            if (existing.device !== device.id) fail(409, 'Message ID unavailable.');
            return send(200, { id: body.id });
          }
          if (one('SELECT COUNT(*) AS n FROM messages').n >= 256 || one('SELECT COUNT(*) AS n FROM messages WHERE desktop = ?', device.desktop).n >= 24 || one('SELECT COUNT(*) AS n FROM messages WHERE device = ?', device.id).n >= 2) fail(429, 'Wait for pending messages.');
          run('INSERT INTO messages VALUES (?, ?, ?, ?, NULL, ?)', body.id, device.id, device.desktop, body.payload, now() + messageTtl);
          return send(201, { id: body.id });
        }
        if (parts.length === 5 && parts[3] === 'messages' && req.method === 'GET') {
          const message = one('SELECT reply FROM messages WHERE id = ? AND device = ?', parts[4], device.id);
          if (!message) fail(404, 'Message expired.');
          // Keep the bounded response until TTL so a dropped HTTP response is retryable.
          return send(200, { payload: message.reply });
        }
        if (parts.length === 5 && parts[3] === 'messages' && req.method === 'DELETE') {
          run('DELETE FROM messages WHERE id = ? AND device = ? AND reply IS NOT NULL', parts[4], device.id);
          return send(200, { acknowledged: true });
        }
      }
      fail(404, 'Not found.');
    } catch (error) { if (!res.headersSent) send(error.status || 500, { error: error.status ? error.message : 'Service unavailable.' }); }
  });
  server.requestTimeout = 15000;
  server.headersTimeout = 10000;
  server.on('close', () => { clearInterval(timer); db.close(); });
  return server;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const origins = (process.env.ALLOWED_ORIGINS || '').split(',').filter(Boolean);
  if (!origins.length) throw new Error('Set ALLOWED_ORIGINS to explicit desktop/PWA origins.');
  const server = createPairingService({ database: process.env.PAIRING_DATABASE || 'pairing.sqlite', origins });
  server.listen(Number(process.env.PORT || 8787), '0.0.0.0');
  for (const signal of ['SIGTERM', 'SIGINT']) process.on(signal, () => server.close());
}
