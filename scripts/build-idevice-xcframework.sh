#!/usr/bin/env bash
# Builds idevice.xcframework (jkcoxson/idevice FFI, MIT) for the on-device
# "this iPhone" mode: LoopbackDeviceSession talks to the phone's own CoreDevice
# services over a loopback VPN to launch WDA, list apps and take screenshots.
#
# The Swift code is behind `#if canImport(idevice)`, so a build that does not link
# this framework still compiles but ships without the feature (every CI IPA before
# this script existed). The pin and the feature list match the library that ran on
# the iPhone on 2026-11-18 (/var/tmp/isycode-xtool-release, "Captura por túnel
# correcta"). Change them together, and only after testing on a device.
set -euo pipefail

readonly IDEVICE_REPOSITORY="https://github.com/jkcoxson/idevice.git"
readonly IDEVICE_COMMIT="89702099f4d7552f704f93b4526756abda319ceb"
readonly IDEVICE_FEATURES="ring,obfuscate,core_device,core_device_proxy,rsd,remote_pairing,tunnel_tcp_stack,tcp,dvt,installation_proxy,mobile_image_mounter,cryptexd,tss,heartbeat"
readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly BUILD_ROOT="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/isycode-idevice"
readonly OUTPUT_DIR="${ROOT_DIR}/.build/idevice"
readonly DEVICE_TARGET="aarch64-apple-ios"
readonly SIM_TARGET="aarch64-apple-ios-sim"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "This framework must be built by macOS/Xcode; no local fallback is supported." >&2
  exit 2
fi
command -v xcrun >/dev/null || { echo "Xcode Command Line Tools are required" >&2; exit 2; }
command -v rustup >/dev/null || { echo "rustup is required (https://rustup.rs)" >&2; exit 2; }

rustup target add "${DEVICE_TARGET}" "${SIM_TARGET}"

rm -rf "${BUILD_ROOT}"
git clone --filter=blob:none --no-checkout "${IDEVICE_REPOSITORY}" "${BUILD_ROOT}"
git -C "${BUILD_ROOT}" checkout --detach "${IDEVICE_COMMIT}"
actual="$(git -C "${BUILD_ROOT}" rev-parse HEAD)"
[[ "${actual}" == "${IDEVICE_COMMIT}" ]] || { echo "Unexpected idevice revision: ${actual}" >&2; exit 1; }

cd "${BUILD_ROOT}"
export IPHONEOS_DEPLOYMENT_TARGET=16.4
# idevice's release profile enables LTO, which embeds ~140 MB of LLVM bitcode in
# the static library. Without it the app behaves the same and links much faster.
# Do not `strip -S` the result: it corrupts aws-lc/ring assembly objects.
export CARGO_PROFILE_RELEASE_LTO=false
export RUSTFLAGS="-C embed-bitcode=no"

build_target() {
  local target="$1" sdk="$2"
  BINDGEN_EXTRA_CLANG_ARGS="--sysroot=$(xcrun --sdk "${sdk}" --show-sdk-path)" \
    cargo build --release --locked -p idevice-ffi --target "${target}" \
      --no-default-features --features "${IDEVICE_FEATURES}"
  test -f "target/${target}/release/libidevice_ffi.a"
}
build_target "${DEVICE_TARGET}" iphoneos
build_target "${SIM_TARGET}" iphonesimulator

# build.rs writes ffi/idevice.h (cbindgen + plist.h). The modulemap makes it
# importable from Swift as `import idevice`.
headers="${BUILD_ROOT}/xcf-headers"
mkdir -p "${headers}"
cp ffi/idevice.h ffi/plist.h "${headers}/"
cat > "${headers}/module.modulemap" <<'EOF'
module idevice [system] {
  header "idevice.h"
  export *
}
EOF

mkdir -p "${OUTPUT_DIR}"
rm -rf "${OUTPUT_DIR}/idevice.xcframework"
xcodebuild -create-xcframework \
  -library "target/${DEVICE_TARGET}/release/libidevice_ffi.a" -headers "${headers}" \
  -library "target/${SIM_TARGET}/release/libidevice_ffi.a" -headers "${headers}" \
  -output "${OUTPUT_DIR}/idevice.xcframework"
printf '%s\n' "${actual}" > "${OUTPUT_DIR}/SOURCE_COMMIT"
test -d "${OUTPUT_DIR}/idevice.xcframework"
