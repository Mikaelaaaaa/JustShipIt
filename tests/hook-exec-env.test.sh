#!/usr/bin/env bash
# hook 的執行環境：hook 直接起的測試紀錄判定讀得到狀態目錄，hooks.json 列的 hook 在 git 裡可執行。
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

# ---------- hooks.json 列的 hook 在 git 裡可執行 ----------
# 查 git index 不查工作目錄的 -x：本機 chmod 過的檔在 git 裡仍可能是 644，新 checkout 上就跑不起來
hook_modes() { # <repo 根>：印 hooks.json 列的、在 git index 不是 100755 的 hook，一行一個
  jq -r '.. | objects | select(has("command")) | .command' "$1/hooks/hooks.json" \
    | sed -nE 's#^"?\$\{CLAUDE_PLUGIN_ROOT\}/(hooks/[^" ]+)"?.*#\1#p' | sort -u \
    | while IFS= read -r f; do
        case "$(git -C "$1" ls-files -s -- "$f")" in 100755\ *) ;; *) printf '%s\n' "$f" ;; esac
      done
}

# 正例：這個 repo 的 hooks.json 每支 hook 都是 100755，而且有讀到 test-run-record.sh
jq -r '.. | objects | select(has("command")) | .command' "$OPSX_ROOT/hooks/hooks.json" | grep -q 'hooks/test-run-record.sh' \
  || fail "hooks.json 要列 hooks/test-run-record.sh"
bad="$(hook_modes "$OPSX_ROOT")"
assert_eq "$bad" "" "hooks.json 列的 hook 在 git index 要是 100755"

# 反例：hooks.json 列的 hook 在 git index 是 644，檢查要點名它
P="$(mk_repo plug)"
mkdir -p "$P/hooks"
printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"\\"${CLAUDE_PLUGIN_ROOT}/hooks/x.sh\\""}]}]}}' > "$P/hooks/hooks.json"
printf '#!/usr/bin/env bash\n' > "$P/hooks/x.sh"
git -C "$P" add hooks; git -C "$P" update-index --chmod=-x hooks/x.sh
assert_eq "$(hook_modes "$P")" "hooks/x.sh" "644 的 hook 要被點名"
echo ok
