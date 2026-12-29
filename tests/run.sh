#!/usr/bin/env bash
# 跑 tests/*.test.sh。每個測試檔自己開 fixture，寫在 $TMPDIR，不碰 plugin 目錄。
# 用法：bash tests/run.sh [pattern ...]：每個參數都是過濾字，「/檔名」含任一個就跑，沒給參數跑全部。
#       過濾字開頭加 / 是錨定檔名開頭：/mr.test 只跑 mr.test.sh，不帶到 x-no-mr.test.sh
# 以 .test.sh 結尾的參數是完整檔名（可帶 tests/ 這類路徑，只看最後一段），只跑那一個檔；對不到檔時以非 0 結束，免得一個檔都沒跑卻看起來全過
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export OPSX_ROOT="$(cd "$HERE/.." && pwd)"
export TMPDIR="${TMPDIR:-/tmp}"
# 沙盒裡 plugin 目錄可能不准 chmod +x：用一個可執行的 shim 轉呼叫，測試不依賴檔案權限
SHIM="$(mktemp -d "$TMPDIR/opsx-shim.XXXXXX")"
printf '#!/usr/bin/env bash\nexec bash "%s/bin/opsx" "$@"\n' "$OPSX_ROOT" > "$SHIM/opsx"; chmod +x "$SHIM/opsx"
export PATH="$SHIM:$PATH"
trap 'rm -rf "$SHIM"' EXIT
picked() { # <檔名>：沒給過濾字，或「/檔名」含任一個過濾字
  [ $# -gt 1 ] || return 0
  local name="$1" f; shift
  for f in "$@"; do
    case "$f" in
      *.test.sh) [ "$name" != "${f##*/}" ] || return 0 ;;
      *) case "/$name" in *"$f"*) return 0 ;; esac ;;
    esac
  done
  return 1
}
pass=0; fail=0; skip=0; missing=0
for f in "$@"; do
  case "$f" in *.test.sh) [ -f "$HERE/${f##*/}" ] || { echo "MISSING ${f}：tests/ 沒有這個檔"; missing=$((missing+1)); } ;; esac
done
report() { # <名> <退出碼> <起始秒數> <輸出>：退出碼 77 是測試檔自己說這次沒跑（缺環境），不算通過也不算失敗
  local secs=$((SECONDS-$3))
  case "$2" in
    0) pass=$((pass+1)); echo "PASS $1 (${secs}s)"; return ;;
    77) skip=$((skip+1)); echo "SKIP $1 (${secs}s)" ;;
    *) fail=$((fail+1)); echo "FAIL $1 (${secs}s)" ;;
  esac
  echo "$4" | sed 's/^/    /'
}
for t in "$HERE"/*.test.sh; do
  picked "$(basename "$t")" "$@" || continue
  name="$(basename "$t" .test.sh)"
  echo "START $name"; t0=$SECONDS
  out="$(bash "$t" 2>&1)"; report "$name" $? "$t0" "$out"
done
# python 側（herdr-board/tests/test_*.py，unittest，直接跑檔案：目錄名有連字號不能當模組）
for t in "$OPSX_ROOT"/herdr-board/tests/test_*.py; do
  [ -f "$t" ] || continue
  picked "$(basename "$t")" "$@" || continue
  name="$(basename "$t" .py)"
  echo "START $name"; t0=$SECONDS
  out="$(cd "$OPSX_ROOT" && python3 -I "$t" 2>&1)"; report "$name" $? "$t0" "$out"
done
echo "----"; echo "pass=$pass fail=$fail skip=$skip"
[ $fail -eq 0 ] && [ $missing -eq 0 ]
