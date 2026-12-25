# iPadVoice9 (`ipadvoiced` + `VoiceKey9`)

Local voice dictation for **iPad 2 (iOS 9.3.5 `armv7`)** using **Faster-Whisper on your LAN**, without relying on Apple's or Gboard's discontinued legacy cloud endpoints.

---

## How It Works

1. **`ipadvoiced` (`/usr/libexec/ipadvoiced`)**: Lightweight Objective-C LaunchDaemon listening locally on `127.0.0.1:8765`. Captures 16 kHz mono PCM WAV audio on demand (with a 60s / 1 min safety cutoff) and sends it to a `speaches` (`faster-whisper`) container on your server.
2. **`VoiceKey9.dylib`**: MobileSubstrate tweak that adds:
   - A **`🎤 Dictate`** button at the top-right of the iOS 9 keyboard.
   - A **0.6s spacebar long-press** shortcut to start/finish dictation.
   - A **`Voice Dictation (Whisper)`** listener in **Activator** (*Settings → Activator*).
   - A floating status pill at the top of the screen (*"● Listening... (tap to finish)"* → *"Transcribing speech..."* → *"✓ Dictation ready"*).
   - Direct text insertion at the active cursor (`UIKeyboardImpl`) + automatic clipboard copy (`UIPasteboard`).

---

## Step 1: Start Local Whisper on Your Server

On a Linux container/VM with Docker:

```bash
bash scripts/proxmox_whisper_setup.sh
```

Note the printed URL at the end (e.g., `http://192.168.1.10:8000/v1/audio/transcriptions`).

If your Whisper server IP is different from `192.168.1.10`, update `layout/var/mobile/Library/Preferences/org.ipad2whisper.voice.json` before building (or edit `/var/mobile/Library/Preferences/org.ipad2whisper.voice.json` directly on the iPad afterward — no daemon restart needed).

---

## Step 2: Build the `.deb` Package (`armv7`)

On any Ubuntu/Debian environment (VM, LXC container, or Windows WSL), copy `ipad-voice` and run:

```bash
bash scripts/build_on_linux.sh
```

The script automatically downloads **Theos**, the **Clang 10 (`armv7`)** toolchain, and **`iPhoneOS9.3.sdk`**, then outputs the `.deb` inside `ipad-voice/packages/`.

---

## Step 3: Install on iPad 2 via SSH

From your machine (using your configured SSH key `~/.ssh/id_ed25519`):

```powershell
scp -O -i ~/.ssh/id_ed25519 -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa .\packages\org.ipad2whisper.voice_1.0.0_iphoneos-arm.deb root@<IPAD_IP>:/tmp/ipadvoice.deb

ssh -i ~/.ssh/id_ed25519 -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa root@<IPAD_IP> "dpkg -i /tmp/ipadvoice.deb && killall -9 SpringBoard"
```

---

## Quick Test

1. Check the daemon over SSH on the iPad:
   ```bash
   curl http://127.0.0.1:8765/status
   ```
2. Open **Notes** or **Safari** on the iPad, tap a text field, and tap **`🎤 Dictate`** at the top-right of the keyboard (or long-press the **spacebar** for 0.6s).
3. Speak and tap the red pill at the top (or **`🎤 Dictate`** again) — the transcribed text is typed directly at the cursor!
