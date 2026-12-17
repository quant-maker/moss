set -euo pipefail
ROOT="$(git rev-parse --show-toplevel)"
TAG='3.6.2'
SHA='7e3c6fb5225d3ccf22807ee641332669df34650d'
SRC="$ROOT/android/mnn-src"
LIB="$ROOT/android/mnn-android"
ZIP="$ROOT/android/mnn-runtime.zip"
HEADERS="$ROOT/android/mnn-headers.zip"

needed=0
for file in transformers/llm/engine/include/llm/llm.hpp include/MNN/expr/Expr.hpp LICENSE.txt; do
  [ -f "$SRC/$file" ] || needed=1
done

if [ "$needed" -eq 1 ]; then
  # CI hit TLS errors in git clone: fetch an immutable tag archive instead.
  curl --fail --location --retry 3 --retry-delay 3 --connect-timeout 20 --max-time 240 \
    "https://github.com/alibaba/MNN/archive/refs/tags/${TAG}.zip" --output "$HEADERS"
  unzip -q -t "$HEADERS"
  prefix="$(unzip -Z1 "$HEADERS" | head -n 1)"
  if [ "$prefix" != "MNN-${TAG}/" ]; then
    echo "Unexpected MNN source archive root: $prefix" >&2
    exit 1
  fi
  if [ -f "$SRC/.mnn-revision" ] && [ "$(cat "$SRC/.mnn-revision")" != "$SHA" ]; then
    echo "Pinned source is from another revision" >&2
    exit 1
  fi
  mkdir -p "$SRC"
  unzip -q -o "$HEADERS" "${prefix}*" -d "$SRC"
  cp -R "$SRC/MNN-${TAG}/." "$SRC/"
  printf '%s\n' "$SHA" > "$SRC/.mnn-revision"
fi

if [ -f "$SRC/.mnn-revision" ]; then
  actual="$(cat "$SRC/.mnn-revision")"
else
  actual="$(git -C "$SRC" rev-parse HEAD)"
fi
if [ "$actual" != "$SHA" ]; then
  echo "MNN source and runtime are out of sync: $actual" >&2
  exit 1
fi

if [ ! -f "$ZIP" ]; then
  curl --fail --location --retry 3 --connect-timeout 20 --max-time 240 \
    'https://github.com/alibaba/MNN/releases/download/3.6.2/mnn_3.6.2_android_armv7_armv8_cpu_opencl_vulkan.zip' \
    --output "$ZIP"
fi

mkdir -p "$LIB/arm64-v8a"
unzip -q -j -o "$ZIP" 'mnn_3.6.2_android_armv7_armv8_cpu_opencl_vulkan/arm64-v8a/*.so' \
  -d "$LIB/arm64-v8a"

for file in \
  'transformers/llm/engine/include/llm/llm.hpp' \
  'include/MNN/expr/Expr.hpp' \
  'LICENSE.txt'; do
  if [ ! -f "$SRC/$file" ]; then
    echo "Missing pinned MNN header/license: $file" >&2
    exit 1
  fi
done
for file in libMNN.so libllm.so libc++_shared.so; do
  if [ ! -f "$LIB/arm64-v8a/$file" ]; then
    echo "Missing native dependency: $file" >&2
    exit 1
  fi
done

mkdir -p "$ROOT/assets/vendor/mnn"
cp "$SRC/LICENSE.txt" "$ROOT/assets/vendor/mnn/LICENSE.txt"

echo "MNN native dependencies ready: $actual"
