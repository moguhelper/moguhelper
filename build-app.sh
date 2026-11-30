#!/bin/zsh
# 打包 MoguHelper.app（只有公开版一种：开源数据包 + 自己采集的）。
#   ./build-app.sh test     测试版：单独的程序标识和数据目录（MoguHelper-test）→ build/test/MoguHelper.app（默认）
#   ./build-app.sh dist     发布版 → dist/MoguHelper.app 和 dist/MoguHelper.zip
set -e
cd "$(dirname "$0")"
MODE="${1:-test}"
case "$MODE" in
  dist)     FINAL=dist/MoguHelper.app; ID=app.moguhelper ;;
  test)     FINAL=build/test/MoguHelper.app; ID=app.moguhelper.test ;;
  *) echo "用法: $0 [test|dist]"; exit 1 ;;
esac
# 开源识别的运行库和模型（不进仓库，没有就下载，sha256 核对）
./tools/get-ocr.sh
swift build -c release --product ChatTranslator
swift build -c release --product ocr-helper
# 先在旁边打包、签好名再换进去：旧版还在运行时直接改它的文件，系统会当成没授权的新程序，弹“想要录制屏幕”
APP=build/.stage/MoguHelper.app
rm -rf build/.stage
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/OCRModels" "$APP/Contents/Frameworks" "$(dirname "$FINAL")"
cp .build/release/ChatTranslator "$APP/Contents/MacOS/ChatTranslator"
cp .build/release/ocr-helper "$APP/Contents/MacOS/ocr-helper"
# 开源识别：ONNX Runtime（MIT）放 Frameworks；PP-OCRv5 模型（Apache 2.0）和各自的许可放 Resources/OCRModels
cp .vendor/onnxruntime/lib/libonnxruntime.1.dylib "$APP/Contents/Frameworks/"
for f in det.onnx rec.onnx LICENSE-Apache-2.0.txt; do cp ".vendor/ocr-models/$f" "$APP/Contents/Resources/OCRModels/$f"; done
cp .vendor/onnxruntime/LICENSE.txt "$APP/Contents/Resources/OCRModels/onnxruntime-LICENSE.txt"
cp .vendor/onnxruntime/ThirdPartyNotices.txt "$APP/Contents/Resources/OCRModels/onnxruntime-ThirdPartyNotices.txt"
# 开发时用的库路径（本机文件夹）不带进 app
install_name_tool -delete_rpath "$(pwd)/.vendor/onnxruntime/lib" "$APP/Contents/MacOS/ocr-helper" 2>/dev/null || true
# 发给别人的：去掉调试信息（里面有本机文件夹路径）
if [ "$MODE" = dist ]; then strip -S -x "$APP/Contents/MacOS/ChatTranslator" "$APP/Contents/MacOS/ocr-helper" 2>/dev/null; fi
for f in Glossary Slang QuestNames QuestTips Glyphs; do cp Sources/TranslatorCore/$f.json "$APP/Contents/Resources/$f.json"; done
# 随程序附带的攻略资料（CC BY 4.0，署名见 Packs/资料来源与署名.md）
for f in QuestCards.json ItemNames.json Monsters.json GuideMaps.mogu 资料来源与署名.md; do cp "Packs/$f" "$APP/Contents/Resources/$f"; done
# 程序图标（由 tools/make_icon.swift 生成）
cp Assets/Mushroom.png "$APP/Contents/Resources/Mushroom.png"
cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleName</key><string>MoguHelper</string>
  <key>CFBundleDisplayName</key><string>MoguHelper</string>
  <key>CFBundleExecutable</key><string>ChatTranslator</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.3</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>UTExportedTypeDeclarations</key><array><dict>
    <key>UTTypeIdentifier</key><string>app.moguhelper.pack</string>
    <key>UTTypeDescription</key><string>MoguHelper 资料</string>
    <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>mogu</string></array></dict>
  </dict></array>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>MoguHelper 资料</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Owner</string>
    <key>LSItemContentTypes</key><array><string>app.moguhelper.pack</string></array>
  </dict></array>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# 没有证书就用临时签名（每次重新打包要重新授权屏幕录制）；有开发者证书：SIGN_ID="Developer ID Application: …" ./build-app.sh
# 本机固定证书放在 signing/sign.sh（不进仓库）：里面设 SIGN_ID，需要时解锁钥匙串
[ -f signing/sign.sh ] && source signing/sign.sh
KCARG=("${KCARG[@]}")
SIGN="${SIGN_ID:--}"
codesign --force "${KCARG[@]}" --sign "$SIGN" "$APP/Contents/Frameworks/libonnxruntime.1.dylib"
codesign --force "${KCARG[@]}" --sign "$SIGN" --identifier $ID.ocr-helper "$APP/Contents/MacOS/ocr-helper"
codesign --force "${KCARG[@]}" --sign "$SIGN" --identifier $ID "$APP"
codesign --verify --strict "$APP"
# 资料文件必须和仓库里的一模一样，不能多出别的
{
  for f in "$APP"/Contents/Resources/*; do
    n=$(basename "$f")
    case "$n" in
      Mushroom.png|AppIcon.icns) cmp -s "$f" "Assets/$n" || { echo "❌ $n 不对"; exit 1; } ;;
      QuestCards.json|ItemNames.json|Monsters.json|GuideMaps.mogu|资料来源与署名.md)
        cmp -s "$f" "Packs/$n" || { echo "❌ $n 不是仓库里的"; exit 1; } ;;
      Glossary.json|Slang.json|QuestNames.json|QuestTips.json|Glyphs.json)
        cmp -s "$f" "Sources/TranslatorCore/$n" || { echo "❌ $n 不是仓库里的"; exit 1; } ;;
      OCRModels) ;;
      *) echo "❌ 公开版里不该有 $n"; exit 1 ;;
    esac
  done
  for f in "$APP"/Contents/Resources/OCRModels/*; do
    n=$(basename "$f")
    case "$n" in
      det.onnx|rec.onnx|LICENSE-Apache-2.0.txt) cmp -s "$f" ".vendor/ocr-models/$n" || { echo "❌ $n 不对"; exit 1; } ;;
      onnxruntime-LICENSE.txt) cmp -s "$f" .vendor/onnxruntime/LICENSE.txt || { echo "❌ $n 不对"; exit 1; } ;;
      onnxruntime-ThirdPartyNotices.txt) cmp -s "$f" .vendor/onnxruntime/ThirdPartyNotices.txt || { echo "❌ $n 不对"; exit 1; } ;;
      *) echo "❌ 公开版里不该有 OCRModels/$n"; exit 1 ;;
    esac
  done
  [ "$(ls "$APP/Contents/Frameworks")" = "libonnxruntime.1.dylib" ] || { echo "❌ Frameworks 里只能有 libonnxruntime"; exit 1; }
  otool -l "$APP/Contents/MacOS/ocr-helper" | grep -q "$(pwd)" && { echo "❌ ocr-helper 里还有本机路径"; exit 1; }
}
rm -rf "$FINAL"; mv "$APP" "$FINAL"; rm -rf build/.stage
touch "$FINAL"   # 让访达刷新图标
if [ "$MODE" = dist ]; then rm -f dist/MoguHelper.zip; ditto -c -k --norsrc --noextattr --noacl --keepParent "$FINAL" dist/MoguHelper.zip; fi
echo "已生成（$MODE）：$(pwd)/$FINAL"
