# iPadVoice9 (`ipadvoiced` + `VoiceKey9`)

Ditado por voz em português para **iPad 2 (iOS 9.3.5 `armv7`)** usando **Faster-Whisper local no Proxmox**, sem depender dos servidores antigos desativados da Apple ou do Gboard.

---

## Como funciona

1. **`ipadvoiced` (`/usr/libexec/ipadvoiced`)**: LaunchDaemon leve em Objective-C que escuta localmente em `127.0.0.1:8765`, grava áudio WAV PCM mono 16 kHz sob demanda do usuário (com corte automático em 60s / 1 min) e envia para o container `speaches` (`faster-whisper`) no seu Proxmox.
2. **`VoiceKey9.dylib`**: Tweak MobileSubstrate que adiciona:
   - Botão **`🎤 Ditado`** no canto superior direito do teclado do iOS 9.
   - Atalho de **segurar a barra de espaço por 0,6s** para iniciar/concluir a fala.
   - Ação **`Ditado por Voz (Whisper)`** no **Activator** (*Ajustes → Activator*).
   - Pílula visual no topo da tela (*"● Ouvindo... (toque para concluir)"* → *"Transcrevendo fala..."* → *"✓ Ditado pronto"*).
   - Inserção direta do texto transcrito onde está o cursor (`UIKeyboardImpl`) + cópia automática no `Colar` (`UIPasteboard`).

---

## Passo 1: Subir o Whisper Local no Proxmox

Em um container/VM Linux com Docker no seu Proxmox, rode:

```bash
bash scripts/proxmox_whisper_setup.sh
```

Anote o IP exibido ao final (ex.: `http://192.168.1.50:8000/v1/audio/transcriptions`).

Se o IP do container Whisper for diferente de `192.168.1.10`, edite `layout/var/mobile/Library/Preferences/org.ipad2whisper.voice.json` antes de compilar (ou edite `/var/mobile/Library/Preferences/org.ipad2whisper.voice.json` direto no iPad depois — não precisa reiniciar o daemon).

---

## Passo 2: Compilar o pacote `.deb` (`armv7`)

Em qualquer Ubuntu/Debian (container no Proxmox ou WSL no Windows), copie a pasta `ipad-voice` e execute:

```bash
bash scripts/build_on_linux.sh
```

O script baixa automaticamente o **Theos**, a toolchain **Clang 10 (`armv7`)**, o **`iPhoneOS9.3.sdk`** e gera o arquivo `.deb` dentro de `ipad-voice/packages/`.

---

## Passo 3: Instalar no iPad 2 via SSH

Do seu Windows PowerShell (usando a chave SSH configurada `~/.ssh/id_ed25519`):

```powershell
scp -O -i ~/.ssh/id_ed25519 -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa .\packages\org.ipad2whisper.voice_1.0.0_iphoneos-arm.deb root@<IPAD_IP>:/tmp/ipadvoice.deb

ssh -i ~/.ssh/id_ed25519 -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa root@<IPAD_IP> "dpkg -i /tmp/ipadvoice.deb && killall -9 SpringBoard"
```

---

## Teste rápido

1. Teste o daemon pelo SSH no iPad:
   ```bash
   curl http://127.0.0.1:8765/status
   ```
2. Abra o **Notas** ou **Safari** no iPad, clique num campo de texto e toque no botão **`🎤 Ditado`** no topo direito do teclado (ou segure a **barra de espaço** por 0,6s).
3. Fale em português e toque na pílula vermelha no topo (ou em **`🎤 Ditado`** novamente) — o texto aparece digitado direto no cursor!
