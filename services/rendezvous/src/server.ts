/**
 * Genie3D Companion Rendezvous & Encrypted Relay Server
 * 
 * Facilitates peer connection and forwards end-to-end encrypted packets
 * between paired Genie3D desktop instances and mobile companions.
 * 
 * Does not inspect, decrypt, or retain photo payloads.
 */

import { WebSocketServer, WebSocket } from 'ws';
import * as http from 'http';

const PORT = parseInt(process.env.PORT || '8765', 10);

interface ClientSession {
  socket: WebSocket;
  role: 'desktop' | 'mobile';
  fingerprint: string;
  peerFingerprint?: string;
  lastSeen: number;
}

const sessions = new Map<string, ClientSession>();

const server = http.createServer((req, res) => {
  if (req.url === '/health') {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ status: 'ok', activeSessions: sessions.size }));
    return;
  }
  res.writeHead(404);
  res.end();
});

const wss = new WebSocketServer({ server });

wss.on('connection', (ws: WebSocket, req) => {
  let boundSessionId: string | null = null;

  ws.on('message', (data: Buffer | string) => {
    try {
      const message = JSON.parse(data.toString());

      if (message.type === 'register') {
        const { role, fingerprint, targetFingerprint } = message;
        if (!fingerprint || !role) {
          ws.send(JSON.stringify({ type: 'error', message: 'Missing registration credentials' }));
          return;
        }

        boundSessionId = `${role}:${fingerprint}`;
        sessions.set(boundSessionId, {
          socket: ws,
          role,
          fingerprint,
          peerFingerprint: targetFingerprint,
          lastSeen: Date.now(),
        });

        ws.send(JSON.stringify({ type: 'registered', role, fingerprint }));

        // Notify peer if already connected
        if (targetFingerprint) {
          const peerKey = role === 'mobile' ? `desktop:${targetFingerprint}` : `mobile:${targetFingerprint}`;
          const peer = sessions.get(peerKey);
          if (peer && peer.socket.readyState === WebSocket.OPEN) {
            peer.socket.send(JSON.stringify({ type: 'peer_connected', peerRole: role, peerFingerprint: fingerprint }));
            ws.send(JSON.stringify({ type: 'peer_connected', peerRole: peer.role, peerFingerprint: peer.fingerprint }));
          }
        }
        return;
      }

      // Forward opaque encrypted data directly to peer
      if (message.type === 'relay') {
        const { targetFingerprint, payload } = message;
        const current = boundSessionId ? sessions.get(boundSessionId) : null;
        if (!current) {
          ws.send(JSON.stringify({ type: 'error', message: 'Session not registered' }));
          return;
        }

        const peerTarget = targetFingerprint || current.peerFingerprint;
        if (!peerTarget) {
          ws.send(JSON.stringify({ type: 'error', message: 'No target peer designated' }));
          return;
        }

        const targetRole = current.role === 'desktop' ? 'mobile' : 'desktop';
        const peer = sessions.get(`${targetRole}:${peerTarget}`);

        if (peer && peer.socket.readyState === WebSocket.OPEN) {
          peer.socket.send(JSON.stringify({
            type: 'relay',
            fromRole: current.role,
            fromFingerprint: current.fingerprint,
            payload,
          }));
        } else {
          ws.send(JSON.stringify({ type: 'peer_offline', targetFingerprint: peerTarget }));
        }
      }
    } catch {
      ws.send(JSON.stringify({ type: 'error', message: 'Invalid protocol frame' }));
    }
  });

  ws.on('close', () => {
    if (boundSessionId) {
      const existing = sessions.get(boundSessionId);
      if (existing && existing.peerFingerprint) {
        const peerRole = existing.role === 'desktop' ? 'mobile' : 'desktop';
        const peer = sessions.get(`${peerRole}:${existing.peerFingerprint}`);
        if (peer && peer.socket.readyState === WebSocket.OPEN) {
          peer.socket.send(JSON.stringify({ type: 'peer_disconnected', role: existing.role }));
        }
      }
      sessions.delete(boundSessionId);
    }
  });
});

server.listen(PORT, () => {
  console.log(`Genie3D Rendezvous Server listening on port ${PORT}`);
});
