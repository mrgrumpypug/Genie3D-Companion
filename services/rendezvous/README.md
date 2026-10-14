# Genie3D Rendezvous & Relay Server

This lightweight service coordinates out-of-home remote connectivity between mobile Companion devices and the Genie3D desktop application.

## Principles

1. **No Port Forwarding Required**: Both the desktop app and the mobile device make outbound connections to the rendezvous server.
2. **End-to-End Encryption**: The relay server transports opaque encrypted binary and JSON frames. It cannot view images, camera poses, or projects.
3. **Low Overhead**: Pure Node.js WebSocket relay with minimal memory consumption.
4. **Self-Hostable**: Deployable on any inexpensive VPS (e.g., Hetzner, DigitalOcean) with Docker or systemd.

## Quick Start

```bash
npm install
npm run build
PORT=8765 npm start
```

## Health Check

`GET http://your-server:8765/health` returns:
```json
{
  "status": "ok",
  "activeSessions": 2
}
```
