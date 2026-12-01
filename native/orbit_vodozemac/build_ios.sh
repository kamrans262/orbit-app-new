#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT/native/orbit_vodozemac"
[[ "$(uname)" == "Darwin" ]] || { echo "iOS builds require macOS"; exit 2; }
command -v cargo >/dev/null || { echo "Install Rust/cargo first"; exit 2; }
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
# The native Cargo.lock is generated only once on the first checked build;
# include it in the security review before enabling production messaging.
if [[ ! -f Cargo.lock ]]; then cargo generate-lockfile; fi
cargo test --locked
for target in aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do
  cargo build --target "$target" --release --locked
done
OUT="$ROOT/ios/Runner/NativeCrypto"
mkdir -p "$OUT"
cp target/aarch64-apple-ios/release/liborbit_vodozemac.a \
  "$OUT/liborbit_vodozemac_device.a"
lipo -create \
  target/aarch64-apple-ios-sim/release/liborbit_vodozemac.a \
  target/x86_64-apple-ios/release/liborbit_vodozemac.a \
  -output "$OUT/liborbit_vodozemac_sim.a"
cat > "$ROOT/ios/Flutter/OrbitVodozemac.xcconfig" <<'CFG'
OTHER_LDFLAGS[sdk=iphoneos*] = $(inherited) -Wl,-u,_orbit_vodozemac_call -Wl,-u,_orbit_vodozemac_free -Wl,-export_dynamic -Wl,-force_load,$(PROJECT_DIR)/Runner/NativeCrypto/liborbit_vodozemac_device.a
OTHER_LDFLAGS[sdk=iphonesimulator*] = $(inherited) -Wl,-u,_orbit_vodozemac_call -Wl,-u,_orbit_vodozemac_free -Wl,-export_dynamic -Wl,-force_load,$(PROJECT_DIR)/Runner/NativeCrypto/liborbit_vodozemac_sim.a
ENABLE_DEBUG_DYLIB = NO
CFG
echo "Built iOS static core. Check symbols and sign your normal iOS app bundle."
echo "Native online messaging is enabled by default; independent certification remains pending."
