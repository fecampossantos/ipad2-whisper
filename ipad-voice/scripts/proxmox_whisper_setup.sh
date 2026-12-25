#!/usr/bin/env bash
set -euo pipefail

MODEL="${WHISPER_MODEL:-Systran/faster-whisper-base}"
PORT="${WHISPER_PORT:-8000}"
CONTAINER_NAME="ipad-whisper-stt"

echo "[1/3] Starting Speaches (faster-whisper CPU) container on port ${PORT}..."
if ! command -v docker >/dev/null 2>&1; then
  echo "Docker not found. Please install Docker on this Linux host/VM first (apt-get install -y docker.io)."
  exit 1
fi

docker rm -f "${CONTAINER_NAME}" >/dev/null 2>&1 || true

docker run -d \
  --name "${CONTAINER_NAME}" \
  --restart unless-stopped \
  -p "${PORT}:8000" \
  -v ipad_whisper_cache:/home/ubuntu/.cache/huggingface \
  -e WHISPER__INFERENCE_DEVICE=cpu \
  -e WHISPER__COMPUTE_TYPE=int8 \
  ghcr.io/speaches-ai/speaches:latest-cpu

echo "[2/3] Waiting for API to become ready..."
for _ in $(seq 1 30); do
  if curl -fsS "http://127.0.0.1:${PORT}/health" >/dev/null 2>&1; then
    break
  fi
  sleep 2
done

echo "[3/3] Pre-downloading model ${MODEL}..."
curl -fsS -X POST "http://127.0.0.1:${PORT}/v1/models/${MODEL}" >/dev/null 2>&1 || true

LOCAL_IP=$(hostname -I | awk '{print $1}')
echo ""
echo "Ready! STT endpoint active at:"
echo "  http://${LOCAL_IP}:${PORT}/v1/audio/transcriptions"
echo "Set this URL in /var/mobile/Library/Preferences/org.ipad2whisper.voice.json on your iPad."
