# Genie3D Companion 2.0 — Architecture

Genie3D Companion 2.0 is designed as a local-first, modular mobile subsystem that complements the Genie3D Windows desktop application.

```mermaid
graph TD
    subgraph Mobile Devices
        iOS[iOS App - SwiftUI & ARKit]
        Android[Android App - Compose & ARCore]
        PWA[Web App - TypeScript PWA]
    end

    subgraph Connectivity Plane
        LAN[Direct Local LAN HTTP / mDNS]
        Relay[Encrypted Rendezvous Relay WebSocket]
    end

    subgraph Genie3D Desktop
        Receiver[Companion API Receiver v1]
        Queue[Intake & Stage Handoff]
        Recon[Hunyuan / DA3 / CADFit Pipeline]
    end

    iOS -->|Local Auth| LAN
    Android -->|Local Auth| LAN
    PWA -->|Local Auth| LAN
    iOS -.->|Remote E2EE| Relay
    Android -.->|Remote E2EE| Relay

    LAN --> Receiver
    Relay --> Receiver
    Receiver --> Queue
    Queue --> Recon
```

## Architectural Tenets

1. **Local-First & Direct**: Communication defaults to high-speed local Wi-Fi without internet or cloud storage dependencies.
2. **Explicit State Machines**: Paired $\ne$ Connected $\ne$ Uploading $\ne$ Imported. No fictitious success indicators.
3. **Hardware-Tuned Camera Tracking**:
   - iOS: Uses ARKit 6 visual-inertial tracking on iPhone 11 Pro baseline. No LiDAR requirement.
   - Android: Uses ARCore motion tracking on Galaxy A52s baseline.
4. **Resumable Atomic Transfers**: Photos are committed in transactional chunks with SHA-256 verification and atomic finalization.
5. **Preserved Parent Architecture**: Desktop model reconstruction, weights, Hunyuan adapters, DA3, and CADFit remain untouched.
