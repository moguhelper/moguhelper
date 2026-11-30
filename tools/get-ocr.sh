#!/bin/zsh
# 下载开源文字识别用的两样东西到 .vendor/（不进仓库，打包时复制进 app）：
#   ONNX Runtime 1.32.0（微软，MIT）：从 NuGet 官方包 Microsoft.ML.OnnxRuntime 取 macOS arm64 的 libonnxruntime 和 C 头文件
#   PP-OCRv5 检测 + 英文识别模型（PaddleOCR，Apache 2.0；RapidOCR 转成的 ONNX 版，Apache 2.0）
# 每个文件都核对 sha256，对不上就停下。
set -e
cd "$(dirname "$0")/.."
V=.vendor
ORT=$V/onnxruntime; MOD=$V/ocr-models
mkdir -p "$ORT/lib" "$ORT/include" "$MOD" "$V/tmp"
check() { echo "$2  $1" | shasum -a 256 -c --status || { echo "❌ $1 校验不对"; exit 1; }; }
if [ ! -f "$ORT/lib/libonnxruntime.1.dylib" ]; then
  P=$V/tmp/ort.nupkg
  [ -f "$P" ] || curl -fL -o "$P" https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/1.32.0/microsoft.ml.onnxruntime.1.32.0.nupkg
  check "$P" a9150bc2992cbbb6722070da9910e1ffa989a8bfc67bdd5bb8e745ca755641db
  rm -rf "$V/tmp/ort"; mkdir -p "$V/tmp/ort"; (cd "$V/tmp/ort" && unzip -q ../ort.nupkg)
  cp "$V/tmp/ort/runtimes/osx-arm64/native/libonnxruntime.dylib" "$ORT/lib/libonnxruntime.1.dylib"
  ln -sf libonnxruntime.1.dylib "$ORT/lib/libonnxruntime.dylib"
  cp "$V/tmp/ort/build/native/include/"*.h "$ORT/include/"
  cp "$V/tmp/ort/LICENSE" "$ORT/LICENSE.txt"; cp "$V/tmp/ort/ThirdPartyNotices.txt" "$ORT/ThirdPartyNotices.txt"
  rm -rf "$V/tmp/ort" "$P"
fi
B=https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/master
get() { [ -f "$MOD/$2" ] || curl -fL -o "$MOD/$2" "$B/$1"; check "$MOD/$2" "$3"; }
get onnx/PP-OCRv5/det/ch_PP-OCRv5_det_mobile.onnx det.onnx 4d97c44a20d30a81aad087d6a396b08f786c4635742afc391f6621f5c6ae78ae
get onnx/PP-OCRv5/rec/en_PP-OCRv5_rec_mobile.onnx rec.onnx c3461add59bb4323ecba96a492ab75e06dda42467c9e3d0c18db5d1d21924be8
[ -f "$MOD/LICENSE-Apache-2.0.txt" ] || curl -fsL -o "$MOD/LICENSE-Apache-2.0.txt" https://www.apache.org/licenses/LICENSE-2.0.txt
echo "✓ 识别引擎和模型在 $V/"
