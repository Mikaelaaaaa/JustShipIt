#!/usr/bin/env bash
# Stop hook 對晚答決定題的卡：要開 MR 的卡推 review 不推 pr；擋滿三次後開「卡在接 /review」；這個提醒在 report.md 重寫後才答不送回 review。
# 驗收：openspec/changes/stop-gate-late-review-tests/specs/review-late-gate-answer/spec.md
# 時間都是 lib.sh 的 TZ（Asia/Taipei）：touch -t 202612301226.35 就是 12:26:35+08:00
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
H="$OPSX_ROOT/hooks"
export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"
STOP_STATE="$OPSX_STATE_DIR/stop-chain"
# 退出碼寫進 $FX/sg.rc：放行與擋停都是 exit 0，非 0 是 hook 當掉（exit 2 在 Claude Code 是擋停），空輸出不能當成放行
sg() { local rc=0; printf '{"cwd":"%s","stop_hook_active":false}' "$R" | bash "$H/openspec-stop-gate.sh" 2>/dev/null || rc=$?; printf '%s' "$rc" > "$FX/sg.rc"; }
sg_ok() { assert_eq "$(cat "$FX/sg.rc")" 0 "hook 退出碼要是 0：$1"; }
reason() { printf '%s' "$1" | jq -r '.reason // ""'; }
decision() { printf '%s' "$1" | jq -r '.decision // ""'; }
# <卡名> <workplan 的 mr 欄位行，空字串就不寫>
setup_card() {
  C="$R/openspec/changes/$1"; mk_change "$R" "$1"
  { printf 'features:\n  - name: f\n    prs:\n      - name: %s\n        branch: feat/%s/mikaela\n        status: pending\n' "$1" "$1"
    [ -z "$2" ] || printf '        %s\n' "$2"
    printf '        changes:\n          - name: %s\n            status: pending\n' "$1"
  } > "$R/openspec/workplan.yaml"
  printf 'schema: opsx\ncreated: 2026-12-30\nkind: chore\n' > "$C/.openspec.yaml"
  printf '## 1. x\n\n- [x] 1.1 改 `openspec/specs/foo/spec.md`\n  - 驗收：R\n  - 測試：無 · 文件\n' > "$C/tasks.md"
  printf '{"phase":"review","step":2,"total":2,"label":"x","tests":"green","at":"2026-12-30T12:26:35+08:00"}' > "$C/status.json"
  mkdir -p "$R/openspec/specs/foo"; printf '# foo\n' > "$R/openspec/specs/foo/spec.md"
}
late_gate() { # <id> <opened_at 時分秒> <answered_at 時分秒>
  printf '## %s\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T%s+08:00\n問題: D1 要不要改？\nanswer: 協調者判斷：改 D1\nanswered_at: 2026-12-30T%s+08:00\n' "$1" "$2" "$3"
}

# 要開 MR 的卡：確認行是 HEAD，「report.md 之後又有新 commit」那一關不擋，原因只會是晚答那一句
R="$(mk_repo Lateme git@gitlab.example.com:acmecorp/Lateme.git)"
git -C "$R" update-ref refs/remotes/origin/main HEAD
setup_card lateme ""
# commit 時間固定在兩個 report.md 時間（12:26:35、12:29:38）之後：hook 只在 commit 晚於 report.md 時才比確認行，
# 用掛鐘時間的話，時鐘較早的機器上「不含新 commit 那一句」的斷言就驗不到東西
GIT_COMMITTER_DATE=2026-12-30T12:30:00+08:00 git -C "$R" commit -q --allow-empty -m code
printf '# report\n\n確認: %s\n\n### 待修（範圍內）\n\n### 範圍外\n' "$(git -C "$R" rev-parse HEAD)" > "$C/report.md"
late_gate d1-scope 12:25:51 12:27:40 > "$C/gates.md"
touch -t 202612301226.35 "$C/report.md"

# 正例：要開 MR 的卡晚答，Stop hook 推 review 不推 pr
rm -rf "$STOP_STATE"
out="$(sg)"; sg_ok "要開 MR 的卡晚答"
assert_eq "$(decision "$out")" block "要開 MR 的卡晚答要擋停"
case "$(reason "$out")" in *"下一站是 /opsx-workflow:review"*) ;; *) fail "要開 MR 的卡晚答要推 review：$out" ;; esac
case "$(reason "$out")" in */opsx-workflow:pr*) fail "要開 MR 的卡晚答不該推 pr：$out" ;; esac
case "$(reason "$out")" in *"在 report.md 之後又有新 commit"*) fail "確認行是 HEAD，原因不該是新 commit 那一句：$out" ;; esac

# 反例：report.md 重寫後（晚於 answered_at）推 pr
touch -t 202612301229.38 "$C/report.md"
rm -rf "$STOP_STATE"
out="$(sg)"; sg_ok "report.md 重寫後"
assert_eq "$(decision "$out")" block "report.md 重寫後要擋停"
case "$(reason "$out")" in *"下一站是 /opsx-workflow:pr"*) ;; *) fail "report.md 重寫後要推 pr：$out" ;; esac

# 擋滿的 Background：mr: none 卡，確認行對得上點名檔，d1-scope 晚答，擋停計數 0
R="$(mk_repo Latecap git@gitlab.example.com:acmecorp/Latecap.git)"
git -C "$R" update-ref refs/remotes/origin/main HEAD
setup_card latecap "mr: none"
printf '# report\n\n確認: %s\n\n### 待修（範圍內）\n\n### 範圍外\n' "$(bash "$OPSX_ROOT/bin/opsx" content-hash latecap --repo "$R")" > "$C/report.md"
late_gate d1-scope 12:25:51 12:27:40 > "$C/gates.md"
touch -t 202612301226.35 "$C/report.md"
COUNT="$STOP_STATE/Latecap-latecap"
rm -rf "$STOP_STATE"

# 正例：連停四次，前三次擋停推 review，第四次開「卡在接 /review #1」並放行
out="$(sg)"; sg_ok "第 1 次停"; assert_eq "$(decision "$out")" block "晚答卡第 1 次停要擋"
case "$(reason "$out")" in */opsx-workflow:review*) ;; *) fail "晚答卡第 1 次停要推 review：$out" ;; esac
out="$(sg)"; sg_ok "第 2 次停"; assert_eq "$(decision "$out")" block "晚答卡第 2 次停要擋"
case "$(reason "$out")" in */opsx-workflow:review*) ;; *) fail "晚答卡第 2 次停要推 review：$out" ;; esac
out="$(sg)"; sg_ok "第 3 次停"; assert_eq "$(decision "$out")" block "晚答卡第 3 次停要擋"
case "$(reason "$out")" in */opsx-workflow:review*) ;; *) fail "晚答卡第 3 次停要推 review：$out" ;; esac
out="$(sg)"; sg_ok "第 4 次停放行"; assert_eq "$out" "" "晚答卡第 4 次停要放行"
assert_eq "$(grep -c '^## 卡在接 /review #1$' "$C/gates.md")" 1 "擋滿後要開「卡在接 /review #1」"
assert_eq "$(awk '/^## /{cur = ($0 == "## 卡在接 /review #1")} cur && /^status:/{print $2}' "$C/gates.md")" open "「卡在接 /review #1」要是 open"

# 反例：「卡在接 /review #1」開著時再停放行，不寫第二個
out="$(sg)"; sg_ok "卡在接開著時放行"; assert_eq "$out" "" "「卡在接 /review」開著時要放行"
assert_eq "$(grep -c '^## 卡在接 /review' "$C/gates.md")" 1 "「卡在接 /review」開著時不寫第二個"

# 正例：答了之後照擋一次，計數是 0
sed -i.bak 's/^status: open$/status: answered/' "$C/gates.md"; rm -f "$C/gates.md.bak"
out="$(sg)"; sg_ok "卡在接答了之後"; assert_eq "$(decision "$out")" block "「卡在接 /review」答了之後照擋"
case "$(reason "$out")" in */opsx-workflow:review*) ;; *) fail "「卡在接 /review」答了之後推 review：$out" ;; esac
assert_eq "$(cut -d' ' -f2 "$COUNT")" 0 "「卡在接 /review」答了之後那一次不計次"

# 反例：「卡在接 /review #1」開在舊 report.md 之後、新 report.md 之前，答在新 report.md 之後：推 archive，不送回 review。
# hook 寫的 opened_at 是當下時間，排不出先後，這裡手寫固定時間
{ late_gate d1-scope 12:25:51 12:27:40; printf '\n'; late_gate '卡在接 /review #1' 12:28:00 12:30:00; } > "$C/gates.md"
touch -t 202612301229.38 "$C/report.md"
rm -rf "$STOP_STATE"
out="$(sg)"; sg_ok "卡住提醒晚答"
assert_eq "$(decision "$out")" block "卡住提醒晚答時要擋停"
case "$(reason "$out")" in */opsx-workflow:archive*) ;; *) fail "卡住提醒在 report.md 重寫後才答要推 archive：$out" ;; esac
case "$(reason "$out")" in */opsx-workflow:review*) fail "卡住提醒在 report.md 重寫後才答不該送回 review：$out" ;; esac

# 正例：同樣時間順序、只改 id 的一般決定題照舊送回 review（證明上一個 archive 是排除規則造成的，不是時間寫錯）
{ late_gate d1-scope 12:25:51 12:27:40; printf '\n'; late_gate d2-later 12:28:00 12:30:00; } > "$C/gates.md"
rm -rf "$STOP_STATE"
out="$(sg)"; sg_ok "一般決定題晚答"
assert_eq "$(decision "$out")" block "一般決定題晚答要擋停"
case "$(reason "$out")" in */opsx-workflow:review*) ;; *) fail "一般決定題同樣時間順序要送回 review：$out" ;; esac

echo "stop-gate-late-review ok"
