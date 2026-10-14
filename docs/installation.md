# Installation & Sideloading Guide (Windows Developer)

## iOS (iPhone 11 Pro Baseline)

Because the developer environment is Windows-based without a local Mac, GitHub Actions produces an unsigned `.ipa` artifact:

1. **Download Build**: Go to GitHub Actions → latest **Build iOS Companion** run → download the `Genie3DCompanion-iOS-unsigned.zip` artifact.
2. **Launch Sideloadly**: Open [Sideloadly](https://sideloadly.io/) on Windows.
3. **Connect Device**: Connect your iPhone 11 Pro via Lightning / USB cable.
4. **Sign & Install**:
   - Drag `Genie3DCompanion-unsigned.ipa` into Sideloadly.
   - Enter your Apple ID (free personal team account).
   - Click **Start** to sign and sideload.
5. **Trust Certificate**: On iPhone, navigate to **Settings → General → VPN & Device Management** and tap **Trust** on your developer profile.
6. **Note on Expiration**: Free personal developer certificates expire after 7 days; re-sideload with Sideloadly when prompted.

## Android (Samsung Galaxy A52s Baseline)

1. **Download Build**: Go to GitHub Actions → latest **Build Android Companion** run → download `Genie3DCompanion-Android-Debug.zip`.
2. **Install**:
   - Transfer the `.apk` file to your Galaxy A52s via USB or direct download.
   - Tap the APK in your file manager to install (enable "Install unknown apps" if prompted).
   - Alternatively, install via ADB:
     ```powershell
     adb install app-debug.apk
     ```

## Web (PWA)

1. Open `https://<user>.github.io/Genie3D-Companion/` or your local development server in Safari (iOS) or Chrome (Android).
2. Tap **Share → Add to Home Screen** (iOS) or the **Install** prompt (Android).
