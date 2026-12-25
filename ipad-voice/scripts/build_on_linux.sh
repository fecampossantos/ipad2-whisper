#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
export THEOS="${THEOS:-$HOME/theos}"

echo "[1/5] Checking base Linux packages..."
if command -v apt-get >/dev/null 2>&1; then
  SUDO=""
  if [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
    SUDO="sudo"
  fi
  $SUDO apt-get update -y
  $SUDO apt-get install -y build-essential curl git fakeroot dpkg xz-utils perl unzip ca-certificates
fi

echo "[2/5] Setting up Theos in ${THEOS}..."
if [ ! -d "${THEOS}/makefiles" ]; then
  git clone --recursive https://github.com/theos/theos.git "${THEOS}"
fi

if grep -q 'FAKEROOT.*-r' "${THEOS}/makefiles/package/deb.mk" 2>/dev/null && command -v fakeroot-tcp >/dev/null 2>&1; then
  sed -i 's/\$(FAKEROOT) -r/fakeroot-tcp/g' "${THEOS}/makefiles/package/deb.mk" || true
fi

echo "[3/5] Checking Clang toolchain with armv7 (32-bit) support..."
if [ ! -x "${THEOS}/toolchain/linux/iphone/bin/clang" ]; then
  TMP_TC="$(mktemp -d)"
  curl -fL "https://github.com/sbingner/llvm-project/releases/download/v10.0.0-1/linux-ios-arm64e-clang-toolchain.tar.lzma" \
    -o "${TMP_TC}/toolchain.tar.lzma"
  tar --lzma -xf "${TMP_TC}/toolchain.tar.lzma" -C "${TMP_TC}"
  mkdir -p "${THEOS}/toolchain/linux/iphone"
  cp -a "${TMP_TC}"/ios-arm64e-clang-toolchain/* "${THEOS}/toolchain/linux/iphone/"
  rm -rf "${TMP_TC}"
fi

# Ensure libtinfo.so.5 is available for Clang 10 on modern Debian/Ubuntu (24.04+)
if ! "${THEOS}/toolchain/linux/iphone/bin/clang" --version >/dev/null 2>&1; then
  if [ ! -e "${THEOS}/toolchain/linux/iphone/lib/libtinfo.so.5" ]; then
    TMP_DEB="$(mktemp -d)"
    curl -fsSL "http://archive.ubuntu.com/ubuntu/pool/universe/n/ncurses/libtinfo5_6.3-2ubuntu0.1_amd64.deb" -o "${TMP_DEB}/libtinfo5.deb" || \
      curl -fsSL "http://archive.ubuntu.com/ubuntu/pool/universe/n/ncurses/libtinfo5_6.3-2_amd64.deb" -o "${TMP_DEB}/libtinfo5.deb"
    dpkg-deb -x "${TMP_DEB}/libtinfo5.deb" "${TMP_DEB}/out"
    cp -a "${TMP_DEB}"/out/lib/x86_64-linux-gnu/libtinfo.so.5* "${THEOS}/toolchain/linux/iphone/lib/"
    rm -rf "${TMP_DEB}"
  fi
fi
export LD_LIBRARY_PATH="${THEOS}/toolchain/linux/iphone/lib:${LD_LIBRARY_PATH:-}"

# Ensure ldid works on modern distros without OpenSSL 1.1 (libcrypto.so.1.1)
if ! "${THEOS}/toolchain/linux/iphone/bin/ldid" >/dev/null 2>&1 && ! command -v ldid >/dev/null 2>&1; then
  echo "Downloading prebuilt ldid..."
  curl -fL "https://github.com/ProcursusTeam/ldid/releases/latest/download/ldid_linux_x86_64" \
    -o "${THEOS}/toolchain/linux/iphone/bin/ldid"
  chmod +x "${THEOS}/toolchain/linux/iphone/bin/ldid"
fi

echo "[4/5] Checking iPhoneOS9.3.sdk..."
if [ ! -d "${THEOS}/sdks/iPhoneOS9.3.sdk" ]; then
  TMP_SDK="$(mktemp -d)"
  git clone --depth 1 --filter=blob:none --sparse https://github.com/theos/sdks.git "${TMP_SDK}/sdks"
  (cd "${TMP_SDK}/sdks" && git sparse-checkout set iPhoneOS9.3.sdk)
  mkdir -p "${THEOS}/sdks"
  mv "${TMP_SDK}/sdks/iPhoneOS9.3.sdk" "${THEOS}/sdks/"
  rm -rf "${TMP_SDK}"
fi

# Work around broken liblaunch.dylib re-export in theos/sdks iPhoneOS9.3.sdk
if [ -f "${THEOS}/sdks/iPhoneOS9.3.sdk/usr/lib/libSystem.B.tbd" ]; then
  sed -i 's|/usr/lib/system/liblaunch\.dylib, ||g' "${THEOS}/sdks/iPhoneOS9.3.sdk/usr/lib/libSystem.B.tbd"
fi

echo "[5/5] Building org.ipad2whisper.voice (armv7 / iOS 9.3.5)..."
cd "${PROJECT_DIR}"
chmod 0755 layout/DEBIAN/postinst layout/DEBIAN/prerm
make clean
make package FINALPACKAGE=1

DEB_FILE="$(ls -t "${PROJECT_DIR}"/packages/*.deb | head -n 1)"
echo ""
echo "============================================================"
echo "Build completed successfully!"
echo "Generated package: ${DEB_FILE}"
echo ""
echo "To install on the iPad (<IPAD_IP>):"
echo "  scp -O -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa \"${DEB_FILE}\" root@<IPAD_IP>:/tmp/ipadvoice.deb"
echo "  ssh -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa root@<IPAD_IP> \"dpkg -i /tmp/ipadvoice.deb && killall -9 SpringBoard\""
echo "============================================================"
