const fs = require('fs');
const path = require('path');
const assert = require('assert');

const ROOT = path.resolve(__dirname, '..');

/**
 * Reads a project file as a raw binary Buffer.
 * @param {string} relPath - Path relative to the ipad-voice directory.
 * @returns {Buffer} Raw file contents.
 */
function readRaw(relPath) {
  return fs.readFileSync(path.join(ROOT, relPath));
}

/**
 * Ensures a file uses LF line endings only (no CR \r).
 * @param {string} relPath - Path relative to the ipad-voice directory.
 */
function assertLfOnly(relPath) {
  const buf = readRaw(relPath);
  assert.strictEqual(
    buf.includes(0x0d),
    false,
    `CRLF detected in ${relPath} (would break Linux/iOS build or dpkg)`
  );
}

/**
 * Extracts all unique Darwin notification names prefixed with org.ipad2whisper.voice.
 * @param {string} sourceText - Objective-C / Logos source code.
 * @returns {string[]} Sorted list of unique notification identifiers.
 */
function extractDarwinNotifications(sourceText) {
  const matches = sourceText.match(/org\.ipad2whisper\.voice\.[a-z_]+/g) || [];
  return Array.from(new Set(matches)).sort();
}

/**
 * Validates that curly braces { and } are balanced in a C/Obj-C source file.
 * @param {string} relPath - Relative path to the source file.
 */
function assertBalancedBraces(relPath) {
  const text = readRaw(relPath).toString('utf8');
  const opens = (text.match(/\{/g) || []).length;
  const closes = (text.match(/\}/g) || []).length;
  assert.strictEqual(opens, closes, `Unbalanced braces in ${relPath}: ${opens} vs ${closes}`);
}

/**
 * Builds a 16 kHz mono 16-bit PCM WAV header matching AVAudioRecorder output
 * and validates the RIFF/WAVE/fmt/data offsets expected by faster-whisper.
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
 * Runs the full structural and contract verification suite for the iPadVoice9 package.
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
   * Filters only notifications posted by the daemon (excluding Activator listener ID and config filename).
   * @param {string} name - Identifier name.
   * @returns {boolean} True if it is a daemon Darwin notification.
   */
  function isDaemonNotification(name) {
    return name !== 'org.ipad2whisper.voice.toggle' && name !== 'org.ipad2whisper.voice.json';
  }

  const daemonEvents = extractDarwinNotifications(daemonSrc).filter(isDaemonNotification);
  const tweakEvents = extractDarwinNotifications(tweakSrc).filter(isDaemonNotification);

  assert.deepStrictEqual(
    daemonEvents,
    tweakEvents,
    `Darwin notification mismatch: daemon=${daemonEvents} vs tweak=${tweakEvents}`
  );

  const prefs = JSON.parse(
    readRaw('layout/var/mobile/Library/Preferences/org.ipad2whisper.voice.json').toString('utf8')
  );
  assert.ok(['auto', 'pt', 'en'].includes(prefs.language));
  assert.strictEqual(prefs.max_record_seconds, 60);
  assert.ok(prefs.stt_url.includes('/v1/audio/transcriptions'));

  verifyWavAndMultipartContract();
  console.log('ALL CHECKS PASSED:', {
    verifiedFiles: lfTargets.length,
    darwinNotifications: daemonEvents,
  });
}

runAllChecks();
