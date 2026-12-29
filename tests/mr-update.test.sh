#!/usr/bin/env bash
# opsx mr-update：用卡的 mr.md 換掉 MR 描述或開新 MR，送出前檢查格式，送出後讀回比對，失敗不重試。
# 驗收：specs/mr-update/spec.md 全部 Scenario 與兩張 Examples 表（agent-20261126-1119-5 1.1、1.2）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes glab gh
export OPSX_FAKE_LOG="$FX/fake.log"
# 開新 MR 前會用 ls-remote 問 remote 有哪些週分支。remote 的網址是假的 https（MR 的 -R 從它解析），只准 file 協定，不碰網路；
# 替身 git 把 fetch、ls-remote 的 remote 名換成 $OPSX_TEST_FETCH_FROM 這個本機 bare repo，週分支推到它上面。沒設就照原樣跑，也就是失敗
export GIT_ALLOW_PROTOCOL=file
REMOTE_BARE="$FX/remote.git"; git init -q --bare "$REMOTE_BARE"
REAL_GIT="$(command -v git)"
mkdir -p "$FX/fetchbin"
printf '#!/usr/bin/env bash\ncase "$1" in fetch|ls-remote) if [ -n "${OPSX_TEST_FETCH_FROM:-}" ]; then c="$1"; shift; a=(); for x in "$@"; do case "$x" in origin|gitlab) x="$OPSX_TEST_FETCH_FROM" ;; esac; a+=("$x"); done; exec "%s" "$c" "${a[@]}"; fi ;; esac\nexec "%s" "$@"\n' "$REAL_GIT" "$REAL_GIT" > "$FX/fetchbin/git"
chmod +x "$FX/fetchbin/git"
export PATH="$FX/fetchbin:$PATH" OPSX_TEST_FETCH_FROM="$REMOTE_BARE"
export OPSX_TEST_GLAB_JSON="$FX/mr.json" OPSX_TEST_GH_JSON="$FX/pr.json"

R="$(mk_repo app https://gitlab.example.com/acme/app.git)"; mk_change "$R" x; C="$R/openspec/changes/x"
cd "$R"
GOOD=$'# Summary\n\n## Changes\n\n| 編號 | 程式碼改動 | 業務層邏輯 | 對應測試 |\n|---|---|---|---|\n| 1.1 | a | b | c |\n'
GL_URL="https://gitlab.example.com/acme/app/-/merge_requests/431"
readback() { # <json 檔> <欄位> <內文> [<狀態>] [<標題>]：讓假 forge 讀回時回這段內文；沒給狀態是開著的（gh OPEN、glab opened），給空字串就沒有 state 欄位；給了標題才有 title 欄位
  local st
  if [ $# -ge 4 ]; then st="$4"; elif [ "$2" = body ]; then st=OPEN; else st=opened; fi
  python3 -I -c 'import json,sys; d = {sys.argv[1]: sys.argv[2]}; d.update({"state": sys.argv[4]} if sys.argv[4] else {}); d.update({"title": sys.argv[5]} if sys.argv[5] else {}); json.dump(d, open(sys.argv[3], "w"))' "$2" "$3" "$1" "$st" "${5:-}"
}
run() { : > "$OPSX_FAKE_LOG"; out="$("$OPSX_ROOT/bin/opsx" mr-update "$@" 2>&1)"; rc=$?; }
# 寫入之後的讀回：設了 $AFTER_WRITE 就在假 forge 的寫入指令（mr update／create、pr edit／create）之後把它蓋到 $AFTER_TARGET，
# 模擬「改描述前讀到的狀態」和「寫入後讀回的狀態」不同
mkdir -p "$FX/afterbin"
printf '#!/usr/bin/env bash\ncase "$1 $2" in "mr update"|"mr create"|"pr edit"|"pr create") [ -z "${AFTER_WRITE:-}" ] || cp "$AFTER_WRITE" "$AFTER_TARGET" ;; esac\nexec bash "%s/tests/fakes/${0##*/}" "$@"\n' "$OPSX_ROOT" > "$FX/afterbin/glab"
cp "$FX/afterbin/glab" "$FX/afterbin/gh"; chmod +x "$FX/afterbin/glab" "$FX/afterbin/gh"
export PATH="$FX/afterbin:$PATH"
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
printf '%s' "$out" | grep -q 'glab mr view 431' || fail "訊息要帶逾時的指令（第一條是讀狀態）：$out"
printf '%s' "$out" | grep -q '逾時' || fail "訊息要說逾時：$out"
assert_eq "$(grep -c '^mr view ' "$OPSX_FAKE_LOG")" 1 "逾時不重試"
assert_eq "$(sent)" 0 "狀態讀不到就不送描述"

# --- GitHub PR 更新成功 ---
printf '# r\n\n## MR\nhttps://github.com/acme/app/pull/12\n' > "$C/report.md"
readback "$OPSX_TEST_GH_JSON" body "$GOOD"
run x; assert_eq "$rc" 0 "github 更新：$out"
assert_grep "^pr edit 12 -R acme/app --body-file $C/mr.md$" "$OPSX_FAKE_LOG"
assert_grep '^pr view 12 -R acme/app --json body,state,title$' "$OPSX_FAKE_LOG"

# --- 開新 MR 成功：從目前分支到 main ---
rm "$C/report.md"
export OPSX_TEST_CREATE_URL="https://gitlab.example.com/acme/app/-/merge_requests/77"
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD"
run x --title "feat(x): add y"; assert_eq "$rc" 0 "開新 MR：$out"
assert_eq "$out" "$OPSX_TEST_CREATE_URL"
assert_grep '^mr create -R gitlab.example.com/acme/app --source-branch feat/x/mikaela --target-branch main --title feat(x): add y --description # Summary$' "$OPSX_FAKE_LOG"
assert_grep '^mr view 77 -R gitlab.example.com/acme/app -F json$' "$OPSX_FAKE_LOG"

# --- 開新 MR，remote 有週分支、本機沒有那個 ref：目標是卡的目標分支 2612W5，不是 main（D8、D10）---
git -C "$R" push -q "$REMOTE_BARE" HEAD:refs/heads/2612W4 HEAD:refs/heads/2612W5
git -C "$R" rev-parse -q --verify refs/remotes/origin/2612W5 >/dev/null && fail "開跑前本機不該有 origin/2612W5"
run x --title "feat(x): add y"; assert_eq "$rc" 0 "週分支開新 MR：$out"
assert_eq "$out" "$OPSX_TEST_CREATE_URL" "週分支開新 MR 只印網址"
assert_grep '^mr create -R gitlab.example.com/acme/app --source-branch feat/x/mikaela --target-branch 2612W5 --title feat(x): add y --description # Summary$' "$OPSX_FAKE_LOG"
# 舊 MR 已合併、目標 2612W4：新 MR 不沿用舊 MR 的目標（D7）
python3 -I -c 'import json,sys; json.dump({"state": "merged", "target_branch": "2612W4", "description": sys.argv[2]}, open(sys.argv[1], "w"))' "$OPSX_TEST_GLAB_JSON" "$GOOD"
readback "$FX/new-open.json" description "$GOOD" opened
printf '# r\n\n## MR\n%s\n' "$GL_URL" > "$C/report.md"
AFTER_WRITE="$FX/new-open.json" AFTER_TARGET="$OPSX_TEST_GLAB_JSON" run x --title "feat(x): add y"
assert_eq "$rc" 0 "舊 MR 已合併開新 MR：$out"
assert_grep '^mr create -R gitlab.example.com/acme/app --source-branch feat/x/mikaela --target-branch 2612W5 ' "$OPSX_FAKE_LOG"
rm "$C/report.md"
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD"
git -C "$R" rev-parse -q --verify refs/remotes/origin/2612W5 >/dev/null && fail "找週分支不寫本機 ref（D15），本機不該多出 origin/2612W5"
# 問週分支的 ls-remote 失敗：不開 MR、非零退出，不默默開到 main（D9、D14）
OPSX_TEST_FETCH_FROM="" run x --title "feat(x): add y"
[ "$rc" -ne 0 ] || fail "ls-remote 失敗要非零退出：$out"
grep -q '^mr create' "$OPSX_FAKE_LOG" && fail "ls-remote 失敗不能開 MR：$(cat "$OPSX_FAKE_LOG")"
printf '%s' "$out" | grep -q '週分支' || fail "訊息要說抓不到週分支：$out"
# hotfix/ 分支開新 MR：remote 有週分支照樣開到 main（D13）
git -C "$R" switch -q -c hotfix/x
run x --title "fix(x): hotfix y"; assert_eq "$rc" 0 "hotfix 分支開新 MR：$out"
assert_grep '^mr create -R gitlab.example.com/acme/app --source-branch hotfix/x --target-branch main ' "$OPSX_FAKE_LOG"
git -C "$R" switch -q feat/x/mikaela
git -C "$R" branch -q -D hotfix/x
git -C "$R" push -q "$REMOTE_BARE" --delete 2612W4 2612W5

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
assert_grep '^pr view 12 -R acme/app --json body,state,title$' "$OPSX_FAKE_LOG"
# GitHub 一樣：remote 有週分支時 --base 是它
git -C "$H" push -q "$REMOTE_BARE" HEAD:refs/heads/2612W5
run x --title "feat(x): add y"; assert_eq "$rc" 0 "github 週分支開新 PR：$out"
assert_grep "^pr create -R acme/app --head feat/x/mikaela --base 2612W5 --title feat(x): add y --body-file $H/openspec/changes/x/mr.md$" "$OPSX_FAKE_LOG"
git -C "$H" push -q "$REMOTE_BARE" --delete 2612W5
cd "$R"
OPSX_TEST_CREATE_URL="Creating merge request: done"
run x --title t; [ "$rc" -ne 0 ] || fail "輸出沒有網址要失敗"
printf '%s' "$out" | grep -q '找不到網址' || fail "訊息要說找不到網址：$out"

# --- 只改開著的 MR：先讀狀態，已合併、合併中、關閉的都不改（mr-update-merged-pr D1、D3、D5）---
updates() { grep -cE '^(mr update|pr edit) ' "$OPSX_FAKE_LOG" || true; }
state_case() { # <forge> <狀態，空字串是沒有 state 欄位> <期望更新次數> <0|nz>
  local url json field
  case "$1" in
    GitHub) cd "$H"; url="https://github.com/acme/app/pull/12"; json="$OPSX_TEST_GH_JSON"; field=body ;;
    GitLab) cd "$R"; url="$GL_URL"; json="$OPSX_TEST_GLAB_JSON"; field=description ;;
  esac
  printf '# r\n\n## MR\n%s\n' "$url" > openspec/changes/x/report.md
  readback "$json" "$field" "$GOOD" "$2"
  run x
  assert_eq "$(updates)" "$3" "$1 「$2」的描述更新次數：$out"
  if [ "$4" = 0 ]; then assert_eq "$rc" 0 "$1 「$2」要成功：$out"; else [ "$rc" -ne 0 ] || fail "$1 「$2」要非 0：$out"; fi
  rm openspec/changes/x/report.md
}
state_case GitHub OPEN 1 0
state_case GitHub MERGED 0 nz
state_case GitHub CLOSED 0 nz
state_case GitLab opened 1 0
state_case GitLab merged 0 nz
state_case GitLab closed 0 nz
state_case GitLab locked 0 nz
state_case GitLab reopened 0 nz
printf '%s' "$out" | grep -q 'reopened' || fail "不認得的狀態要帶出那個值：$out"
state_case GitHub "" 0 nz

# 不認得的狀態帶 --title 也不開新 MR：可能其實還開著，開新的會讓同一條分支有兩張（mr-update-merged-pr D9）
unknown_title_case() { # <forge> <狀態，空字串是沒有 state 欄位> <訊息關鍵字>
  local url json field
  case "$1" in
    GitHub) cd "$H"; url="https://github.com/acme/app/pull/12"; json="$OPSX_TEST_GH_JSON"; field=body ;;
    GitLab) cd "$R"; url="$GL_URL"; json="$OPSX_TEST_GLAB_JSON"; field=description ;;
  esac
  printf '# r\n\n## MR\n%s\n' "$url" > openspec/changes/x/report.md
  readback "$json" "$field" "$GOOD" "$2"
  run x --title "fix(x): patch"
  [ "$rc" -ne 0 ] || fail "$1 「$2」帶 --title 要非 0：$out"
  assert_eq "$(updates)" 0 "$1 「$2」帶 --title 不改描述：$out"
  assert_eq "$(grep -cE '^(mr|pr) create ' "$OPSX_FAKE_LOG")" 0 "$1 「$2」帶 --title 不開新 MR：$out"
  printf '%s' "$out" | grep -qF "$url" || fail "$1 「$2」訊息要帶 MR 網址：$out"
  printf '%s' "$out" | grep -qF "$3" || fail "$1 「$2」訊息要含 $3：$out"
  rm openspec/changes/x/report.md
}
unknown_title_case GitLab reopened reopened
unknown_title_case GitHub "" 不認得

# 開著的 MR 帶 --title：標題跟描述一起改，讀回比對標題，不開新的（pr 步 4 推完重跑時會帶 --title）
cd "$H"; printf '# r\n\n## MR\nhttps://github.com/acme/app/pull/12\n' > "$H/openspec/changes/x/report.md"
readback "$OPSX_TEST_GH_JSON" body "$GOOD" OPEN t
run x --title t; assert_eq "$rc" 0 "GitHub OPEN 帶 --title：$out"
assert_eq "$out" "https://github.com/acme/app/pull/12" "印原網址"
assert_eq "$(updates)" 1 "GitHub OPEN 帶 --title 要更新描述"
assert_grep "^pr edit 12 -R acme/app --title t --body-file $H/openspec/changes/x/mr.md$" "$OPSX_FAKE_LOG"
grep -q '^pr create' "$OPSX_FAKE_LOG" && fail "GitHub OPEN 帶 --title 不能開新 PR"
rm "$H/openspec/changes/x/report.md"
cd "$R"; printf '# r\n\n## MR\n%s\n' "$GL_URL" > "$C/report.md"
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD" opened "新標題"
run x --title "新標題"; assert_eq "$rc" 0 "GitLab opened 帶 --title：$out"
assert_eq "$out" "$GL_URL" "印原網址"
assert_eq "$(updates)" 1 "GitLab opened 帶 --title 要更新描述"
assert_grep '^mr update 431 -R gitlab.example.com/acme/app --title 新標題 --description # Summary$' "$OPSX_FAKE_LOG"
grep -q '^mr create' "$OPSX_FAKE_LOG" && fail "GitLab opened 帶 --title 不能開新 MR"
# 讀回的標題不是帶的那個：非 0
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD" opened "舊標題"
run x --title "新標題"; [ "$rc" -ne 0 ] || fail "讀回標題不符要非 0：$out"
printf '%s' "$out" | grep -q '標題' || fail "訊息要說標題不符：$out"
# 沒帶 --title 不動標題
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD" opened
run x; assert_eq "$rc" 0 "沒帶 --title：$out"
grep -q -- '--title' "$OPSX_FAKE_LOG" && fail "沒帶 --title 不能送 --title：$(cat "$OPSX_FAKE_LOG")"
# 改完描述 MR 已被合併：改描述前讀到 opened，glab mr update 之後讀回 merged；非 0 並說出狀態
readback "$FX/race-after.json" description "$GOOD" merged
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD" opened
AFTER_WRITE="$FX/race-after.json" AFTER_TARGET="$OPSX_TEST_GLAB_JSON" run x
[ "$rc" -ne 0 ] || fail "改完描述已合併要非 0：$out"
printf '%s' "$out" | grep -q 'MR 在改描述時已是 merged' || fail "訊息要說改描述時已是 merged：$out"
# 讀回仍開著：結束碼 0，stdout 是網址
readback "$FX/race-after.json" description "$GOOD" opened
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD" opened
AFTER_WRITE="$FX/race-after.json" AFTER_TARGET="$OPSX_TEST_GLAB_JSON" run x
assert_eq "$rc $out" "0 $GL_URL" "改完仍開著成功印網址"
rm "$C/report.md"

# 關閉、合併中帶 --title：跟已合併同一條路，開新的、不改舊的（D3、D5）
title_case() { # <forge> <狀態>
  local new
  case "$1" in
    GitHub) cd "$H"; printf '# r\n\n## MR\nhttps://github.com/acme/app/pull/12\n' > openspec/changes/x/report.md
      new="https://github.com/acme/app/pull/40"; readback "$OPSX_TEST_GH_JSON" body "$GOOD" "$2" ;;
    GitLab) cd "$R"; printf '# r\n\n## MR\n%s\n' "$GL_URL" > openspec/changes/x/report.md
      new="https://gitlab.example.com/acme/app/-/merge_requests/77"; readback "$OPSX_TEST_GLAB_JSON" description "$GOOD" "$2" ;;
  esac
  # 新開的 MR 讀回是開著的
  case "$1" in GitHub) readback "$FX/new-open.json" body "$GOOD" OPEN; AFTER_TARGET="$OPSX_TEST_GH_JSON" ;; GitLab) readback "$FX/new-open.json" description "$GOOD" opened; AFTER_TARGET="$OPSX_TEST_GLAB_JSON" ;; esac
  AFTER_WRITE="$FX/new-open.json" AFTER_TARGET="$AFTER_TARGET" OPSX_TEST_CREATE_URL="$new" run x --title t
  assert_eq "$rc" 0 "$1 $2 帶 --title 要開新 MR：$out"
  assert_eq "$out" "$new" "$1 $2 印新網址"
  assert_eq "$(updates)" 0 "$1 $2 不能改舊 MR"
  assert_eq "$(grep -cE '^(mr|pr) create ' "$OPSX_FAKE_LOG")" 1 "$1 $2 開一次新 MR"
  rm openspec/changes/x/report.md
}
title_case GitHub CLOSED
title_case GitLab closed
title_case GitLab locked
# 已結束的狀態值不分 forge 比對：GitHub 不會回 locked，但回了也照已結束處理
title_case GitHub locked

# 已合併、沒給 --title：失敗，訊息帶網址、狀態與 --title，什麼都不送（D2）
cd "$R"; printf '# r\n\n## MR\n%s\n' "$GL_URL" > "$C/report.md"
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD" merged
run x; [ "$rc" -ne 0 ] || fail "已合併沒給 --title 要失敗"
printf '%s' "$out" | grep -qF "$GL_URL" || fail "訊息要帶 MR 網址：$out"
printf '%s' "$out" | grep -q 'merged' || fail "訊息要帶狀態：$out"
printf '%s' "$out" | grep -q -- '--title' || fail "訊息要說開新 MR 要 --title：$out"
assert_eq "$(sent)" 0 "已合併沒給 --title 不送任何寫入"

# 已合併、有 --title：從目前分支開新的（GitHub：#319 已合併，開出 #323）
cd "$H"; printf '# r\n\n## MR\nhttps://github.com/acme/app/pull/319\n' > "$H/openspec/changes/x/report.md"
OPSX_TEST_CREATE_URL="https://github.com/acme/app/pull/323"; readback "$OPSX_TEST_GH_JSON" body "$GOOD" MERGED
readback "$FX/new-open.json" body "$GOOD" OPEN
AFTER_WRITE="$FX/new-open.json" AFTER_TARGET="$OPSX_TEST_GH_JSON" run x --title "fix(x): patch"; assert_eq "$rc" 0 "已合併有 --title 要開新 PR：$out"
assert_eq "$out" "https://github.com/acme/app/pull/323"
grep -q '^pr edit 319' "$OPSX_FAKE_LOG" && fail "不能改已合併 PR 319 的內文"
assert_grep "^pr create -R acme/app --head feat/x/mikaela --base main --title fix(x): patch --body-file $H/openspec/changes/x/mr.md$" "$OPSX_FAKE_LOG"
assert_grep '^pr view 323 -R acme/app --json body,state,title$' "$OPSX_FAKE_LOG"
rm "$H/openspec/changes/x/report.md"
# GitLab：431 已合併，開出 77，讀回 77
cd "$R"; printf '# r\n\n## MR\n%s\n' "$GL_URL" > "$C/report.md"
export OPSX_TEST_GLAB_JSON_BY_IID="$FX/glab-"
readback "$FX/glab-431.json" description "$GOOD" merged; readback "$FX/glab-77.json" description "$GOOD"
OPSX_TEST_CREATE_URL="https://gitlab.example.com/acme/app/-/merge_requests/77"
run x --title "fix(x): patch"; assert_eq "$rc" 0 "已合併有 --title 要開新 MR：$out"
assert_eq "$out" "$OPSX_TEST_CREATE_URL"
assert_eq "$(updates)" 0 "不能改已合併 MR 431 的描述"
assert_grep '^mr create -R gitlab.example.com/acme/app --source-branch feat/x/mikaela --target-branch main --title fix(x): patch --description # Summary$' "$OPSX_FAKE_LOG"
assert_grep '^mr view 77 -R gitlab.example.com/acme/app -F json$' "$OPSX_FAKE_LOG"
unset OPSX_TEST_GLAB_JSON_BY_IID

# 狀態讀不到：非 0，訊息帶讀狀態的指令與 stderr，不重試、不送描述（D3）
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD"
OPSX_TEST_VIEW_FAIL="401 Unauthorized" run x
[ "$rc" -ne 0 ] || fail "讀狀態失敗要非 0"
printf '%s' "$out" | grep -q 'glab mr view 431' || fail "訊息要帶讀狀態的指令：$out"
printf '%s' "$out" | grep -q '401 Unauthorized' || fail "訊息要帶 stderr：$out"
assert_eq "$(grep -c '^mr view ' "$OPSX_FAKE_LOG")" 1 "讀狀態不重試"
assert_eq "$(updates)" 0 "讀不到狀態不送描述"

# --- 改描述用哪個 forge：看網址形狀（Scenario Outline）---
cd "$R"
forge_row() { # <網址> <期望的寫入行開頭>
  printf '# r\n\n## MR\n%s\n' "$1" > "$C/report.md"
  readback "$OPSX_TEST_GLAB_JSON" description "$GOOD"; readback "$OPSX_TEST_GH_JSON" body "$GOOD"
  run x; assert_eq "$rc" 0 "$1 改描述：$out"
  assert_grep "^$2" "$OPSX_FAKE_LOG"
}
forge_row https://gitlab.example.com/acme/app/-/merge_requests/7 'mr update 7 -R gitlab.example.com/acme/app '
forge_row https://github.com/acme/app/pull/12 'pr edit 12 -R acme/app '
forge_row https://ghe.example.com/acme/app/pull/12 'pr edit 12 -R ghe.example.com/acme/app '
printf '# r\n\n## MR\nhttps://example.com/acme/app/merge/12\n' > "$C/report.md"
run x; [ "$rc" -ne 0 ] || fail "認不得的網址要非 0：$out"
printf '%s' "$out" | grep -q '認不得的 MR 網址' || fail "訊息要說認不得的 MR 網址：$out"
assert_eq "$(wc -l < "$OPSX_FAKE_LOG" | tr -d ' ')" 0 "認不得的網址不呼叫 forge：$(cat "$OPSX_FAKE_LOG")"
rm "$C/report.md"

# --- 開了 MR、讀回失敗仍印網址；開 MR 失敗不印網址 ---
run2() { : > "$OPSX_FAKE_LOG"; out="$("$OPSX_ROOT/bin/opsx" mr-update "$@" 2>"$FX/err")"; rc=$?; err="$(cat "$FX/err")"; }
NEW7="https://gitlab.example.com/acme/app/-/merge_requests/7"
OPSX_TEST_CREATE_URL="$NEW7" OPSX_TEST_VIEW_FAIL="500" run2 x --title t
assert_eq "$out" "$NEW7" "讀回失敗仍印網址"
[ "$rc" -ne 0 ] || fail "讀回失敗要非 0"
printf '%s' "$err" | grep -q 'MR 已開' || fail "stderr 要說 MR 已開：$err"
printf '%s' "$err" | grep -qF "$NEW7" || fail "stderr 要帶網址：$err"
OPSX_TEST_CREATE_URL="$NEW7" OPSX_TEST_FORGE_FAIL="boom" run2 x --title t
assert_eq "$out" "" "開 MR 失敗不印網址"
[ "$rc" -ne 0 ] || fail "開 MR 失敗要非 0"
printf '%s' "$err" | grep -q 'glab mr create' || fail "stderr 要帶 glab mr create：$err"

# --- 自架 GitHub 的 remote 開新 MR：glab mr create 失敗時提示手動開 ---
G="$(mk_repo ghe-app https://ghe.example.com/acme/app.git)"; mk_change "$G" x; printf '%s' "$GOOD" > "$G/openspec/changes/x/mr.md"
cd "$G"
OPSX_TEST_FORGE_FAIL="404 Not Found" run x --title t
[ "$rc" -ne 0 ] || fail "自架 GitHub 開新 MR 失敗要非 0：$out"
printf '%s' "$out" | grep -q '自架 GitHub 不支援開新 MR' || fail "要提示自架 GitHub 不支援開新 MR：$out"
printf '%s' "$out" | grep -q 'report.md 的 ## MR 段' || fail "要說手動開之後寫進 report.md 的 ## MR 段：$out"
# github.com 的 remote 開新 MR 用 gh、不呼叫 glab
cd "$H"; OPSX_TEST_CREATE_URL="https://github.com/acme/app/pull/12"; readback "$OPSX_TEST_GH_JSON" body "$GOOD"
run x --title t; assert_eq "$rc" 0 "github.com 開新 PR：$out"
assert_grep '^pr create -R acme/app ' "$OPSX_FAKE_LOG"
grep -q '^mr ' "$OPSX_FAKE_LOG" && fail "github.com 的 remote 不能呼叫 glab：$(cat "$OPSX_FAKE_LOG")"
echo ok
