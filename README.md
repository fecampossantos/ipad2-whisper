# ipad2-whisper

Ditado por voz moderno para **iPad 2 e dispositivos iOS 9 (32-bit `armv7`)** usando **Faster-Whisper local** na sua própria rede.

Os servidores originais de Ditado/Siri do iOS 9 e as APIs antigas de voz de teclados como o Gboard foram desativados há anos, e o hardware de 2011 (Apple A5, 512 MB de RAM) não comporta modelos Whisper rodando localmente no aparelho. O **ipad2-whisper** resolve isso dividindo o trabalho em duas partes leves:

1. **`ipadvoiced` (LaunchDaemon Objective-C `armv7`):** roda em segundo plano no iPad escutando apenas em `127.0.0.1:8765`, captura áudio leve (WAV PCM 16 kHz, 16-bit, mono) sob acionamento do usuário (com corte de segurança configurável de 1 minuto) e envia para um container **Faster-Whisper (`speaches`)** na sua rede local.
2. **`VoiceKey9` (Tweak MobileSubstrate):** adiciona um botão **`🎤 Ditado`** no teclado nativo do iOS 9, atalho de **segurar a barra de espaço por 0,6s**, integração com **Activator**, indicador visual flutuante (*"● Ouvindo..."* → *"Transcrevendo..."*) e inserção direta do texto transcrito onde o cursor estiver ativo (com cópia automática para o `UIPasteboard`).

---

## Arquitetura

```text
+-------------------------------------------------------------------+
| iPad 2 / iOS 9.3.5 (armv7)                                        |
|                                                                   |
|  [VoiceKey9.dylib] (UIKit + SpringBoard)                          |
|   - Botao "Ditado" no teclado / Segurar Barra de Espaco (0.6s)    |
|   - Evento opcional no Activator                                  |
|   - HUD visual no topo + insercao direta no cursor / Pasteboard   |
|          |                                     ^                  |
|          | POST http://127.0.0.1:8765/toggle   | Darwin Notify +  |
|          v                                     | /tmp result      |
|  [ipadvoiced] (LaunchDaemon - AVAudioRecorder 16 kHz mono WAV)    |
+---------------------------------|---------------------------------+
                                  | POST /v1/audio/transcriptions
                                  v (multipart/form-data, LAN)
+-------------------------------------------------------------------+
| Servidor Local (Docker / Proxmox / Linux)                         |
|  speaches (faster-whisper CPU int8) - porta 8000                  |
+-------------------------------------------------------------------+
```

---

## Estrutura do Repositório

```text
ipad-voice/
├── Makefile                 # Build Theos multi-target (armv7, iOS SDK 9.3)
├── control                  # Metadados do pacote Debian (.deb)
├── entitlements.plist       # Entitlement de microfone assinado via ldid
├── VoiceKey9.plist          # Filtro MobileSubstrate (com.apple.UIKit)
├── daemon/                  # Codigo-fonte Objective-C do daemon ipadvoiced
├── tweak/                   # Codigo-fonte Logos/Objective-C do tweak VoiceKey9
├── layout/                  # LaunchDaemon plist, postinst/prerm e JSON padrao
├── scripts/
│   ├── proxmox_whisper_setup.sh  # Sobe o container faster-whisper (speaches)
│   └── build_on_linux.sh         # Instala Theos + SDK 9.3 e gera o .deb
└── tests/                   # Suite de verificacao estrutural e contrato WAV/STT
```

---

## Pré-requisitos

- **Dispositivo iOS:** iPad 2 (ou outro aparelho 32-bit `armv7` no iOS 9.x) com jailbreak, **MobileSubstrate (Cydia Substrate)** e **OpenSSH** instalados.
- **Servidor na rede local:** máquina/VM/container Linux com Docker para rodar o `faster-whisper` (`speaches`).
- **Ambiente de compilação:** qualquer Linux Debian/Ubuntu (VM, container LXC ou WSL no Windows) para rodar `build_on_linux.sh`.

---

## Passo a Passo

### 1. Subir o servidor Faster-Whisper na rede local

No seu servidor Linux com Docker:

```bash
bash ipad-voice/scripts/proxmox_whisper_setup.sh
```

O script sobe o container `ghcr.io/speaches-ai/speaches:latest-cpu` na porta `8000`, baixa o modelo `Systran/faster-whisper-base` (`int8`) e exibe a URL final, por exemplo:

```text
http://192.168.1.10:8000/v1/audio/transcriptions
```

### 2. Configurar o IP do servidor Whisper

Edite o arquivo `ipad-voice/layout/var/mobile/Library/Preferences/org.ipad2whisper.voice.json` com o IP real do seu servidor Whisper:

```json
{
  "stt_url": "http://192.168.1.10:8000/v1/audio/transcriptions",
  "model": "Systran/faster-whisper-base",
  "language": "pt",
  "max_record_seconds": 60
}
```

> Você também pode alterar esse JSON diretamente no iPad depois da instalação (`/var/mobile/Library/Preferences/org.ipad2whisper.voice.json`) — o daemon recarrega as configurações automaticamente a cada gravação.

### 3. Compilar o pacote `.deb` (`armv7`)

Em um ambiente Ubuntu/Debian ou WSL:

```bash
bash ipad-voice/scripts/build_on_linux.sh
```

O script instala automaticamente o **Theos**, a toolchain **Clang 10 com suporte a `armv7`**, o **`iPhoneOS9.3.sdk`** e gera o pacote `.deb` em `ipad-voice/packages/`.

### 4. Instalar no iPad via SSH

Substitua `<IPAD_IP>` pelo endereço IP do seu iPad na rede Wi-Fi:

```bash
scp -O -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa \
  ipad-voice/packages/*.deb root@<IPAD_IP>:/tmp/ipadvoice.deb

ssh -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa \
  root@<IPAD_IP> "dpkg -i /tmp/ipadvoice.deb && killall -9 SpringBoard"
```

---

## Como Usar no iPad

1. Abra qualquer aplicativo com campo de texto (**Notas**, **Safari**, etc.) para abrir o teclado.
2. Inicie a gravação de uma das três formas:
   - Tocando no botão **`🎤 Ditado`** no canto superior direito do teclado;
   - **Segurando a barra de espaço** por ~0,6 segundo;
   - Usando qualquer gesto configurado em **Ajustes → Activator → Ditado por Voz (Whisper)**.
3. Uma pílula vermelha **`● Ouvindo... (toque para concluir)`** aparecerá no topo da tela.
4. Fale normalmente e toque na pílula (ou novamente em `🎤 Ditado`) para finalizar — o texto transcrito será digitado automaticamente onde está o cursor e também ficará copiado na Área de Transferência.

---

## API HTTP Local (`127.0.0.1:8765`)

O daemon `ipadvoiced` escuta exclusivamente em `127.0.0.1` (inacessível pela rede externa) e inclui cabeçalhos CORS para uso opcional por WebApps locais:

| Método | Rota | Descrição |
| --- | --- | --- |
| `GET` | `/status` | Retorna `state` (`idle`, `recording`, `transcribing`), `last_text` e `last_error`. |
| `POST` | `/start` | Inicia gravação do microfone em WAV 16 kHz mono. |
| `POST` | `/stop` | Para a gravação, envia ao Whisper e retorna `{"ok": true, "text": "..."}` (`?inject=1` também injeta no teclado ativo). |
| `POST` | `/toggle?inject=1` | Alterna entre iniciar gravação e parar/injetar texto no cursor. |

---

## Testes de Verificação do Pacote

Para validar formatação LF, balanceamento de blocos Objective-C, consistência das notificações Darwin e cabeçalhos WAV/multipart:

```bash
node ipad-voice/tests/verify_package.js
```

---

## Privacidade e Segurança

- **Apenas Loopback:** o socket HTTP faz `bind()` em `INADDR_LOOPBACK` (`127.0.0.1`), impedindo acionamento remoto pela rede Wi-Fi.
- **100% sob demanda e visível:** a sessão `AVAudioSession` só fica ativa enquanto o banner vermelho **"● Ouvindo..."** está na tela e possui corte máximo automático (`max_record_seconds`, padrão `60` segundos).
- **Zero captura de digitação:** o tweak não intercepta teclas digitadas pelo usuário; apenas chama `insertText:` quando uma transcrição de voz solicitada termina.
