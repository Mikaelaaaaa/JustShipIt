#!/usr/bin/env bash
# opsx approve：使用者審過 MR，寫 審過：、記要不要自動合併，讓卡繼續。驗收：specs/user-review-stage「使用者審過才寫得出審過的記號」、specs/post-review-babysit「自動合併只在使用者說要時設」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr glab
export OPSX_FAKE_LOG="$FX/fake.log"; : > "$OPSX_FAKE_LOG"
export OPSX_TEST_GLAB_JSON="$FX/mr.json" OPSX_TEST_HERDR_AGENTS="$FX/agents.json"
export OPSX_USER=mikaela OPSX_DRIVE_MAX=0 OPSX_DRIVE_POLL=0
# coordinate 與 collect 走假的：dispatch 數名額、drive 收工的 kick 都不碰真的
cat > "$FX/fakebin/opsx" <<EOF
#!/usr/bin/env bash
case "\$1" in coordinate|collect) OPSX_FAKE_LOG="$FX/kick.log" exec bash "$OPSX_ROOT/tests/fakes/opsx" "\$@" ;; esac
exec bash "$OPSX_ROOT/bin/opsx" "\$@"
EOF
chmod +x "$FX/fakebin/opsx"
printf '{"repo_paths":{},"cards":[],"errors":[],"orphans":[]}\n' > "$FX/collect-empty.json"; export OPSX_TEST_COLLECT_JSON="$FX/collect-empty.json"

R="$(mk_repo Acmecorp-CS "$FX/no-remote.git")"; C="$R/openspec/changes/x"
git -C "$R" branch -M main; mk_change "$R" x
git -C "$R" commit -q --allow-empty -m "feat: x"; SHA="$(git -C "$R" rev-parse HEAD)"; git -C "$R" checkout -q main
printf 'kind: dev\n' >> "$C/.openspec.yaml"; printf -- '- [x] 1.1 x\n' > "$C/tasks.md"
printf '[repos]\n"Acmecorp-CS" = "acmecorp-ai"\n' > "$OPSX_STATE_DIR/workspaces.toml"
printf '# map\n' > "$C/logic-map.md"
PD="${OPSX_STATE_DIR}-protected"
cd "$R"

report() { # [## MR 網址後面的行] [邏輯表行]
  printf '# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/Acmecorp-CS/-/merge_requests/7 · auto-merge: no\n%b\n## 邏輯表\n%s\n\n## 給使用者審\n看這支\n' "${1:-}" "${2:-openspec/changes/x/logic-map.md · abc1234}" > "$C/report.md"
}
mr() { printf '{"state":"%s","draft":false,"has_conflicts":false,"sha":%s,"head_pipeline":{"status":"running"},"unresolved_discussions_count":0}' "${1:-opened}" "${2-\"$SHA\"}" > "$OPSX_TEST_GLAB_JSON"; }
agents() { printf '{"id":"cli:agent:list","result":{"agents":[%s],"type":"agent_list"}}' "${1:-}" > "$OPSX_TEST_HERDR_AGENTS"; }
entry() { printf '{"Acmecorp-CS/x":%s}' "$1" > "$OPSX_STATE_DIR/dispatch.json"; }
REAPED='{"mode":"autopilot","pane":"p4","agent":"claude","kind":"dev","grants":[],"reaped_at":"2026-12-16T10:00:00+08:00"}'
reset() { report "$@"; mr; agents; entry "$REAPED"; rm -rf "$PD" "$C/decisions.tsv"; : > "$OPSX_FAKE_LOG"; }

# --- 審過後卡繼續：pane 已關的卡重新起 pane，從下一站開始 ---
reset
out="$(opsx approve x --sha "$SHA" 2>&1)"; assert_eq "$?" 0 "approve: $out"
assert_grep "^審過：$SHA 20[0-9-]*T" "$C/report.md"
assert_eq "$(opsx log x 測試 同步 x >/dev/null 2>&1; grep -c $'你\t已允許\t審過' "$C/decisions.tsv")" 1 "decisions 要有一列：$(cat "$C/decisions.tsv")"
assert_grep '^agent start x ' "$OPSX_FAKE_LOG"
assert_grep '^agent prompt x /opsx-workflow:babysit x$' "$OPSX_FAKE_LOG"
assert_not_grep '^pane close' "$OPSX_FAKE_LOG"   # 收掉的 pane id 可能已經是別人的
assert_eq "$(jq -r '."Acmecorp-CS/x" | .mode + " " + .agent + " " + (has("reaped_at") | tostring)' "$OPSX_STATE_DIR/dispatch.json")" "autopilot claude false" "沿用原本的 agent 與模式"
# 沒說要自動合併就不記 auto_merge；重派照 D8 會在受保護位置記卡模式
assert_eq "$(jq -r '."Acmecorp-CS/x" | (has("auto_merge") | tostring) + " " + .mode' "$PD/authz.json")" "false autopilot" "不記自動合併：$(cat "$PD/authz.json")"
git -C "$R" worktree remove --force "$R/.claude/worktrees/x"

# --- 使用者裁了要改的：有沒勾的 task，從 apply 開始 ---
reset; printf -- '- [x] 1.1 x\n- [ ] 2.1 改 y\n' > "$C/tasks.md"
out="$(opsx approve x --sha "$SHA" 2>&1)"; assert_eq "$?" 0 "有 task 也能核准: $out"
assert_grep '^agent prompt x /opsx-workflow:apply x$' "$OPSX_FAKE_LOG"
printf -- '- [x] 1.1 x\n' > "$C/tasks.md"; git -C "$R" worktree remove --force "$R/.claude/worktrees/x"

# --- pane 還在：不另開，直接送下一站。舊的 審過、審後 換成新的一行 ---
reset '審過：1111111 2026-12-01T10:00:00+08:00\n審後：2222222 · 已問\n'
entry '{"mode":"interactive","pane":"p4","agent":"claude","kind":"dev","grants":[]}'; agents '{"agent":"claude","pane_id":"p4","agent_status":"idle"}'
out="$(opsx approve x --sha "$SHA" 2>&1)"; assert_eq "$?" 0 "pane 還在: $out"
assert_eq "$(grep -c '^審過：\|^審後：' "$C/report.md")" 1 "舊的核准換掉：$(cat "$C/report.md")"
assert_grep '^agent prompt x /opsx-workflow:babysit x$' "$OPSX_FAKE_LOG"
assert_not_grep '^agent start' "$OPSX_FAKE_LOG"

# --- 沒派過的卡：只寫記號，說下一站 ---
reset; printf '{}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx approve x --sha "$SHA" 2>&1)"; assert_eq "$?" 0 "沒派過: $out"
case "$out" in *"/opsx-workflow:babysit x"*) ;; *) fail "要說下一站：$out" ;; esac
assert_not_grep '^agent \(start\|prompt\)' "$OPSX_FAKE_LOG"

# --- 不該核准時拒絕（Scenario Outline） ---
refused() { # <訊息> <說明> [在哪個目錄跑] [OPSX_CARD]
  cp "$C/report.md" "$FX/report.before"
  out="$(cd "${3:-$R}" && OPSX_CARD="${4:-}" opsx approve x --repo "$R" ${5:-} 2>&1)" && fail "$2 要拒絕：$out"
  case "$out" in *"$1"*) ;; *) fail "$2 的訊息要含「$1」：$out" ;; esac
  cmp -s "$C/report.md" "$FX/report.before" || fail "$2：report.md 不該變"
  assert_not_grep '^agent \(start\|prompt\)' "$OPSX_FAKE_LOG"
}
reset; refused 只有使用者或協調者 "派出去的卡的 pane（OPSX_CARD）" "$R" x
git -C "$R" worktree add -q "$R/.claude/worktrees/x" feat/x/mikaela
refused 只有使用者或協調者 "派出去的卡的 worktree" "$R/.claude/worktrees/x"
git -C "$R" worktree remove --force "$R/.claude/worktrees/x"
reset; printf '# report\n\n## MR\n' > "$C/report.md"; refused "沒有 MR" "卡沒有 MR"
reset '' '產表失敗：fetch 失敗'; refused 邏輯表 "邏輯表還沒產好"
reset; rm "$C/logic-map.md"; refused 邏輯表 "邏輯表的檔案不見了"; printf '# map\n' > "$C/logic-map.md"
reset; refused "${SHA:0:7}" "沒說看的是哪一版，要印出目前版本"; refused "--sha ${SHA:0:7}" "要印出照著跑的指令"
reset; mr merged; refused 已合併 "MR 已經合併"
reset; mr opened null; refused 查不到 "forge 沒回 MR head"
reset; mr opened '"0123456789012345678901234567890123456789"'; refused 查不到 "本機沒有那個 commit" "$R" "" "--sha 0123456"
reset; mr closed; refused 已關閉 "MR 已關閉"
reset; perl -0pi -e "s{\n## 給使用者審\n.*}{}s" "$C/report.md"; refused 給使用者審 "給使用者審的訊息還沒寫"
reset; refused 又推了新的版本 "使用者看的不是現在的版本" "$R" "" "--sha 1234567"
reset; refused "--sha" "--sha 不是 commit" "$R" "" "--sha main"
reset; out="$(opsx approve x --sha "${SHA:0:7}" 2>&1)"; assert_eq "$?" 0 "看的就是現在的版本: $out"
git -C "$R" worktree remove --force "$R/.claude/worktrees/x"

# --- 自動合併：說要才設（Scenario Outline）。--show 印現在的核准 ---
auto() { opsx approve x --show 2>&1 | sed -n 's/^自動合併：//p'; }
live() { reset "$@"; entry '{"mode":"interactive","pane":"p4","agent":"claude","kind":"dev","grants":[]}'; agents '{"agent":"claude","pane_id":"p4","agent_status":"idle"}'; }
live; opsx approve x --sha "$SHA" --auto-merge >/dev/null 2>&1 || fail "--auto-merge"
assert_eq "$(jq -r '."Acmecorp-CS/x".auto_merge' "$PD/authz.json")" "$SHA" "授權記在受保護位置，綁審過的版本"
assert_eq "$(auto)" 要
# 行為變了（審後 已問）就不算授權，重新核准時沒說要就是不要
printf '%s\n' "$(sed "s/^審過：.*/&\n審後：9f8e7d6 · 已問/" "$C/report.md")" > "$C/report.md"
assert_eq "$(auto)" 不要 "行為變了取消自動合併"
# 之後又推、行為沒變或照裁示：取消過的不會自己回來
cp "$C/report.md" "$FX/asked.md"
for word in 沒變 照裁示; do
  perl -pe "s{^(審後：9f8e7d6 · 已問)\$}{\$1\n審後：8e7d6c5 · $word}" "$FX/asked.md" > "$C/report.md"; assert_grep "^審後：8e7d6c5 · $word" "$C/report.md"
  assert_eq "$(auto)" 不要 "已問之後 $word"
done
opsx approve x --sha "$SHA" >/dev/null 2>&1 || fail "重新核准"
assert_eq "$(auto)" 不要 "重新核准沒說要就是不要"
live; opsx approve x --sha "$SHA" --no-auto-merge >/dev/null 2>&1 || fail "--no-auto-merge"; assert_eq "$(auto)" 不要
live; opsx approve x --sha "$SHA" >/dev/null 2>&1 || fail "不在終端機"; assert_eq "$(auto)" 不要 "不在終端機、沒帶選項"
live; assert_eq "$(opsx approve x --show | head -1)" "審過：還沒" "還沒核准"
# 受保護位置寫不進去：整個不核准
live; mkdir -p "$PD"; chmod 500 "$PD"; cp "$C/report.md" "$FX/report.before"
opsx approve x --sha "$SHA" --auto-merge >/dev/null 2>&1 && fail "受保護位置唯讀要非零退出"
chmod 700 "$PD"; cmp -s "$C/report.md" "$FX/report.before" || fail "沒記到授權就不寫審過"
# GitHub 不設自動合併，照樣核准
live; printf '# report\n\n## MR\nhttps://github.com/acme/x/pull/7\n\n## 邏輯表\nopenspec/changes/x/logic-map.md · abc1234\n\n## 給使用者審\n看這支\n' > "$C/report.md"
use_fakes gh; export OPSX_TEST_GH_JSON="$FX/gh.json"
printf '{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","headRefOid":"%s","statusCheckRollup":[]}' "$SHA" > "$OPSX_TEST_GH_JSON"
out="$(opsx approve x --sha "$SHA" --auto-merge 2>&1)"; assert_eq "$?" 0 "GitHub: $out"
case "$out" in *GitHub*不設*) ;; *) fail "要說 GitHub 不設：$out" ;; esac
assert_eq "$(auto)" 不要
echo ok
