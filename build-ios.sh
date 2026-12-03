#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
command -v xcodebuild >/dev/null || { echo '需要 macOS 与 Xcode；签名软件不能替代编译器。'; exit 1; }
command -v xcodegen >/dev/null || { echo '请先安装 XcodeGen 2.43.0 或兼容版本。'; exit 1; }
python3 prepare_pdf_engine.py
node --test Tests/*.test.mjs
python3 bundle.py
xcodegen generate
xcodebuild -resolvePackageDependencies -project NoteLab.xcodeproj -scheme NoteLab
SIMULATOR_ID="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; d=json.load(sys.stdin); devices=[x for values in d["devices"].values() for x in values if "iPad" in x["name"]]; print(devices[0]["udid"] if devices else "")')"
test -n "$SIMULATOR_ID" || { echo '没有可用 iPad 模拟器，请安装 iOS Simulator runtime。'; exit 1; }
xcodebuild -project NoteLab.xcodeproj -scheme NoteLab -sdk iphonesimulator -destination "platform=iOS Simulator,id=$SIMULATOR_ID" -derivedDataPath build -resultBundlePath build/NativeTests.xcresult CODE_SIGNING_ALLOWED=NO -parallel-testing-enabled NO test
xcodebuild -project NoteLab.xcodeproj -scheme NoteLab -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
# Test devices may be shut down by Xcode after XCTest. Copy the generated
# samples from their data directories; packaging does not require booting iOS.
SIMULATOR_DATA="$HOME/Library/Developer/CoreSimulator/Devices/$SIMULATOR_ID/data/Containers/Data/Application"
for QA_CANDIDATE in "$SIMULATOR_DATA"/*/Documents/ExportQA; do
  if test -d "$QA_CANDIDATE"; then
    cp -R "$QA_CANDIDATE" build/native-export-qa
    break
  fi
done
mkdir -p build/ipa/Payload
cp -R build/Build/Products/Release-iphoneos/NoteLab.app build/ipa/Payload/
cd build/ipa
zip -qry ../NoteLab-unsigned.ipa Payload
echo '已生成 build/NoteLab-unsigned.ipa；需要你的工具重新签名后安装。'

