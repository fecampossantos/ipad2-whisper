# Especificação de Design: Sistema de Voz Local para iPad 2 (`ipadvoiced` + `VoiceKey9`)

- **Data:** 2026-12-24
- **Dispositivo-alvo:** iPad 2 (`iPad2,1` / `A1395`, chip Apple A5 32-bit `armv7`, 512 MB RAM)
- **Sistema Operacional:** iOS 9.3.5 com jailbreak untethered (`Carbon` + `iocaste`)
- **Backend STT:** `faster-whisper` (`speaches`) rodando localmente no servidor Proxmox

---

## 1. Objetivo e Escopo

Restaurar e modernizar a entrada de voz no iPad 2 (cujo suporte nativo a Ditado/Siri e teclados de terceiros como Gboard foi descontinuado nos servidores originais), focando nesta **Fase 1** exclusivamente no **daemon de microfone + tweak de ditado global no iOS 9** (sem alterar o `dashboard.html` por enquanto):

1. **Ditado global em qualquer aplicativo do iOS 9:** atalho no teclado (segurar a barra de espaço por 0,6s) e listener do **Activator** (qualquer gesto configurável, como toque duplo na barra de status) que gravam a fala pelo microfone do iPad, transcrevem em português via Whisper local no Proxmox, inserem o texto diretamente no campo ativo via `UIKeyboardImpl` e copiam como fallback para o `UIPasteboard`.
2. **API local pronta (`127.0.0.1:8765`):** o daemon já expõe os endpoints HTTP locais com CORS para futura integração opcional com o `dashboard.html` numa Fase 2, mas o arquivo `dashboard.html` permanece intacto nesta entrega.

Fora de escopo nesta fase: alterações no `dashboard.html`, reconhecimento de voz embarcado (offline no chip A5), palavra de ativação contínua (*wake word* 24/7 no microfone do iPad) e síntese de voz (TTS).

---

## 2. Arquitetura Geral

O sistema é dividido em **quatro unidades isoladas** com interfaces bem definidas:

```text
+-----------------------------------------------------------------------+
| iPad 2 (iOS 9.3.5 - armv7)                                            |
|                                                                       |
|  [dashboard.html] --- HTTP (127.0.0.1:8765/start, /stop) ---+         |
|         |                                                   |         |
|   HTTP (/api/conversation/process                           v         |
|         ou fallback de intencoes)                     [ipadvoiced]    |
|         |                                            (LaunchDaemon)   |
|         |                                           AVAudioRecorder   |
|         |                                                   ^         |
|         |            HTTP (127.0.0.1:8765/toggle?inject=1)  |         |
|         |       +-------------------------------------------+         |
|         |       |    Darwin notify + /tmp/ipadvoice_result.txt        |
|         |       v                                           |         |
|  [VoiceKey9.dylib] (MobileSubstrate: SpringBoard + UIKit)   |         |
|   - Segurar Barra de Espaco / Evento Activator              |         |
|   - HUD flutuante no SpringBoard + UIPasteboard             |         |
|   - UIKeyboardImpl insertText: no app ativo                 |         |
+---------|---------------------------------------------------|---------+
          |                                                   |
          v                                                   v
+----------------------------+            +-----------------------------+
| Home Assistant (HAOS VM)   |            | Whisper Local (Proxmox)     |
| http://192.168.1.10        |            | speaches / faster-whisper   |
| Executa dispositivos reais |            | POST :8000/v1/audio/...     |
+----------------------------+            +-----------------------------+
```

---

## 3. Especificação das Unidades

### 3.1. Unidade 1: Serviço STT Local no Proxmox (`speaches` / `faster-whisper`)

- **Container:** imagem compatível com a API OpenAI Audio (`ghcr.io/speaches-ai/speaches:latest-cpu` ou `fedirz/faster-whisper-server:latest-cpu`), rodando em Docker ou LXC no Proxmox.
- **Modelo padrão:** `Systran/faster-whisper-small` ou `Systran/faster-whisper-base` (quantização `int8` para resposta em ~1–2s em CPU sem exigir GPU dedicada).
- **Contrato HTTP consumido pelo iPad:**
  - `POST http://<PROXMOX_STT_HOST>:8000/v1/audio/transcriptions`
  - `Content-Type: multipart/form-data`
  - Campos: `file` (`voice.wav`, WAV PCM 16 kHz, 16-bit, mono), `model` (configurável), `language=pt`, `response_format=json`.
  - Resposta esperada: `{"text": "texto transcrito"}`.

### 3.2. Unidade 2: `ipadvoiced` (LaunchDaemon em Objective-C)

- **Processo e ciclo de vida:**
  - Binário `armv7` instalado em `/usr/libexec/ipadvoiced`.
  - Gerenciado pelo `launchd` via `/Library/LaunchDaemons/org.ipad2whisper.voiced.plist` (`RunAtLoad = true`, `KeepAlive = true`, usuário `root`).
  - Vinculado apenas a `Foundation`, `AVFoundation` e `CoreAudio` (sem `UIKit`, evitando dependências gráficas no daemon).
- **Assinatura e Entitlements (`entitlements.plist` via `ldid -S`):**
  - `platform-application`: `true`
  - `com.apple.private.security.no-container`: `true`
  - `com.apple.private.tcc.allow`: `["kTCCServiceMicrophone"]`
  - `application-identifier`: `"org.ipad2whisper.voiced"`
- **Configuração em disco (`/var/mobile/Library/Preferences/org.ipad2whisper.voice.json`):**
  ```json
  {
    "stt_url": "http://192.168.1.10:8000/v1/audio/transcriptions",
    "model": "Systran/faster-whisper-base",
    "language": "pt",
    "max_record_seconds": 15
  }
  ```
  *(O arquivo é recarregado a cada requisição para permitir ajustes via SSH sem reiniciar o daemon.)*
- **Captura de áudio:**
  - Ativa `AVAudioSession` (`AVAudioSessionCategoryPlayAndRecord` com `AVAudioSessionCategoryOptionMixWithOthers`) **somente durante a gravação** e desativa imediatamente ao parar, economizando bateria/CPU e sem bloquear sons do sistema.
  - Formato: Linear PCM (`kAudioFormatLinearPCM`), `16000.0 Hz`, `1` canal (mono), `16 bits`, little-endian, salvo em `/tmp/ipadvoice_rec.wav` (~32 KB por segundo de áudio).
  - Timer de segurança automático (`max_record_seconds`, padrão `15s`): se o usuário esquecer a gravação aberta, o daemon encerra e descarta/processa automaticamente.
- **Servidor HTTP Local (`127.0.0.1:8765`):**
  - Implementado com socket TCP POSIX (`PF_INET`, `INADDR_LOOPBACK` apenas — inacessível de fora do iPad por segurança).
  - Todos os endpoints incluem cabeçalhos CORS (`Access-Control-Allow-Origin: *`, `Access-Control-Allow-Methods: GET, POST, OPTIONS`, `Access-Control-Allow-Headers: Content-Type`).
  - **Rotas:**
    - `OPTIONS /*` → `204 No Content` (preflight CORS).
    - `GET /status` → `200 OK` com `{"ok": true, "state": "idle" | "recording" | "transcribing", "last_text": "..."}`.
    - `POST /start` → inicia gravação, emite notificação Darwin `org.ipad2whisper.voice.recording_started`, retorna `{"ok": true, "state": "recording"}`.
    - `POST /stop` (opcional `?inject=1`) → finaliza gravação, emite `org.ipad2whisper.voice.transcribing`, envia `voice.wav` via `NSURLSession` (`multipart/form-data`, timeout 20s) para `stt_url`:
      - Em caso de sucesso: grava texto UTF-8 em `/tmp/ipadvoice_result.txt`, se `inject=1` emite `org.ipad2whisper.voice.result_ready`, senão emite `org.ipad2whisper.voice.idle`, e retorna `{"ok": true, "state": "idle", "text": "..."}`.
      - Em caso de erro/fala vazia: emite `org.ipad2whisper.voice.error` e retorna `{"ok": false, "state": "idle", "error": "mensagem"}`.
    - `POST /toggle?inject=1` → atalho atômico usado pelo teclado/Activator: se estiver `idle`, executa `/start`; se estiver `recording`, executa `/stop?inject=1`.

### 3.3. Unidade 3: `VoiceKey9.dylib` (Tweak MobileSubstrate para Ditado Global)

- **Filtro MobileSubstrate (`VoiceKey9.plist`):** carrega em `com.apple.UIKit` (para cobrir `SpringBoard` e aplicativos com teclado).
- **Responsabilidades no `SpringBoard`:**
  1. **Integração com `libactivator` (`LAEventListener`):** registra o evento `org.ipad2whisper.voice.toggle` (*"Alternar Ditado por Voz"*) para que o usuário possa associar qualquer gesto no app Ajustes → Activator (ex.: toque duplo na barra de status). Ao disparar, faz `POST http://127.0.0.1:8765/toggle?inject=1` em thread de background.
  2. **HUD flutuante leve:** escuta as notificações Darwin `recording_started`, `transcribing`, `result_ready`, `idle` e `error`, exibindo uma pílula discreta no topo da tela (*"🎤 Ouvindo... toque para parar"*, *"⏳ Transcrevendo..."*, *"✓ Texto inserido"* ou *"✕ Erro no Whisper"*), clicável para encerrar a gravação.
  3. **Fallback garantido no `UIPasteboard`:** ao receber `org.ipad2whisper.voice.result_ready`, lê `/tmp/ipadvoice_result.txt` e copia para `[UIPasteboard generalPasteboard].string` (para que o texto esteja sempre disponível no *Colar* mesmo se nenhum teclado estiver aberto).
- **Responsabilidades nos aplicativos com teclado aberto (`UIKit`):**
  1. **Gatilho na Barra de Espaço:** adiciona um `UILongPressGestureRecognizer` (`minimumPressDuration = 0.6s`) na view do teclado (`UIKeyboardLayoutStar`) restrito à região inferior central (barra de espaço), chamando `POST http://127.0.0.1:8765/toggle?inject=1`.
  2. **Injeção direta no cursor:** ao receber `org.ipad2whisper.voice.result_ready` na main thread, verifica se `[[UIApplication sharedApplication] applicationState] == UIApplicationStateActive` e se `[UIKeyboardImpl activeInstance]` possui um `delegate` de entrada ativo; caso positivo, chama `insertText:` (com fallback para `addInputString:`), digitando o texto transcrito diretamente onde está o cursor.

### 3.4. Fase 2 Futura (Fora desta entrega): Integração no `dashboard.html`

- **Nenhuma alteração será feita no `dashboard.html` nesta etapa.**
- Os endpoints `POST /start`, `POST /stop` e `GET /status` de `ipadvoiced` já nascem prontos com CORS em `127.0.0.1:8765` caso o usuário deseje adicionar um botão no dashboard futuramente.

---

## 4. Tratamento de Erros e Segurança

- **Isolamento de rede no iPad:** `ipadvoiced` faz `bind()` estritamente em `127.0.0.1:8765` (`htonl(INADDR_LOOPBACK)`), impedindo que outros dispositivos na rede Wi-Fi acionem o microfone do iPad remotamente.
- **Proteção contra microfone preso:** timer máximo de 15 segundos em `ipadvoiced` encerra `AVAudioRecorder` e libera `AVAudioSession` mesmo se a página web fechar ou travar no meio da gravação.
- **Servidor Proxmox offline:** timeout de 20s na chamada HTTP ao Whisper; limpa o estado interno para `idle` e retorna mensagem amigável sem travar futuras gravações.
- **Concorrência:** `ipadvoiced` serializa mudanças de estado (`idle` → `recording` → `transcribing` → `idle`); chamadas duplicadas a `/start` enquanto já grava apenas retornam o estado atual sem abrir segunda sessão de áudio.

---

## 5. Build, Empacotamento e Testes

- **Estrutura do projeto em `ipad-voice\`:**
  - `Makefile` (Theos multi-projeto compilando `ipadvoiced` tool + `VoiceKey9` tweak para `ARCHS = armv7`, `TARGET = iphone:clang:9.3:8.0`)
  - `control` (metadados do pacote `.deb` `org.ipad2whisper.voice`)
  - `entitlements.plist` (permissões TCC do microfone para `ipadvoiced`)
  - `daemon/main.m`, `daemon/VoiceDaemonServer.h`, `daemon/VoiceDaemonServer.m`
  - `tweak/Tweak.xm`, `tweak/VoiceKey9.plist`
  - `layout/Library/LaunchDaemons/org.ipad2whisper.voiced.plist`
  - `layout/var/mobile/Library/Preferences/org.ipad2whisper.voice.json`
  - `scripts/build_on_linux.sh` (script de 1 comando que instala Theos + toolchain + `iPhoneOS9.3.sdk` caso ausentes e gera o `.deb` final)
  - `scripts/proxmox_whisper_setup.sh` (comando Docker/LXC pronto para subir o `speaches` / `faster-whisper` na porta `8000` no Proxmox)
- **Plano de verificação passo a passo:**
  1. Subir o container `faster-whisper` no Proxmox e validar `curl http://<IP_PROXMOX>:8000/health` (ou envio de um `.wav` de teste).
  2. Rodar `build_on_linux.sh` para gerar `org.ipad2whisper.voice_1.0.0_iphoneos-arm.deb` e instalar no iPad via SSH (`dpkg -i` + respring).
  3. Testar o daemon isolado via `curl http://127.0.0.1:8765/status`, `/start` e `/stop` dentro do iPad.
  4. Abrir o app Notas ou Safari no iPad, segurar a barra de espaço (ou usar o gesto do Activator), falar uma frase em português e validar a inserção automática do texto no cursor + cópia no `UIPasteboard`.
