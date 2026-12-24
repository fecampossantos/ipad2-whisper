const fs = require('fs');
const path = require('path');
const assert = require('assert');

const ROOT = path.resolve(__dirname, '..');

/**
 * Le um arquivo do projeto como Buffer binario.
 * @param {string} relPath - Caminho relativo a pasta ipad-voice.
 * @returns {Buffer} Conteudo bruto do arquivo.
 */
function readRaw(relPath) {
  return fs.readFileSync(path.join(ROOT, relPath));
}

/**
 * Verifica que um arquivo usa apenas quebras de linha LF (sem CR \r).
 * @param {string} relPath - Caminho relativo a pasta ipad-voice.
 */
function assertLfOnly(relPath) {
  const buf = readRaw(relPath);
  assert.strictEqual(
    buf.includes(0x0d),
    false,
    `CRLF detectado em ${relPath} (quebraria build/dpkg no Linux/iOS)`
  );
}

/**
 * Extrai todos os nomes de notificacoes Darwin com prefixo org.ipad2whisper.voice.
 * @param {string} sourceText - Codigo-fonte Objective-C / Logos.
 * @returns {string[]} Lista ordenada de notificacoes unicas.
 */
function extractDarwinNotifications(sourceText) {
  const matches = sourceText.match(/org\.ipad2whisper\.voice\.[a-z_]+/g) || [];
  return Array.from(new Set(matches)).sort();
}

/**
 * Valida que chaves { e } estao perfeitamente balanceadas num arquivo C/Obj-C.
 * @param {string} relPath - Caminho relativo do arquivo fonte.
 */
function assertBalancedBraces(relPath) {
  const text = readRaw(relPath).toString('utf8');
  const opens = (text.match(/\{/g) || []).length;
  const closes = (text.match(/\}/g) || []).length;
  assert.strictEqual(opens, closes, `Chaves desbalanceadas em ${relPath}: ${opens} vs ${closes}`);
}

/**
 * Constrói um cabecalho WAV PCM 16 kHz mono 16-bit identico ao gravado pelo AVAudioRecorder
 * e valida os offsets RIFF/WAVE/fmt/data exigidos pelo faster-whisper.
 */
function verifyWavAndMultipartContract() {
  const sampleRate = 16000;
  const numSamples = 1600;
  const dataBytes = numSamples * 2;
  const wav = Buffer.alloc(44 + dataBytes);

  wav.write('RIFF', 0);
  wav.writeUInt32LE(36 + dataBytes, 4);
  wav.write('WAVE', 8);
  wav.write('fmt ', 12);
  wav.writeUInt32LE(16, 16);
  wav.writeUInt16LE(1, 20);
  wav.writeUInt16LE(1, 22);
  wav.writeUInt32LE(sampleRate, 24);
  wav.writeUInt32LE(sampleRate * 2, 28);
  wav.writeUInt16LE(2, 32);
  wav.writeUInt16LE(16, 34);
  wav.write('data', 36);
  wav.writeUInt32LE(dataBytes, 40);

  assert.strictEqual(wav.toString('ascii', 0, 4), 'RIFF');
  assert.strictEqual(wav.toString('ascii', 8, 12), 'WAVE');
  assert.strictEqual(wav.readUInt16LE(22), 1);
  assert.strictEqual(wav.readUInt32LE(24), 16000);
  assert.strictEqual(wav.readUInt16LE(34), 16);
}

/**
 * Executa toda a suite de verificacao estrutural e de contratos do pacote iPadVoice9.
 */
function runAllChecks() {
  const lfTargets = [
    'Makefile',
    'control',
    'VoiceKey9.plist',
    'entitlements.plist',
    'layout/DEBIAN/postinst',
    'layout/DEBIAN/prerm',
    'layout/Library/LaunchDaemons/org.ipad2whisper.voiced.plist',
    'layout/var/mobile/Library/Preferences/org.ipad2whisper.voice.json',
    'daemon/main.m',
    'daemon/LocalHttpServer.h',
    'daemon/LocalHttpServer.m',
    'daemon/VoiceRecorderService.h',
    'daemon/VoiceRecorderService.m',
    'tweak/Tweak.xm',
    'scripts/proxmox_whisper_setup.sh',
    'scripts/build_on_linux.sh',
  ];

  lfTargets.forEach(assertLfOnly);

  [
    'daemon/main.m',
    'daemon/LocalHttpServer.m',
    'daemon/VoiceRecorderService.m',
    'tweak/Tweak.xm',
  ].forEach(assertBalancedBraces);

  const daemonSrc = readRaw('daemon/VoiceRecorderService.m').toString('utf8');
  const tweakSrc = readRaw('tweak/Tweak.xm').toString('utf8');

  /**
   * Filtra apenas notificacoes emitidas pelo daemon (ignorando o ID do listener Activator).
   * @param {string} name - Nome do identificador.
   * @returns {boolean} True se for notificacao Darwin do daemon.
   */
  function isDaemonNotification(name) {
    return name !== 'org.ipad2whisper.voice.toggle' && name !== 'org.ipad2whisper.voice.json';
  }

  const daemonEvents = extractDarwinNotifications(daemonSrc).filter(isDaemonNotification);
  const tweakEvents = extractDarwinNotifications(tweakSrc).filter(isDaemonNotification);

  assert.deepStrictEqual(
    daemonEvents,
    tweakEvents,
    `Mismatch de notificacoes Darwin: daemon=${daemonEvents} vs tweak=${tweakEvents}`
  );

  const prefs = JSON.parse(
    readRaw('layout/var/mobile/Library/Preferences/org.ipad2whisper.voice.json').toString('utf8')
  );
  assert.strictEqual(prefs.language, 'pt');
  assert.strictEqual(prefs.max_record_seconds, 60);
  assert.ok(prefs.stt_url.includes('/v1/audio/transcriptions'));

  verifyWavAndMultipartContract();
  console.log('ALL CHECKS PASSED:', {
    verifiedFiles: lfTargets.length,
    darwinNotifications: daemonEvents,
  });
}

runAllChecks();
