#!/bin/bash
# 解除安裝阿舍雲端硬碟：刪掉 App 本身，以及它存在 ~/Library 的資料。
# App 有開沙盒，資料都在 ~/Library/Containers/<bundle id> 裡（登入狀態、傳輸紀錄、設定）。
# 只把 .app 丟到垃圾桶不會刪到這些，重新安裝會接著用舊的資料。
# 下載到「下載項目」的檔案是使用者自己的，不會刪。
#
# 不用 set -e：Containers 受系統保護，終端機沒被允許取用其他 App 的資料時，
# 裡面有些檔案會刪不掉。刪不掉的記下來繼續刪下一個，最後一起說，不要刪到一半就停。
set -uo pipefail
export LC_ALL=C

BUNDLE_ID="io.github.arthurdrive.arthurDriveApp"
TARGETS=(
  "/Applications/阿舍雲端硬碟.app"
  "/Applications/Arthur Drive.app"
  "$HOME/Library/Containers/$BUNDLE_ID"
  "$HOME/Library/Saved Application State/$BUNDLE_ID.savedState"
)

echo "即將刪除以下項目（只列出實際存在的）："
found_any=0
for t in "${TARGETS[@]}"; do
  if [ -e "$t" ]; then
    echo "  - $t"
    found_any=1
  fi
done
if [ "$found_any" -eq 0 ]; then
  echo "找不到要刪的東西（可能已經刪過，或這台電腦沒裝過）。"
  exit 0
fi

read -r -p "確定要刪除以上項目嗎？這個動作無法復原 (y/N) " confirm
if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
  echo "已取消，沒有刪除任何東西。"
  exit 0
fi

# 先關掉 App，免得資料庫還被開著。執行檔名稱固定是 Arthur Drive（見 build_dmg.sh）。
pkill -f "Contents/MacOS/Arthur Drive" 2>/dev/null || true
sleep 1

failed=()
for t in "${TARGETS[@]}"; do
  if [ -e "$t" ]; then
    if rm -rf "$t" 2>/dev/null && [ ! -e "$t" ]; then
      echo "已刪除：$t"
    else
      failed+=("$t")
    fi
  fi
done

if [ "${#failed[@]}" -eq 0 ]; then
  echo "==> 解除安裝完成"
  exit 0
fi
echo
echo "==> 以下項目沒有刪乾淨："
for t in "${failed[@]}"; do
  echo "  - $t"
done
echo "可能是「終端機」沒有被允許取用其他 App 的資料。"
echo "請在 Finder 按 Shift-Command-G 貼上上面的路徑，把它丟到垃圾桶；"
echo "或到「系統設定」→「隱私權與安全性」→「App 管理」允許「終端機」後再執行一次。"
exit 1
