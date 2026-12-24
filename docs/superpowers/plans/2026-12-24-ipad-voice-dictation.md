# iPad 2 Local Voice Dictation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Criar um pacote Theos (`armv7`, iOS 9.3.5) contendo o daemon local `ipadvoiced` e o tweak visual de ditado `VoiceKey9` (sem alterar o `dashboard.html`), conectado ao `faster-whisper` local no Proxmox.

**Architecture:** Um serviço local `ipadvoiced` (`127.0.0.1:8765`) grava áudio WAV mono 16 kHz sob demanda explícita do usuário via `AVAudioRecorder` e envia via `multipart/form-data` para um container `speaches` (`faster-whisper`) no Proxmox. O tweak `VoiceKey9` exibe um indicador visual claro na tela durante a gravação, permite iniciar/parar pelo gesto do Activator ou segurando a barra de espaço e insere o texto transcrito no campo de texto ativo (com cópia para o `UIPasteboard`).

**Tech Stack:** Objective-C (ARC), Theos (`iphone:clang:9.3:8.0`, `ARCHS = armv7`), `AVFoundation`, `UIKit`, `libactivator`, Docker/LXC (`ghcr.io/speaches-ai/speaches:latest-cpu`), Python 3 (testes locais de contrato HTTP).

## Global Constraints

- Dispositivo-alvo: iPad 2 (`armv7` 32-bit, iOS 9.3.5, 512 MB RAM).
- Nenhuma modificação em `dashboard.html`.
- Escuta HTTP restrita exclusivamente a `127.0.0.1:8765` (loopback local) e limite máximo de gravação de 15 segundos por acionamento.
- Gravação sempre iniciada pelo usuário com feedback visual visível no HUD (*"Ouvindo..."* / *"Transcrevendo..."*).

---

### Task 1: Script de Provisionamento do Whisper Local no Proxmox + Teste de Contrato STT

**Files:**
- Create: `ipad-voice\scripts\proxmox_whisper_setup.sh`
- Create: `ipad-voice\tests\test_stt_contract.py`

**Interfaces:**
- Produces: Endpoint compatível `POST http://<PROXMOX_IP>:8000/v1/audio/transcriptions` retornando `{"text": "..."}` e validador Python do formato WAV 16 kHz mono + payload multipart.

- [ ] **Step 1: Escrever o teste de validação do contrato multipart WAV 16 kHz**
  Criar `tests/test_stt_contract.py` gerando um WAV PCM 16 kHz 16-bit mono válido em memória e verificando a montagem do `multipart/form-data` (`file`, `model`, `language=pt`, `response_format=json`) contra um servidor HTTP local simulado.
- [ ] **Step 2: Rodar o teste Python para validar o ambiente de testes**
  Run: `python ipad-voice\tests\test_stt_contract.py`
  Expected: `PASS`
- [ ] **Step 3: Criar `scripts/proxmox_whisper_setup.sh`**
  Script pronto para subir o container `ghcr.io/speaches-ai/speaches:latest-cpu` na porta `8000` com pré-download do modelo `Systran/faster-whisper-base` e verificação de saúde (`/health`).
- [ ] **Step 4: Commit**
  Run: `git add ipad-voice/scripts/proxmox_whisper_setup.sh ipad-voice/tests/test_stt_contract.py && git commit -m "feat(stt): add Proxmox faster-whisper setup and multipart contract test"`

---

### Task 2: Estrutura Base do Pacote Theos (`org.ipad2whisper.voice`) e Configurações

**Files:**
- Create: `ipad-voice\Makefile`
- Create: `ipad-voice\control`
- Create: `ipad-voice\entitlements.plist`
- Create: `ipad-voice\layout\Library\LaunchDaemons\org.ipad2whisper.voiced.plist`
- Create: `ipad-voice\layout\var\mobile\Library\Preferences\org.ipad2whisper.voice.json`

**Interfaces:**
- Produces: Projeto Theos configurando `TOOL_NAME = ipadvoiced` (`/usr/libexec/ipadvoiced`), `TWEAK_NAME = VoiceKey9`, LaunchDaemon plist e JSON de configuração (`stt_url`, `model`, `language`, `max_record_seconds`).

- [ ] **Step 1: Criar `control`, `entitlements.plist` e arquivos em `layout/`**
  Definir metadados Debian (`Architecture: iphoneos-arm`, dependências `mobilesubstrate, firmware (>= 9.0)`), plist do `launchd` e JSON padrão de preferências.
- [ ] **Step 2: Criar `Makefile` multi-target Theos para `armv7`**
  Configurar `ARCHS = armv7`, `TARGET = iphone:clang:9.3:8.0`, frameworks `Foundation AVFoundation CoreAudio` para o daemon e `UIKit Foundation` + `activator` (weak-linked) para o tweak, aplicando `ldid -Sentitlements.plist` no staging `after-ipadvoiced-stage`.
- [ ] **Step 3: Validar JSON e XML plists com script de checagem sintática**
  Run: `python -c "import json, plistlib, pathlib; base=pathlib.Path(r'ipad-voice'); json.loads((base/'layout/var/mobile/Library/Preferences/org.ipad2whisper.voice.json').read_bytes()); plistlib.loads((base/'entitlements.plist').read_bytes()); plistlib.loads((base/'layout/Library/LaunchDaemons/org.ipad2whisper.voiced.plist').read_bytes()); print('VALID')"`
  Expected: `VALID`
- [ ] **Step 4: Commit**
  Run: `git add ipad-voice/Makefile ipad-voice/control ipad-voice/entitlements.plist ipad-voice/layout && git commit -m "chore(theos): scaffold armv7 package layout and LaunchDaemon config"`

---

### Task 3: Implementação do Serviço de Áudio e Cliente STT (`ipadvoiced`)

**Files:**
- Create: `ipad-voice\daemon\VoiceRecorderService.h`
- Create: `ipad-voice\daemon\VoiceRecorderService.m`
- Create: `ipad-voice\daemon\LocalHttpServer.h`
- Create: `ipad-voice\daemon\LocalHttpServer.m`
- Create: `ipad-voice\daemon\main.m`

**Interfaces:**
- Consumes: `/var/mobile/Library/Preferences/org.ipad2whisper.voice.json`
- Produces: Rotas HTTP em `127.0.0.1:8765` (`GET /status`, `POST /start`, `POST /stop`, `POST /toggle`, `OPTIONS /*`), arquivo `/tmp/ipadvoice_result.txt` e notificações Darwin `org.ipad2whisper.voice.{recording_started,transcribing,result_ready,idle,error}`.

- [ ] **Step 1: Implementar `VoiceRecorderService` (`AVAudioRecorder` + upload multipart `NSURLSession`)**
  Gerenciar máquina de estados serializada (`idle`, `recording`, `transcribing`), sessão `AVAudioSession` sob demanda, timer de corte de 15s, envio multipart para `stt_url` e emissão das notificações Darwin.
- [ ] **Step 2: Implementar `LocalHttpServer` + `main.m`**
  Servidor HTTP loopback em `127.0.0.1:8765` com suporte a CORS e roteamento para `VoiceRecorderService` dentro de `NSRunLoop`.
- [ ] **Step 3: Verificar cobertura de cabeçalhos, imports e ausência de APIs iOS 10+**
  Checar estaticamente que apenas APIs presentes no SDK do iOS 9.3 são utilizadas (`NSURLSession`, `AVAudioRecorder`, `NSJSONSerialization`, `notify_post`).
- [ ] **Step 4: Commit**
  Run: `git add ipad-voice/daemon && git commit -m "feat(daemon): implement ipadvoiced audio recorder and Whisper client"`

---

### Task 4: Implementação do Tweak Visual de Ditado (`VoiceKey9`) e Script de Build Linux

**Files:**
- Create: `ipad-voice\tweak\VoiceKey9.plist`
- Create: `ipad-voice\tweak\Tweak.xm`
- Create: `ipad-voice\scripts\build_on_linux.sh`
- Create: `ipad-voice\README.md`

**Interfaces:**
- Consumes: HTTP `http://127.0.0.1:8765/toggle?inject=1`, `/tmp/ipadvoice_result.txt` e notificações Darwin de `ipadvoiced`.
- Produces: Tweak `VoiceKey9.dylib` (HUD visual de status, listener `org.ipad2whisper.voice.toggle` no Activator, toque longo de 0,6s na barra de espaço do teclado para iniciar/parar ditado, inserção de texto no campo ativo e cópia para `UIPasteboard`) + script `build_on_linux.sh` que gera o `.deb` final.

- [ ] **Step 1: Criar `VoiceKey9.plist` e `Tweak.xm`**
  Implementar o banner HUD clicável no SpringBoard, o registro opcional no `LAActivator` (via `NSClassFromString(@"LAActivator")` para não falhar caso o Activator seja removido), o gesto `UILongPressGestureRecognizer` na área da barra de espaço e a inserção limpa do texto transcrito no campo em foco.
- [ ] **Step 2: Criar `scripts/build_on_linux.sh` e `README.md`**
  Automatizar instalação do Theos + toolchain Linux + `iPhoneOS9.3.sdk` (em container Ubuntu/Debian no Proxmox ou WSL), compilação `make package FINALPACKAGE=1` e instruções de deploy via `scp` / `dpkg -i` no iPad (`<IPAD_IP>`).
- [ ] **Step 3: Validar sintaxe bash/LF dos scripts `.sh` para não quebrar no Linux com CRLF**
  Garantir terminações de linha LF (`\n`) em `build_on_linux.sh` e `proxmox_whisper_setup.sh`.
- [ ] **Step 4: Commit**
  Run: `git add ipad-voice/tweak ipad-voice/scripts/build_on_linux.sh ipad-voice/README.md && git commit -m "feat(tweak): add VoiceKey9 dictation UI tweak and automated Theos build script"`
