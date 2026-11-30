#!/usr/bin/env bash
# opsx mr-update：用卡的 mr.md 換掉 MR 描述或開新 MR，送出前檢查格式，送出後讀回比對，失敗不重試。
# 驗收：specs/mr-update/spec.md 全部 Scenario 與兩張 Examples 表（agent-20261126-1119-5 1.1、1.2）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes glab gh
export OPSX_FAKE_LOG="$FX/fake.log"
export OPSX_TEST_GLAB_JSON="$FX/mr.json" OPSX_TEST_GH_JSON="$FX/pr.json"

R="$(mk_repo app https://gitlab.example.com/acme/app.git)"; mk_change "$R" x; C="$R/openspec/changes/x"
cd "$R"
GOOD=$'# Summary\n\n## Changes\n\n| 編號 | 程式碼改動 | 業務層邏輯 | 對應測試 |\n|---|---|---|---|\n| 1.1 | a | b | c |\n'
GL_URL="https://gitlab.example.com/acme/app/-/merge_requests/431"
readback() { # <json 檔> <欄位> <內文>：讓假 forge 讀回時回這段內文
  python3 -I -c 'import json,sys; json.dump({sys.argv[1]: sys.argv[2]}, open(sys.argv[3], "w"))' "$2" "$3" "$1"
}
run() { : > "$OPSX_FAKE_LOG"; out="$("$OPSX_ROOT/bin/opsx" mr-update "$@" 2>&1)"; rc=$?; }
sent() { grep -cE '^(mr (update|create)|pr (edit|create))' "$OPSX_FAKE_LOG" || true; }

# --- GitLab MR 更新成功 ---
printf '%s' "$GOOD" > "$C/mr.md"; printf '# r\n\n## MR\n%s\n' "$GL_URL" > "$C/report.md"
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD"
run x; assert_eq "$rc" 0 "gitlab 更新：$out"
assert_eq "$out" "$GL_URL" "成功只印 MR 網址"
assert_grep '^mr update 431 -R gitlab.example.com/acme/app --description # Summary$' "$OPSX_FAKE_LOG"
assert_grep '^| 1.1 | a | b | c | --yes$' "$OPSX_FAKE_LOG"
assert_grep '^mr view 431 -R gitlab.example.com/acme/app -F json$' "$OPSX_FAKE_LOG"
assert_eq "$(sent)" 1

# --- 讀回的描述與 mr.md 不同 ---
readback "$OPSX_TEST_GLAB_JSON" description ""
run x; [ "$rc" -ne 0 ] || fail "讀回空字串要失敗"
printf '%s' "$out" | grep -q '讀回' || fail "訊息要說讀回不符：$out"
printf '%s' "$out" | grep -qF "$GL_URL" || fail "訊息要帶 MR 網址：$out"

# --- forge 指令失敗：不重試 ---
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD"
OPSX_TEST_FORGE_FAIL="401 Unauthorized" run x
[ "$rc" -ne 0 ] || fail "glab 失敗要非 0"
printf '%s' "$out" | grep -q 'glab mr update 431' || fail "訊息要帶失敗的指令：$out"
printf '%s' "$out" | grep -q '401 Unauthorized' || fail "訊息要帶 stderr：$out"
assert_eq "$(sent)" 1 "不重試"

# --- forge 指令逾時：非 0、說是哪條、不重試（R4.1）---
t0="$(date +%s)"
OPSX_TEST_GLAB_SLEEP=30 OPSX_MR_TIMEOUT=1 run x
[ $(( $(date +%s) - t0 )) -lt 10 ] || fail "逾時要在上限後結束，不能等滿 30 秒"
[ "$rc" -ne 0 ] || fail "glab 逾時要非 0"
printf '%s' "$out" | grep -q 'glab mr update 431' || fail "訊息要帶逾時的指令：$out"
printf '%s' "$out" | grep -q '逾時' || fail "訊息要說逾時：$out"
assert_eq "$(sent)" 1 "逾時不重試"

# --- GitHub PR 更新成功 ---
printf '# r\n\n## MR\nhttps://github.com/acme/app/pull/12\n' > "$C/report.md"
readback "$OPSX_TEST_GH_JSON" body "$GOOD"
run x; assert_eq "$rc" 0 "github 更新：$out"
assert_grep "^pr edit 12 -R acme/app --body-file $C/mr.md$" "$OPSX_FAKE_LOG"
assert_grep '^pr view 12 -R acme/app --json body$' "$OPSX_FAKE_LOG"

# --- 開新 MR 成功：從目前分支到 main ---
rm "$C/report.md"
export OPSX_TEST_CREATE_URL="https://gitlab.example.com/acme/app/-/merge_requests/77"
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD"
run x --title "feat(x): add y"; assert_eq "$rc" 0 "開新 MR：$out"
assert_eq "$out" "$OPSX_TEST_CREATE_URL"
assert_grep '^mr create -R gitlab.example.com/acme/app --source-branch feat/x/mikaela --target-branch main --title feat(x): add y --description # Summary$' "$OPSX_FAKE_LOG"
assert_grep '^mr view 77 -R gitlab.example.com/acme/app -F json$' "$OPSX_FAKE_LOG"

# --- 開新 MR 沒給標題 ---
run x; [ "$rc" -ne 0 ] || fail "沒給 --title 要失敗"
printf '%s' "$out" | grep -q -- '--title' || fail "訊息要說要 --title：$out"
assert_eq "$(sent)" 0 "沒送出任何 forge 指令"

# --- mr.md 不合格不送出（Examples：不合格的 mr.md、邊界）---
printf '# r\n\n## MR\n%s\n' "$GL_URL" > "$C/report.md"
bad() { # <說明> <訊息關鍵字>：mr.md 已寫好
  run x; [ "$rc" -ne 0 ] || fail "$1 要失敗"
  printf '%s' "$out" | grep -qF -- "$2" || fail "$1 的訊息要含 $2：$out"
  assert_eq "$(sent)" 0 "$1 不送出"
}
rm -f "$C/mr.md"; bad "檔案不存在" mr.md
: > "$C/mr.md"; bad "檔案是空的" 空
printf '# Summary\n\n| 編號 | a |\n' > "$C/mr.md"; bad "沒有 ## Changes" '## Changes'
printf '# Summary\n\n## Changes\n\n沒有表格\n' > "$C/mr.md"; bad "沒有表頭" 編號
printf '  \n\n\t\n' > "$C/mr.md"; bad "只有空白與換行" 空
printf '# Summary\n\n| 編號 | 程式碼改動 |\n|---|---|\n' > "$C/mr.md"; bad "有表頭沒有 ## Changes" '## Changes'

# --- 不認得的參數 ---
printf '%s' "$GOOD" > "$C/mr.md"
run x --description evil; [ "$rc" -ne 0 ] || fail "不認得的選項要拒絕"
assert_eq "$(sent)" 0

# --- 只認 ## MR 底下的網址：前面引用的別張 MR 不算（R1.1、D8）---
printf '# r\n\n### Consider\n- 見 https://gitlab.example.com/acme/app/-/merge_requests/281\n' > "$C/report.md"
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD"
run x --title "feat(x): add y"; assert_eq "$rc" 0 "沒有 ## MR 要開新 MR：$out"
grep -q '^mr update 281' "$OPSX_FAKE_LOG" && fail "不能更新 report.md 裡引用的別張 MR"
assert_grep '^mr create -R gitlab.example.com/acme/app ' "$OPSX_FAKE_LOG"
printf '# r\n\n### Consider\n- 見 https://gitlab.example.com/acme/app/-/merge_requests/281\n\n## MR\n%s\n' "$GL_URL" > "$C/report.md"
run x; assert_eq "$rc" 0 "## MR 底下的網址：$out"
assert_grep '^mr update 431 ' "$OPSX_FAKE_LOG"
# ## MR 沒網址、後面別段引用別張 MR：也不算（R2.1）
printf '# r\n\n## MR\nissue 回寫失敗：缺 upstream_url\n\n## 邏輯表\n見 https://gitlab.example.com/acme/app/-/merge_requests/281\n' > "$C/report.md"
run x --title "feat(x): add y"; assert_eq "$rc" 0 "## MR 沒網址要開新 MR：$out"
grep -q '^mr update 281' "$OPSX_FAKE_LOG" && fail "不能更新 ## MR 之後別段引用的 MR"
assert_grep '^mr create -R gitlab.example.com/acme/app ' "$OPSX_FAKE_LOG"
rm "$C/report.md"

# --- 讀回是另一份格式合格的描述也要失敗；stderr 有提示不影響讀回（R2.4、R3.1）---
OTHER="${GOOD/| 1.1 |/| 1.2 |}"
printf '# r\n\n## MR\n%s\n' "$GL_URL" > "$C/report.md"
readback "$OPSX_TEST_GLAB_JSON" description "$OTHER"
run x; [ "$rc" -ne 0 ] || fail "gitlab 讀回別份合格描述要失敗"
printf '%s' "$out" | grep -q '不符' || fail "訊息要說不符：$out"
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD"
OPSX_TEST_VIEW_STDERR="A new version of glab is available" run x; assert_eq "$rc" 0 "glab 讀回時 stderr 有提示不能算失敗：$out"
printf '# r\n\n## MR\nhttps://github.com/acme/app/pull/12\n' > "$C/report.md"
readback "$OPSX_TEST_GH_JSON" body "$OTHER"
run x; [ "$rc" -ne 0 ] || fail "github 讀回別份合格描述要失敗"
printf '%s' "$out" | grep -q '不符' || fail "訊息要說不符：$out"
readback "$OPSX_TEST_GH_JSON" body "$GOOD"
OPSX_TEST_VIEW_STDERR="A new release of gh is available" run x; assert_eq "$rc" 0 "gh 讀回時 stderr 有提示不能算失敗：$out"
rm "$C/report.md"

# --- 開新 MR 的分支是 main、detached HEAD 就不送（R1.2、D10）---
M="$(mk_repo onmain https://gitlab.example.com/acme/app.git)"; git -C "$M" branch -q -M main
mkdir -p "$M/openspec/changes/x"; printf '%s' "$GOOD" > "$M/openspec/changes/x/mr.md"
cd "$M"
run x --title t; [ "$rc" -ne 0 ] || fail "在 main 上開新 MR 要失敗"
printf '%s' "$out" | grep -q 'main' || fail "訊息要帶分支值：$out"
assert_eq "$(sent)" 0 "在 main 上不送 forge 指令"
git checkout -q --detach
run x --title t; [ "$rc" -ne 0 ] || fail "detached HEAD 開新 MR 要失敗"
printf '%s' "$out" | grep -q 'HEAD' || fail "訊息要帶分支值：$out"
assert_eq "$(sent)" 0 "detached HEAD 不送 forge 指令"

# --- remote 帶埠號、scp 形式的 project（R1.3、D9）---
create_proj() { # <repo 名> <remote url> <期望的 -R>
  local r; r="$(mk_repo "$1" "$2")"; mk_change "$r" x; printf '%s' "$GOOD" > "$r/openspec/changes/x/mr.md"
  cd "$r"; run x --title t; assert_eq "$rc" 0 "$2 開新 MR：$out"
  assert_grep "^mr create -R $3 " "$OPSX_FAKE_LOG"
}
create_proj port-ssh ssh://git@gitlab.example.com:2222/acme/app.git gitlab.example.com/acme/app
create_proj port-https https://gitlab.example.com:8443/acme/app.git gitlab.example.com/acme/app
create_proj scp git@gitlab.example.com:acme/app.git gitlab.example.com/acme/app

# --- GitHub 開新 PR、輸出找不到網址（R1.6）---
H="$(mk_repo gh-app https://github.com/acme/app.git)"; mk_change "$H" x; printf '%s' "$GOOD" > "$H/openspec/changes/x/mr.md"
cd "$H"
OPSX_TEST_CREATE_URL="https://github.com/acme/app/pull/12"; readback "$OPSX_TEST_GH_JSON" body "$GOOD"
run x --title "feat(x): add y"; assert_eq "$rc" 0 "github 開新 PR：$out"
assert_eq "$out" "https://github.com/acme/app/pull/12"
assert_grep "^pr create -R acme/app --head feat/x/mikaela --base main --title feat(x): add y --body-file $H/openspec/changes/x/mr.md$" "$OPSX_FAKE_LOG"
assert_grep '^pr view 12 -R acme/app --json body$' "$OPSX_FAKE_LOG"
cd "$R"
OPSX_TEST_CREATE_URL="Creating merge request: done"
run x --title t; [ "$rc" -ne 0 ] || fail "輸出沒有網址要失敗"
printf '%s' "$out" | grep -q '找不到網址' || fail "訊息要說找不到網址：$out"
echo ok
