#!/bin/bash
# Local Developer ID sandbox candidate only; this is not a Store distribution signature.
set -euo pipefail
travel_project_dir="$(cd "$(dirname "$0")/.." && pwd)"
cd "$travel_project_dir"
travel_signing_identity="${TRAVEL_STORE_LOCAL_SIGNING_IDENTITY:-}"
if [[ -z "$travel_signing_identity" || "$travel_signing_identity" == '-' ]]; then
  printf '请设置 TRAVEL_STORE_LOCAL_SIGNING_IDENTITY 为本机 Developer ID Application 身份。\n' >&2
  printf '沙盒候选包需要真实身份、安全时间戳及 hardened runtime 验证；此脚本不生成商店分发签名。\n' >&2
  exit 1
fi
travel_app_entitlements="${TRAVEL_STORE_APP_ENTITLEMENTS:-$travel_project_dir/packaging/store-app.entitlements}"
travel_app_entitlements="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve(strict=True))' "$travel_app_entitlements")"
travel_output_dir="$travel_project_dir/outputs/app-store"
mkdir -p "$travel_output_dir"
travel_staging_dir="$(mktemp -d "$travel_output_dir/.build.XXXXXX")"
trap 'rm -rf "$travel_staging_dir"' EXIT

# The native ImageCaptureCore importer is part of the Swift executable.
swift build --configuration release --product TravelMediaManager
travel_binary_dir="$(swift build --configuration release --show-bin-path)"
travel_app="$travel_staging_dir/旅行素材管家.app"
mkdir -p "$travel_app/Contents/MacOS" "$travel_app/Contents/Resources/Licenses"
cp "$travel_binary_dir/TravelMediaManager" "$travel_app/Contents/MacOS/TravelMediaManager"
cp "$travel_project_dir/packaging/Info.plist" "$travel_app/Contents/Info.plist"
cp "$travel_project_dir/packaging/PrivacyInfo.xcprivacy" "$travel_app/Contents/Resources/PrivacyInfo.xcprivacy"
cp "$travel_app_entitlements" "$travel_app/Contents/Resources/StoreBuildEntitlements.plist"
cp "$travel_project_dir/Sources/TravelArchiveCore/Resources/offline-cities.txt" "$travel_app/Contents/Resources/offline-cities.txt"
if [[ -f "$travel_project_dir/packaging/AppIcon.icns" ]]; then
  cp "$travel_project_dir/packaging/AppIcon.icns" "$travel_app/Contents/Resources/AppIcon.icns"
fi
for travel_license in LICENSE NOTICE THIRD_PARTY_NOTICES.md; do
  cp "$travel_project_dir/$travel_license" "$travel_app/Contents/Resources/Licenses/$travel_license"
done

# Only the native main executable is bundled. System frameworks stay in macOS.
codesign --force --sign "$travel_signing_identity" --options runtime --timestamp \
  --entitlements "$travel_app_entitlements" "$travel_app"
python3 scripts/verify-store-app.py "$travel_app" --entitlements "$travel_app_entitlements"

travel_final_app="$travel_output_dir/旅行素材管家.app"
travel_previous_dir=""
if [[ -e "$travel_final_app" || -L "$travel_final_app" ]]; then
  travel_previous_dir="$(mktemp -d "$travel_output_dir/previous-build.XXXXXX")"
  mv "$travel_final_app" "$travel_previous_dir/旅行素材管家.app"
fi
if ! mv "$travel_app" "$travel_final_app"; then
  if [[ -n "$travel_previous_dir" ]]; then
    mv "$travel_previous_dir/旅行素材管家.app" "$travel_final_app"
  fi
  exit 1
fi
printf '本地商店沙盒候选包已生成：%s\n' "$travel_final_app"
printf '签名用途：Developer ID 本机沙盒验收（非 Mac App Store 分发签名）。\n'
printf '尚未完成商店分发签名、App Store 上传或审核。\n'
