#!/bin/bash
# 建 Mac 的安裝檔 dist/ArthurDrive-App-<版本>.dmg（版本取自 pubspec.yaml，去掉 + 後面的建置編號）：
#   1. flutter build macos --release（Google 桌面用戶端從環境變數帶入，不寫進任何檔案）
#   2. DMG 裡放「阿舍雲端硬碟.app」、「應用程式」捷徑、安裝說明、解除安裝
#
# 環境變數：
#   DESKTOP_CLIENT_ID, DESKTOP_CLIENT_SECRET  Google OAuth「電腦版應用程式」用戶端。沒設時從登入鑰匙圈讀
#                                             （項目名稱 arthur-drive-desktop-client-id、
#                                             arthur-drive-desktop-client-secret，見 README 的建置一節）
#   FLUTTER                                   要用的 flutter 指令（預設 fvm flutter，版本照 .fvmrc）
#   SKIP_LAUNCH_CHECK=1                       不做封裝前的啟動檢查（沒有登入畫面的環境才用）
#   SIGN_IDENTITY                             簽章用的憑證（雜湊或名稱）；沒設就用鑰匙圈裡第一張「Apple Development」
#
# 簽章：Flutter 建出來的是臨時簽章（ad-hoc），每次重建 App 的身分都不同，鑰匙圈會把新版當成
# 另一個 App，每次更新後都跳出「要使用鑰匙圈裡的機密資訊」。改用固定的憑證重簽，身分就固定了
# （第一次換簽章時還會問一次，按「永遠允許」之後就不再問）。找不到憑證時維持臨時簽章並提醒。
# 這不是 Developer ID：別的 Mac 第一次打開一樣要照安裝說明按「仍要打開」。
#
# 從哪裡執行都可以：packaging/macos/build_dmg.sh
#
# .app 的名稱：Xcode 的 PRODUCT_NAME 維持 Arthur Drive（執行檔名用英數，Flutter 的建置流程
# 也照這個名字找產物），放進 DMG 時才把資料夾改名成「阿舍雲端硬碟.app」。Finder、Dock 顯示的
# 是資料夾名稱；選單列顯示的是 Info.plist 的 CFBundleName，兩邊都是「阿舍雲端硬碟」。
set -euo pipefail
# macOS 內建的 bash 3.2 在 UTF-8 語系下，"$VAR" 後面直接接全形字時會解析錯誤，固定用 C。
export LC_ALL=C

APP_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PACKAGING="$APP_ROOT/packaging/macos"
FLUTTER="${FLUTTER:-fvm flutter}"
APP_NAME="阿舍雲端硬碟"
BUILT_APP="$APP_ROOT/build/macos/Build/Products/Release/Arthur Drive.app"
STAGING="$APP_ROOT/build/dmg-staging"
DIST="$PACKAGING/dist"
VERSION="$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' "$APP_ROOT/pubspec.yaml")"
if [ -z "$VERSION" ]; then
  echo "讀不到 pubspec.yaml 的 version"
  exit 1
fi
DMG="$DIST/ArthurDrive-App-${VERSION}.dmg"

# 從鑰匙圈讀（值不印出來）；第一次讀時 macOS 會問要不要讓 security 使用這個項目。
from_keychain() {
  security find-generic-password -a "$USER" -s "$1" -w 2>/dev/null || true
}
if [ -z "${DESKTOP_CLIENT_ID:-}" ]; then
  DESKTOP_CLIENT_ID="$(from_keychain arthur-drive-desktop-client-id)"
fi
if [ -z "${DESKTOP_CLIENT_SECRET:-}" ]; then
  DESKTOP_CLIENT_SECRET="$(from_keychain arthur-drive-desktop-client-secret)"
fi
if [ -z "${DESKTOP_CLIENT_ID:-}" ] || [ -z "${DESKTOP_CLIENT_SECRET:-}" ]; then
  echo "找不到 Google OAuth「電腦版應用程式」用戶端：設定 DESKTOP_CLIENT_ID 與 DESKTOP_CLIENT_SECRET，"
  echo "或存進登入鑰匙圈（arthur-drive-desktop-client-id、arthur-drive-desktop-client-secret）。"
  exit 1
fi

cd "$APP_ROOT"
# 先清掉舊的 .app，免得建置失敗時拿到上一次的產物去封裝。
rm -rf "$BUILT_APP"
$FLUTTER build macos --release \
  "--dart-define=DESKTOP_CLIENT_ID=$DESKTOP_CLIENT_ID" \
  "--dart-define=DESKTOP_CLIENT_SECRET=$DESKTOP_CLIENT_SECRET"
if [ ! -d "$BUILT_APP" ]; then
  echo "找不到建好的 App：$BUILT_APP"
  exit 1
fi

echo "==> 準備 DMG 的內容"
rm -rf "$STAGING"
mkdir -p "$STAGING" "$DIST"
# ditto 會保留簽章、權限與延伸屬性，改名不影響簽章（簽章不含 .app 資料夾的名稱）。
ditto "$BUILT_APP" "$STAGING/$APP_NAME.app"

IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/"Apple Development:/{print $2; exit}')}"
if [ -n "$IDENTITY" ]; then
  echo "==> 用固定憑證重簽"
  # 先簽裡面的框架與函式庫（不帶 entitlements），最後簽 App 本身（帶沙盒等 entitlements）。
  find "$STAGING/$APP_NAME.app/Contents/Frameworks" -depth \( -name '*.framework' -o -name '*.dylib' \) -print0 \
    | xargs -0 -I{} codesign --force --sign "$IDENTITY" --options runtime --timestamp=none {}
  codesign --force --sign "$IDENTITY" --options runtime --timestamp=none \
    --entitlements "$APP_ROOT/macos/Runner/Release.entitlements" "$STAGING/$APP_NAME.app"
else
  echo "警告：找不到「Apple Development」憑證，維持臨時簽章；每次更新後鑰匙圈都會再問一次。"
fi
codesign --verify --deep --strict "$STAGING/$APP_NAME.app"
# 封裝前的檢查：選單列的名稱是中文、執行檔在而且能執行（舊產物上面已經先刪掉了）。
PLIST="$STAGING/$APP_NAME.app/Contents/Info.plist"
BUNDLE_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$PLIST")"
EXECUTABLE="$STAGING/$APP_NAME.app/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$PLIST")"
if [ "$BUNDLE_NAME" != "$APP_NAME" ]; then
  echo "Info.plist 的 CFBundleName 是「${BUNDLE_NAME}」，應該是「${APP_NAME}」"
  exit 1
fi
if [ ! -x "$EXECUTABLE" ]; then
  echo "找不到能執行的執行檔：${EXECUTABLE}"
  exit 1
fi
# 實際啟動一次：建置成功不代表打得開（缺動態函式庫、簽章或權限設定錯誤時，一啟動就閃退）。
# 撐過 LAUNCH_WAIT 秒還活著就算有起來，檢查完關掉。
LAUNCH_WAIT=8
if [ "${SKIP_LAUNCH_CHECK:-}" != "1" ]; then
  echo "==> 啟動檢查（${LAUNCH_WAIT} 秒）"
  "$EXECUTABLE" >/dev/null 2>&1 &
  LAUNCHED=$!
  sleep "$LAUNCH_WAIT"
  if ! kill -0 "$LAUNCHED" 2>/dev/null; then
    wait "$LAUNCHED" || true
    echo "App 啟動後 ${LAUNCH_WAIT} 秒內就結束了（閃退）：${EXECUTABLE}"
    exit 1
  fi
  kill "$LAUNCHED" 2>/dev/null || true
  wait "$LAUNCHED" 2>/dev/null || true
fi
ln -s /Applications "$STAGING/Applications"
cp "$PACKAGING/dmg-readme.txt" "$STAGING/請先看我 - 安裝說明.txt"
# .command 在 Finder 雙擊就會用「終端機」執行，一般使用者不用自己開終端機。
cp "$PACKAGING/uninstall.sh" "$STAGING/解除安裝.command"
chmod +x "$STAGING/解除安裝.command"

echo "==> 封裝成 DMG"
rm -f "$DIST"/ArthurDrive-App*.dmg  # 連舊版本的一起清掉，dist 裡只留這次建的
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING" -ov -format UDZO "$DMG"
rm -rf "$STAGING"

echo "==> 完成：$DMG"
shasum -a 256 "$DMG"
