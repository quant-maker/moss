set -euo pipefail
ROOT="$(git rev-parse --show-toplevel)"
TAG='3.6.2'
SHA='7e3c6fb5225d3ccf22807ee641332669df34650d'
SRC="$ROOT/android/mnn-src"
LIB="$ROOT/android/mnn-android"
ZIP="$ROOT/android/mnn-runtime.zip"

if [ ! -d "$SRC/.git" ]; then
  # Fresh cache only; do not discard an unrelated user's directory.
  if [ -e "$SRC" ]; then
    echo "$SRC already exists without .git; refusing to overwrite" >&2
    exit 1
  fi
  git -c http.version=HTTP/1.1 clone --depth 1 --branch "$TAG" --single-branch \
    https://github.com/alibaba/MNN.git "$SRC"
fi

actual="$(git -C "$SRC" rev-parse HEAD)"
if [ "$actual" != "$SHA" ]; then
  echo "MNN headers do not match the runtime: $actual (expected $SHA)" >&2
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
  'LICENSE'; do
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
cp "$SRC/LICENSE" "$ROOT/assets/vendor/mnn/LICENSE"

echo "MNN native dependencies ready: $actual"
