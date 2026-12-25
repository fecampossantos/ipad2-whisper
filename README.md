# ipad2-whisper

Modern voice dictation for **iPad 2 and legacy iOS 9 devices (32-bit `armv7`)** powered by a **local Faster-Whisper server** on your own network.

Apple's legacy iOS 9 Dictation/Siri servers and third-party voice keyboard APIs (such as old Gboard versions) were shut down years ago, and 2011 hardware (Apple A5, 512 MB RAM) cannot run Whisper models on-device. **ipad2-whisper** solves this by splitting the work into two lightweight components:

1. **`ipadvoiced` (Objective-C `armv7` LaunchDaemon):** runs in the background on the iPad listening strictly on `127.0.0.1:8765`, captures lightweight audio (16 kHz, 16-bit, mono PCM WAV) on explicit user trigger (with a configurable 60-second safety cutoff), and sends it to a **Faster-Whisper (`speaches`)** container on your local network.
2. **`VoiceKey9` (MobileSubstrate Tweak):** adds a **`🎤 Dictate`** button to the native iOS 9 keyboard, a **0.6s spacebar long-press** shortcut, **Activator** integration, a floating status pill (*"● Listening..."* → *"Transcribing..."*), and direct text insertion at the active cursor (with automatic `UIPasteboard` fallback).

---

## Architecture

```text
+-------------------------------------------------------------------+
| iPad 2 / iOS 9.3.5 (armv7)                                        |
|                                                                   |
|  [VoiceKey9.dylib] (UIKit + SpringBoard)                          |
|   - "Dictate" button on keyboard / Spacebar long-press (0.6s)     |
|   - Optional Activator listener                                   |
|   - Top HUD pill + direct cursor insertion / Pasteboard fallback  |
|          |                                     ^                  |
|          | POST http://127.0.0.1:8765/toggle   | Darwin Notify +  |
|          v                                     | /tmp result      |
|  [ipadvoiced] (LaunchDaemon - AVAudioRecorder 16 kHz mono WAV)    |
+---------------------------------|---------------------------------+
                                  | POST /v1/audio/transcriptions
                                  v (multipart/form-data, LAN)
+-------------------------------------------------------------------+
| Local Server (Docker / Proxmox / Linux)                           |
|  speaches (faster-whisper CPU int8) - port 8000                   |
+-------------------------------------------------------------------+
```

---

## Repository Structure

```text
ipad-voice/
├── Makefile                 # Multi-target Theos build (armv7, iOS SDK 9.3)
├── control                  # Debian package metadata (.deb)
├── entitlements.plist       # Microphone TCC entitlement signed via ldid
├── VoiceKey9.plist          # MobileSubstrate filter (com.apple.UIKit)
├── daemon/                  # Objective-C source for ipadvoiced
├── tweak/                   # Logos/Objective-C source for VoiceKey9
├── layout/                  # LaunchDaemon plist, postinst/prerm, and default JSON
├── scripts/
│   ├── proxmox_whisper_setup.sh  # Starts the faster-whisper (speaches) container
│   └── build_on_linux.sh         # Installs Theos + SDK 9.3 and builds the .deb
└── tests/                   # Structural verification and WAV/STT contract tests
```

---

## Prerequisites

- **iOS Device:** Jailbroken iPad 2 (or other 32-bit `armv7` device on iOS 9.x) with **MobileSubstrate (Cydia Substrate)** and **OpenSSH** installed.
- **Local Network Server:** Linux machine/VM/container with Docker to run `faster-whisper` (`speaches`).
- **Build Environment:** Any Debian/Ubuntu Linux environment (VM, LXC container, or Windows WSL) to run `build_on_linux.sh`.

---

## Setup Guide

### 1. Start the Faster-Whisper Server on Your LAN

On your Linux server with Docker:

```bash
bash ipad-voice/scripts/proxmox_whisper_setup.sh
```

The script starts `ghcr.io/speaches-ai/speaches:latest-cpu` on port `8000`, pre-downloads `Systran/faster-whisper-base` (`int8`), and prints the endpoint URL, e.g.:

```text
http://192.168.1.10:8000/v1/audio/transcriptions
```

### 2. Configure Your Whisper Server IP & Language

Edit `ipad-voice/layout/var/mobile/Library/Preferences/org.ipad2whisper.voice.json` with your Whisper server's IP and preferred language (`"auto"` for automatic detection across languages such as Portuguese and English, or `"pt"`, `"en"`, `"es"`, etc.):

```json
{
  "stt_url": "http://192.168.1.151:8000/v1/audio/transcriptions",
  "model": "Systran/faster-whisper-base",
  "language": "auto",
  "max_record_seconds": 60
}
```

> You can also edit this JSON directly on the iPad after installation (`/var/mobile/Library/Preferences/org.ipad2whisper.voice.json`) — the daemon reloads it on every recording without needing a restart.

### 3. Build the `.deb` Package (`armv7`)

On any Ubuntu/Debian or WSL environment:

```bash
bash ipad-voice/scripts/build_on_linux.sh
```

The script automatically installs **Theos**, the **Clang 10 toolchain (`armv7`)**, and **`iPhoneOS9.3.sdk`**, then outputs the `.deb` package under `ipad-voice/packages/`.

### 4. Install on the iPad via SSH

Replace `<IPAD_IP>` with your iPad's Wi-Fi IP address:

```bash
scp -O -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa \
  ipad-voice/packages/*.deb root@<IPAD_IP>:/tmp/ipadvoice.deb

ssh -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa \
  root@<IPAD_IP> "dpkg -i /tmp/ipadvoice.deb && killall -9 SpringBoard"
```

---

## Usage on the iPad

1. Open any app with a text field (**Notes**, **Safari**, etc.) to bring up the keyboard.
2. Start recording using any of the three triggers:
   - Tap the **`🎤 Dictate`** button at the top-right corner of the keyboard;
   - **Long-press the spacebar** for ~0.6 seconds;
   - Trigger any gesture assigned in **Settings → Activator → Voice Dictation (Whisper)**.
3. A red status pill **`● Listening... (tap to finish)`** will appear at the top of the screen.
4. Speak normally, then tap the pill (or tap `🎤 Dictate` again) to stop — the transcribed text is inserted directly at the cursor and copied to the clipboard.

---

## Local HTTP API (`127.0.0.1:8765`)

`ipadvoiced` binds strictly to `127.0.0.1` (unreachable from the external network) and includes CORS headers for optional local WebApp integration:

| Method | Route | Description |
| --- | --- | --- |
| `GET` | `/status` | Returns `state` (`idle`, `recording`, `transcribing`), `last_text`, and `last_error`. |
| `POST` | `/start` | Starts microphone recording in 16 kHz mono PCM WAV. |
| `POST` | `/stop` | Stops recording, sends audio to Whisper, and returns `{"ok": true, "text": "..."}` (`?inject=1` also inserts into the active keyboard). |
| `POST` | `/toggle?inject=1` | Toggles between starting recording and stopping/inserting text at the cursor. |

---

## Package Verification Tests

To validate LF line endings, Objective-C brace balance, Darwin notification consistency, and WAV/multipart contracts:

```bash
node ipad-voice/tests/verify_package.js
```

---

## Privacy & Security

- **Loopback Only:** the HTTP socket binds strictly to `INADDR_LOOPBACK` (`127.0.0.1`), preventing remote triggers over Wi-Fi.
- **On-Demand & Visible:** `AVAudioSession` is only active while the red **"● Listening..."** banner is visible on screen and enforces an automatic safety cutoff (`max_record_seconds`, default `60` seconds).
- **No Keystroke Logging:** the tweak never intercepts keystrokes typed by the user; it only calls `insertText:` when a user-requested voice transcription finishes.
