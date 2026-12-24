import io
import json
import struct
import unittest
import wave


def build_pcm16_mono_wav(duration_ms=200, sample_rate=16000):
    """Build a valid 16 kHz, 16-bit mono PCM WAV payload in memory."""
    num_samples = int(sample_rate * (duration_ms / 1000.0))
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(struct.pack("<" + ("h" * num_samples), *([0] * num_samples)))
    return buf.getvalue()


def build_multipart_body(boundary, wav_bytes, model, language):
    """Build the exact multipart/form-data payload sent by ipadvoiced."""
    crlf = b"\r\n"
    parts = [
        b"--" + boundary + crlf
        + b'Content-Disposition: form-data; name="model"' + crlf + crlf
        + model.encode("utf-8") + crlf,
        b"--" + boundary + crlf
        + b'Content-Disposition: form-data; name="language"' + crlf + crlf
        + language.encode("utf-8") + crlf,
        b"--" + boundary + crlf
        + b'Content-Disposition: form-data; name="response_format"' + crlf + crlf
        + b"json" + crlf,
        b"--" + boundary + crlf
        + b'Content-Disposition: form-data; name="file"; filename="voice.wav"' + crlf
        + b"Content-Type: audio/wav" + crlf + crlf
        + wav_bytes + crlf,
        b"--" + boundary + b"--" + crlf,
    ]
    return b"".join(parts)


class SttContractTests(unittest.TestCase):
    def test_wav_header_matches_16khz_mono_16bit(self):
        raw = build_pcm16_mono_wav(250, 16000)
        self.assertTrue(raw.startswith(b"RIFF"))
        with wave.open(io.BytesIO(raw), "rb") as wf:
            self.assertEqual(wf.getnchannels(), 1)
            self.assertEqual(wf.getsampwidth(), 2)
            self.assertEqual(wf.getframerate(), 16000)
            self.assertEqual(wf.getnframes(), 4000)

    def test_multipart_payload_contains_openai_whisper_fields(self):
        wav_bytes = build_pcm16_mono_wav(100, 16000)
        body = build_multipart_body(
            b"iPadVoiceBoundary",
            wav_bytes,
            "Systran/faster-whisper-base",
            "pt",
        )
        self.assertIn(b'name="model"\r\n\r\nSystran/faster-whisper-base\r\n', body)
        self.assertIn(b'name="language"\r\n\r\npt\r\n', body)
        self.assertIn(b'name="response_format"\r\n\r\njson\r\n', body)
        self.assertIn(b'filename="voice.wav"\r\nContent-Type: audio/wav\r\n\r\nRIFF', body)
        self.assertTrue(body.endswith(b"--iPadVoiceBoundary--\r\n"))

    def test_whisper_json_response_parsing(self):
        sample_resp = json.dumps({"text": " Olá mundo em português "})
        parsed = json.loads(sample_resp)
        self.assertEqual(parsed["text"].strip(), "Olá mundo em português")


if __name__ == "__main__":
    unittest.main()
