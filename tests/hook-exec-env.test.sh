#!/usr/bin/env bash
# hook 的執行環境：hook 直接起的測試紀錄判定讀得到狀態目錄。hook 腳本的執行位元由 tests/hook-scripts-executable.test.sh 守。
# 驗收：openspec/changes/stop-hook-testrecord-env/specs/test-run-record/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"

# ---------- hook 起的判定讀得到狀態目錄 ----------
# tests/lib.sh 已 export OPSX_STATE_DIR，真的 hook 環境沒有；這裡在子行程拿掉它，讓預設位置 $HOME/.local/state/opsx 落在 fixture 裡
H="$FX/home"; DEF="$H/.local/state/opsx"
mkdir -p "$DEF"; cp "$OPSX_STATE_DIR/python" "$DEF/python"
R="$(mk_repo demo)"
printf 'openspec/\n' >> "$R/.git/info/exclude"
mkdir -p "$R/tests"; printf 'exit 0\n' > "$R/tests/a.test.sh"
git -C "$R" add tests; git -C "$R" commit -qm tests
C="$R/openspec/changes/demo-card"; mk_change "$R" demo-card
printf 'schema: opsx\nkind: dev\n' > "$C/.openspec.yaml"
printf '## 1. x\n\n- [x] 1.1 a\n  - 驗收：R\n  - 測試：tests/a.test.sh\n' > "$C/tasks.md"
printf '{"phase":"apply","step":1,"total":1,"label":"x","tests":"green","at":"2026-12-29T12:00:00+08:00"}' > "$C/status.json"
sg_unset() { # 印 Stop hook 的 stdout 與 stderr
  rm -rf "$DEF/stop-chain" "$DEF/stop-said"
  printf '{"cwd":"%s","stop_hook_active":false}' "$R" | env -u OPSX_STATE_DIR HOME="$H" bash "$OPSX_ROOT/hooks/openspec-stop-gate.sh" 2>&1; true
}

# 反例：沒設狀態目錄、預設位置沒有紀錄，擋下的原因點名 missing，不是 KeyError
out="$(sg_unset)"
case "$out" in *KeyError*) fail "沒設 OPSX_STATE_DIR 時判定不能崩潰：$out" ;; esac
reason="$(printf '%s' "$out" | jq -r '.reason // ""' 2>/dev/null)"
case "$reason" in *"tests/a.test.sh missing"*) ;; *) fail "預設位置沒有紀錄，要點名 tests/a.test.sh missing：$out" ;; esac

# 正例：紀錄寫在預設位置的受保護目錄，沒設狀態目錄時 Stop hook 讀得到、往 review 推
printf 'START a\nPASS a (1s)\n----\npass=1 fail=0\n' > "$FX/a-pass.txt"
env OPSX_STATE_DIR="$DEF" opsx test-record add --source hook --card demo-card --repo "$R" --cmd 'bash tests/run.sh a' < "$FX/a-pass.txt" || fail "寫綠紀錄失敗"
out="$(sg_unset)"
case "$out" in *KeyError*) fail "沒設 OPSX_STATE_DIR 時判定不能崩潰：$out" ;; esac
reason="$(printf '%s' "$out" | jq -r '.reason // ""' 2>/dev/null)"
case "$reason" in *"還沒 review"*) ;; *) fail "紀錄全綠要往 review 推：$out" ;; esac
echo ok
