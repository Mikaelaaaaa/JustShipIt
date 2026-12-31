#!/usr/bin/env bash
# Stop hook 與無 MR 收尾：workplan mr: none、branch 沒有 commit 的卡 review 完要被推去 /archive；workplan 已 merged 的卡照舊放行。
# 驗收：openspec/changes/agent-20261116-1405-2/specs/no-mr-archive/spec.md「Stop hook 推無 MR 的卡去 archive」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
H="$OPSX_ROOT/hooks"
export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"

R="$(mk_repo Acmecorp-AI git@gitlab.example.com:acmecorp/Acmecorp-AI.git)"
git -C "$R" update-ref refs/remotes/origin/main HEAD
C="$R/openspec/changes/docs"; mk_change "$R" docs
printf 'schema: opsx\ncreated: 2026-11-16\nkind: chore\n' > "$C/.openspec.yaml"
printf '## 1. x\n\n- [x] 1.1 a\n  - 驗收：R\n  - 測試：無 · 文件\n' > "$C/tasks.md"
printf '{"phase":"review","step":2,"total":2,"label":"x","tests":"green","at":"2026-11-16T14:00:00+08:00"}' > "$C/status.json"
printf '# report\n\n### 待修（範圍內）\n\n### 範圍外\n' > "$C/report.md"
workplan() { # <status> <mr 欄位行，空字串就不寫>
  { printf 'features:\n  - name: f\n    prs:\n      - name: docs\n        branch: feat/docs/mikaela\n        status: %s\n' "$1"
    [ -z "$2" ] || printf '        %s\n' "$2"
    printf '        changes:\n          - name: docs\n            status: pending\n'
  } > "$R/openspec/workplan.yaml"
}
STOP_STATE="$OPSX_STATE_DIR/stop-chain"
sg() { printf '{"cwd":"%s","stop_hook_active":false}' "$R" | bash "$H/openspec-stop-gate.sh" 2>/dev/null; true; }
reason() { printf '%s' "$1" | jq -r '.reason // ""'; }

# 正例：無 MR 的卡停下時被推去 archive
workplan pending "mr: none"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in */opsx-workflow:archive*) ;; *) fail "無 MR 的卡要被推去 /opsx-workflow:archive：$out" ;; esac

# 反例：無 MR 的卡有 open 的 decision gate 時放行
printf '## q\ntype: decision\nstatus: open\n問題: 選哪個？\n' > "$C/gates.md"
rm -rf "$STOP_STATE"
assert_eq "$(sg)" "" "有 open gate 要放行"
rm -f "$C/gates.md"

# 反例：workplan 已 merged 的卡（沒有 mr 欄位）停下時放行
workplan merged ""; rm -rf "$STOP_STATE"
assert_eq "$(sg)" "" "workplan merged 的 archive 站照舊放行"

# 驗收 openspec/changes/agent-20261116-1640/specs/no-mr-archive/spec.md「worktree 快轉到新 main 後仍推去 archive」
# worktree（已在 feat/docs/mikaela）快轉到 report 之後才有的 main commit：branch 與 origin/main 同一個 commit，沒有自己的 commit
touch -t 202601010000 "$C/report.md"
git -C "$R" commit -q --allow-empty -m newer-main
git -C "$R" update-ref refs/remotes/origin/main HEAD
workplan pending "mr: none"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in */opsx-workflow:archive*) ;; *) fail "快轉到新 main 後要推去 archive：$out" ;; esac
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) fail "快轉到新 main 不該要求重審：$out" ;; esac

# 反例：沒標 mr 的卡（下一站 pr）在 report 後有新 commit，照舊要求重審
workplan pending ""; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) ;; *) fail "pr 站在 report 後有新 commit 要求重審：$out" ;; esac
case "$(reason "$out")" in *perl*) fail "perl 可用時訊息不該提 perl：$out" ;; esac

# 驗收 openspec/changes/mr-cache-tests-strength/specs/stop-gate/spec.md「沒有 perl 時放行並記下缺 perl」
# 沒有 perl 時 grant gate 擋掉每個 Bash，agent 裝不了 perl：放行，停住紀錄點名 perl
NOPERL="$OPSX_STATE_DIR/noperl"; mkdir -p "$NOPERL"; printf '#!/bin/sh\nexit 127\n' > "$NOPERL/perl"; chmod +x "$NOPERL/perl"
# 協調者的 channel 在：收到的行記成 `channel t1 <一行>` 進 $CL（tests/fake_channel.py）
CL="$FX/coord.log"; : > "$CL"
fake_channel "$OPSX_STATE_DIR/coordinator-channel.json" "$CL" "$FX/chan-mode"
sg_noperl() { printf '{"cwd":"%s","stop_hook_active":false}' "$R" | PATH="$NOPERL:$PATH" OPSX_FAKE_LOG="$CL" OPSX_TEST_COORDINATOR_UP=1 bash "$H/openspec-stop-gate.sh" 2>/dev/null; true; }
# 先種一筆擋停計數：放行後要清掉，perl 回來後不會提早撞到上限
rm -rf "$STOP_STATE" "$OPSX_STATE_DIR/stop-said"; mkdir -p "$STOP_STATE"; printf 'review 2 - x\n' > "$STOP_STATE/Acmecorp-AI-docs"
assert_eq "$(sg_noperl)" "" "沒有 perl 時要放行"
grep -q perl "$OPSX_STATE_DIR"/stop-said/*-docs || fail "沒有 perl 時停住紀錄要點名 perl：$(cat "$OPSX_STATE_DIR"/stop-said/*-docs 2>/dev/null)"
assert_no_file "$STOP_STATE/Acmecorp-AI-docs"
assert_eq "$(grep -c '^channel t1 \[docs\] 停住：perl 跑不起來（退出碼 127）' "$CL" || true)" 1 "沒有 perl 要通知協調者一次：$(cat "$CL")"
assert_eq "$(sg_noperl)" "" "沒有 perl 時第二次停也放行"
assert_eq "$(grep -c '^channel t1 \[docs\] 停住：perl 跑不起來（退出碼 127）' "$CL" || true)" 1 "同一行不重送：$(cat "$CL")"

# 驗收 同上 spec「perl 不能執行時放行並記下退出碼」：退出碼不是 0、1 的都是讀不到時間，不當成 report.md 剛被刪
BADPERL="$OPSX_STATE_DIR/badperl"; mkdir -p "$BADPERL"; printf '#!/bin/sh\nexit 126\n' > "$BADPERL/perl"; chmod +x "$BADPERL/perl"
rm -rf "$STOP_STATE" "$OPSX_STATE_DIR/stop-said"
assert_eq "$(PATH="$BADPERL:$PATH" sg)" "" "perl 不能執行時要放行"
grep -q '退出碼 126' "$OPSX_STATE_DIR"/stop-said/*-docs || fail "perl 不能執行時停住紀錄要寫退出碼：$(cat "$OPSX_STATE_DIR"/stop-said/*-docs 2>/dev/null)"

# 驗收 同上 spec「report.md 剛被刪時當成時間 0」：perl 在、讀 report.md 失敗（回 1），照舊當 0、叫重跑 review
GONEBIN="$OPSX_STATE_DIR/report-gone"; mkdir -p "$GONEBIN"
printf '#!/bin/sh\ncase "$*" in *report.md*) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v perl)" > "$GONEBIN/perl"; chmod +x "$GONEBIN/perl"
rm -rf "$STOP_STATE"
out="$(PATH="$GONEBIN:$PATH" sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) ;; *) fail "report.md 剛被刪時當成 0、要求重審：$out" ;; esac
case "$(reason "$out")" in *perl*) fail "perl 可用時訊息不該提 perl：$out" ;; esac

# 反例（D11）：workplan 的 branch 沒有自己的 commit（站仍是 archive），但 session 的 HEAD 在另一個 branch 上有 report 之後的 commit → 照舊要求重審
git -C "$R" checkout -q -b feat/docs/other
git -C "$R" commit -q --allow-empty -m unreviewed
workplan pending "mr: none"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) ;; *) fail "HEAD 有 report 之後的自己的 commit 要求重審：$out" ;; esac

# 驗收 design D8「有 MR 的卡不讀 report 時間」：有 MR 時沒有 perl 也不會因為讀 report 時間而放行
printf '#!/bin/sh\nexit 1\n' > "$NOPERL/gh"; chmod +x "$NOPERL/gh"
printf '# report\n\n## MR\nhttps://github.com/acmecorp/Acmecorp-AI/pull/7\n\n### 待修（範圍內）\n\n### 範圍外\n' > "$C/report.md"
rm -rf "$STOP_STATE" "$OPSX_STATE_DIR/stop-said"
sg_noperl >/dev/null
grep -q '讀不到 report.md' "$OPSX_STATE_DIR"/stop-said/*-docs 2>/dev/null && fail "有 MR 的卡不該讀 report 時間：$(cat "$OPSX_STATE_DIR"/stop-said/*-docs)"

# 驗收 openspec/changes/spec-card-archive-mechanisms/subs/confirm-content-hash/specs/stop-gate/spec.md「mr: none 卡的 review 確認看點名檔的內容」
R="$(mk_repo Specco git@gitlab.example.com:acmecorp/Specco.git)"
git -C "$R" update-ref refs/remotes/origin/main HEAD
git -C "$R" branch feat/code-card/mikaela
C="$R/openspec/changes/spec-only"; mk_change "$R" spec-only
printf 'features:\n  - name: f\n    prs:\n      - name: spec-only\n        branch: feat/spec-only/mikaela\n        status: pending\n        mr: none\n        changes:\n          - name: spec-only\n            status: pending\n      - name: code-card\n        branch: feat/code-card/mikaela\n        status: pending\n        changes:\n          - name: code-card\n            status: pending\n' > "$R/openspec/workplan.yaml"
printf 'schema: opsx\ncreated: 2026-12-23\nkind: chore\n' > "$C/.openspec.yaml"
# 同一個檔點名兩次只算一次；路徑後面接的標點不算進路徑
printf '## 1. x\n\n- [x] 1.1 改 `openspec/specs/foo/spec.md`\n  - 驗收：openspec/specs/foo/spec.md.\n  - 測試：無 · 文件\n' > "$C/tasks.md"
printf '{"phase":"review","step":2,"total":2,"label":"x","tests":"green","at":"2026-12-23T14:00:00+08:00"}' > "$C/status.json"
mkdir -p "$R/openspec/specs/foo"
printf '# foo\n' > "$R/openspec/specs/foo/spec.md"
# 照 design 的算法獨立算：每個點名檔一行「路徑<TAB>git hash-object」，整串再 hash-object
spec_hash() { printf 'openspec/specs/foo/spec.md\t%s\n' "$(git hash-object --no-filters "$R/openspec/specs/foo/spec.md")" | git hash-object --stdin; }
confirm_report() { printf '# report\n\n確認: %s\n\n### 待修（範圍內）\n\n### 範圍外\n' "$1" > "$C/report.md"; }

# opsx content-hash 跟 hook 用同一份實作，印出的要等於上面獨立算的
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$(spec_hash)" "opsx content-hash 印 content:<雜湊>"

# 點名的是目錄（例如說明文字裡的 openspec/changes/）不是檔：不算進雜湊，也不算讀不到
cp "$C/tasks.md" "$C/tasks.md.bak"
printf '  - 備註：archive 會搬到 openspec/changes/ 底下\n' >> "$C/tasks.md"
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$(spec_hash)" "點名的目錄不算進雜湊"
mv "$C/tasks.md.bak" "$C/tasks.md"

# 正例：確認後規格沒改就放行
confirm_report "content:$(spec_hash)"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) fail "規格沒改不該要求重審：$out" ;; esac
case "$(reason "$out")" in */opsx-workflow:archive*) ;; *) fail "規格沒改照舊推去 archive：$out" ;; esac

# 正例：確認後規格又改就要求重跑 review（沒有 commit，不能靠 commit 時間判）
printf 'one more line\n' >> "$R/openspec/specs/foo/spec.md"
rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) ;; *) fail "確認後規格改了要求重審：$out" ;; esac

# R4.1（D21）：點名的檔被刪掉時，雜湊照樣算得出（那一行是「路徑<TAB>missing」），跟刪前不同，要求重跑 review 一次；
# review 用新雜湊寫確認行後放行
confirm_report "content:$(spec_hash)"
rm -f "$R/openspec/specs/foo/spec.md"
rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) ;; *) fail "點名的檔被刪要求重審：$out" ;; esac
gone_hash="$(printf 'openspec/specs/foo/spec.md\tmissing\n' | git hash-object --stdin)"
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$gone_hash" "被刪的檔以 路徑<TAB>missing 算進雜湊"
confirm_report "content:$gone_hash"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) fail "確認過刪掉後的狀態不該再要求重審：$out" ;; esac
printf '# foo\n' > "$R/openspec/specs/foo/spec.md"
# 反例：檔在但讀不了時算不出，退出 1、stderr 有路徑，Stop hook 要求重審
chmod 000 "$R/openspec/specs/foo/spec.md"
rc=0; bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" > "$FX/ch.out" 2> "$FX/ch.err" || rc=$?
assert_eq "$rc" 1 "檔在但讀不了退出 1"
assert_grep 'openspec/specs/foo/spec.md' "$FX/ch.err"
rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) ;; *) fail "點名的檔讀不了要求重審：$out" ;; esac
chmod 644 "$R/openspec/specs/foo/spec.md"

# 反例（R15.1，D34）：抽路徑的 perl 跑不起來時算不出，不當成沒點名檔：退出 1、寫明抽取失敗，Stop hook 要求重審
mkdir -p "$FX/noperl"
REAL_PERL="$(command -v perl)"
printf '#!/usr/bin/env bash\ncase " $* " in *" -CSD "*) echo "perl: 壞掉了" >&2; exit 2 ;; esac\nexec "%s" "$@"\n' "$REAL_PERL" > "$FX/noperl/perl"
chmod +x "$FX/noperl/perl"
confirm_report "content:$(spec_hash)"
rc=0; PATH="$FX/noperl:$PATH" bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" > "$FX/ch.out" 2> "$FX/ch.err" || rc=$?
assert_eq "$rc" 1 "perl 跑不起來時退出 1"
assert_grep '抽不出' "$FX/ch.err"
! grep -q '沒點名' "$FX/ch.err" || fail "perl 跑不起來不能說成沒點名：$(cat "$FX/ch.err")"
rm -rf "$STOP_STATE"
out="$(PATH="$FX/noperl:$PATH" sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) ;; *) fail "perl 跑不起來要求重審：$out" ;; esac

# 反例（R1.6）：mr: none 卡點名了 openspec 檔，report.md 卻沒有 content 確認行，或寫成 sha：規格改了也看不出來，要求重跑 review
confirm_report "$(git -C "$R" rev-parse HEAD)"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) ;; *) fail "mr: none 卡確認行是 sha 要求重審：$out" ;; esac
printf '# report\n\n### 待修（範圍內）\n\n### 範圍外\n' > "$C/report.md"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) ;; *) fail "mr: none 卡沒有確認行要求重審：$out" ;; esac
# 待修還有項目、R task 都勾了：送 review 跑確認 pass，不回 apply，也不以內容雜湊要求重審（review 這時本來就不寫確認行）
printf '# report\n\n### 待修（範圍內）\n- openspec/specs/foo/spec.md:1 x · task R1.1\n\n### 範圍外\n' > "$C/report.md"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"跑確認 pass"*) ;; *) fail "待修有項目、tasks 全勾時要送 review 確認 pass：$out" ;; esac
case "$(reason "$out")" in *"openspec 檔在 review 確認之後改過"*) fail "待修有項目時不該說成確認後內容改過：$out" ;; esac

# 正例（R1.7）：tasks.md 點名本卡的 report.md、status.json、decisions.tsv、gates.md 時，這些檔不算進雜湊
cp "$C/tasks.md" "$C/tasks.md.bak"
printf '  - 備註：結果記進 openspec/changes/spec-only/report.md、openspec/changes/spec-only/status.json、openspec/changes/spec-only/decisions.tsv、openspec/changes/spec-only/gates.md\n' >> "$C/tasks.md"
: > "$C/decisions.tsv"; : > "$C/gates.md"
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$(spec_hash)" "review 會寫的檔不算進雜湊"
confirm_report "content:$(spec_hash)"; printf 'x\n' >> "$C/decisions.tsv"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) fail "寫進確認行與 decisions.tsv 後不該要求重審：$out" ;; esac
mv "$C/tasks.md.bak" "$C/tasks.md"; rm -f "$C/decisions.tsv" "$C/gates.md"

# R6.1（D24）：tasks.md 點名 openspec/workplan.yaml 時它算進雜湊，確認後改了依賴順序就要重審
cp "$C/tasks.md" "$C/tasks.md.bak"; cp "$R/openspec/workplan.yaml" "$FX/workplan.bak"
printf '  - 備註：調 openspec/workplan.yaml 的依賴順序\n' >> "$C/tasks.md"
wp_hash="$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)"
[ "$wp_hash" != "content:$(spec_hash)" ] || fail "workplan.yaml 要算進雜湊：$wp_hash"
confirm_report "$wp_hash"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) fail "確認後 workplan.yaml 沒改不該重審：$out" ;; esac
printf '# 調了順序\n' >> "$R/openspec/workplan.yaml"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) ;; *) fail "確認後改了 workplan.yaml 要重審：$out" ;; esac
cp "$FX/workplan.bak" "$R/openspec/workplan.yaml"; mv "$C/tasks.md.bak" "$C/tasks.md"

# R10.1（D27）：是不是無 MR 卡只看 workplan 的 mr: none；本地沒有主線時照樣比對內容確認行
confirm_report "content:$(spec_hash)"; git -C "$R" update-ref -d refs/remotes/origin/main; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"openspec 檔在 review 確認之後改過"*) fail "沒有主線、規格沒改不該要求重審：$out" ;; esac
printf 'one more line\n' >> "$R/openspec/specs/foo/spec.md"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"openspec 檔在 review 確認之後改過"*) ;; *) fail "沒有主線時確認後規格改了要求重審：$out" ;; esac
git -C "$R" update-ref refs/remotes/origin/main HEAD; printf '# foo\n' > "$R/openspec/specs/foo/spec.md"

# R11.1（D28）：確認行是 content: 時，report 之後又有 commit 不看 sha 那一關，只看內容雜湊
confirm_report "content:$(spec_hash)"; touch -t 202601010000 "$C/report.md"
git -C "$R" commit -q --allow-empty -m merged-main-after-confirm; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"在 report.md 之後又有新 commit"*) fail "content 確認後又有 commit、規格沒改不該被 sha 那一關擋：$out" ;; esac
printf 'one more line\n' >> "$R/openspec/specs/foo/spec.md"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"openspec 檔在 review 確認之後改過"*) ;; *) fail "content 確認後又有 commit、規格改了要求重審：$out" ;; esac
git -C "$R" update-ref refs/remotes/origin/main HEAD; printf '# foo\n' > "$R/openspec/specs/foo/spec.md"

# R11.2（D27）：workplan 是 mr: none 時，report.md 留著舊的 ## MR 段落也照樣比對內容確認行
printf '# report\n\n確認: content:%s\n\n### 待修（範圍內）\n\n### 範圍外\n\n## MR\nhttps://gitlab.example.com/acmecorp/Specco/-/merge_requests/3 · 已關閉\n' "$(spec_hash)" > "$C/report.md"
printf 'one more line\n' >> "$R/openspec/specs/foo/spec.md"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"openspec 檔在 review 確認之後改過"*) ;; *) fail "mr: none 卡留著舊 ## MR 段落時規格改了要求重審：$out" ;; esac
printf '# foo\n' > "$R/openspec/specs/foo/spec.md"

# R12.1（D29）：卡改成要開 MR（workplan 拿掉 mr: none）後，content: 確認行不再跳過 sha 那一關，report 之後的新 commit 要求重審
cp "$R/openspec/workplan.yaml" "$FX/wp-r12.bak"; sed -i.tmp '/mr: none/d' "$R/openspec/workplan.yaml"
confirm_report "content:$(spec_hash)"; touch -t 202601010000 "$C/report.md"
git -C "$R" commit -q --allow-empty -m code-after-switch-to-mr; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"在 report.md 之後又有新 commit"*) ;; *) fail "改開 MR 的卡 content 確認後又有 commit 要求重審：$out" ;; esac
cp "$FX/wp-r12.bak" "$R/openspec/workplan.yaml"; git -C "$R" update-ref refs/remotes/origin/main HEAD

# R1.8：中文檔名整條算進雜湊；`k-r<N>` 這種佔位寫法不算；讀不了時 stderr 寫出是哪個路徑
mkdir -p "$R/openspec/specs/看板"; printf '# board\n' > "$R/openspec/specs/看板/spec.md"
cp "$C/tasks.md" "$C/tasks.md.bak"
# R9.1（D26）：中文檔名用反引號包起來才整條算；沒包的路徑遇到中文字就結束，「spec.md的需求」算 spec.md
printf '  - 備註：也改 `openspec/specs/看板/spec.md`，並改 openspec/specs/foo/spec.md的需求。之後的卡叫 openspec/changes/k-r<N>，或 openspec/changes/k-r*\n' >> "$C/tasks.md"
two_hash() { printf 'openspec/specs/foo/spec.md\t%s\nopenspec/specs/看板/spec.md\t%s\n' "$(git hash-object --no-filters "$R/openspec/specs/foo/spec.md")" "$(git hash-object --no-filters "$R/openspec/specs/看板/spec.md")" | git hash-object --stdin; }
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$(two_hash)" "中文檔名算進雜湊、佔位不算"
chmod 000 "$R/openspec/specs/看板/spec.md"
rc=0; bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" > "$FX/ch.out" 2> "$FX/ch.err" || rc=$?
assert_eq "$rc" 1 "中文檔名讀不了退出 1"
assert_grep 'openspec/specs/看板/spec.md' "$FX/ch.err"
chmod 644 "$R/openspec/specs/看板/spec.md"
mv "$C/tasks.md.bak" "$C/tasks.md"

# R3.1：review 寫的 R task（path:行號）、粗體、連結、錨點、逗號串接、後接全形標點，都對回同一個檔
cp "$C/tasks.md" "$C/tasks.md.bak"
printf -- '- [x] R1.1 openspec/specs/foo/spec.md:12 改掉；也見 openspec/specs/foo/spec.md:3-9、**openspec/specs/foo/spec.md**、[規格](openspec/specs/foo/spec.md)\n' >> "$C/tasks.md"
printf -- '  - 備註：openspec/specs/foo/spec.md#L3、openspec/specs/foo/spec.md,openspec/specs/foo/spec.md、openspec/specs/foo/spec.md|x、<openspec/specs/foo/spec.md>、openspec/specs/foo/spec.md！【openspec/specs/foo/spec.md】\n' >> "$C/tasks.md"
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$(spec_hash)" "各種寫法都對回同一個檔"
mv "$C/tasks.md.bak" "$C/tasks.md"

# R3.2：確認行後面接空白或範本的同行註解，照樣算對上
printf '# report\n\n確認: content:%s   <!-- 範本的註解 -->\n\n### 待修（範圍內）\n\n### 範圍外\n' "$(spec_hash)" > "$C/report.md"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) fail "確認行帶註解不該要求重審：$out" ;; esac

# 驗收 openspec/changes/content-hash-card-relative/specs/stop-gate/spec.md：卡內相對路徑 specs/… 照卡目錄解析；
# 跟完整路徑點名同一個檔只算一行；openspec/specs/foo/spec.md 裡的 specs/foo/spec.md 不另算；佔位寫法不算
mkdir -p "$C/specs/bar"; printf '# bar\n' > "$C/specs/bar/spec.md"
cp "$C/tasks.md" "$C/tasks.md.bak"
printf '  - 驗收：specs/bar/spec.md 的 Scenario；也見 `specs/bar/spec.md`、specs/<cap>/spec.md\n' >> "$C/tasks.md"
ch_line() { printf '%s\t%s\n' "$1" "$(git hash-object --no-filters "$R/$1")"; }
FOO=openspec/specs/foo/spec.md; BAR=openspec/changes/spec-only/specs/bar/spec.md; BAZ=openspec/changes/spec-only/specs/baz/spec.md
rel_hash() { printf '%s%s' "$(ch_line "$FOO")"$'\n' "$(ch_line "$BAR")"$'\n' | git hash-object --stdin; }
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$(rel_hash)" "卡內相對路徑照卡目錄解析"
# 只有相對路徑分支會產生的那一行：點名卻不存在的 delta 記成 missing；前面接字母、/、. 或 - 的 specs/ 不算
cp "$C/tasks.md" "$C/tasks.md.rel"
printf '  - 備註：之後補 specs/gone/spec.md；不算 docs/specs/nope.md ./specs/nope.md foo-specs/nope.md\n' >> "$C/tasks.md"
gone_rel_hash() { printf '%s%s%s' "$(ch_line "$FOO")"$'\n' "$(ch_line "$BAR")"$'\n' 'openspec/changes/spec-only/specs/gone/spec.md'$'\t''missing'$'\n' | git hash-object --stdin; }
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$(gone_rel_hash)" "點名卻不存在的卡內 delta 記成 missing、前綴不對的 specs/ 不算"
mv "$C/tasks.md.rel" "$C/tasks.md"
printf '  - 備註：openspec/changes/spec-only/specs/bar/spec.md:3\n' >> "$C/tasks.md"
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$(rel_hash)" "相對路徑與完整路徑點名同一個檔只算一行"
confirm_report "content:$(rel_hash)"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) fail "卡內 delta 沒改不該要求重審：$out" ;; esac
printf 'one more line\n' >> "$C/specs/bar/spec.md"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) ;; *) fail "確認後卡內相對路徑點名的 delta 改了要求重審：$out" ;; esac
mv "$C/tasks.md.bak" "$C/tasks.md"; printf '# bar\n' > "$C/specs/bar/spec.md"

# 本卡 specs/ 底下沒被點名的檔接在點名的檔後面（排序另在下面的 Y、_、z 案例測）
mkdir -p "$C/specs/baz"; printf '# baz\n' > "$C/specs/baz/spec.md"
all_hash() { printf '%s%s%s' "$(ch_line "$FOO")"$'\n' "$(ch_line "$BAR")"$'\n' "$(ch_line "$BAZ")"$'\n' | git hash-object --stdin; }
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$(all_hash)" "沒被點名的 delta 排序後接在點名的檔後面"
confirm_report "content:$(all_hash)"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) fail "沒被點名的 delta 沒改不該要求重審：$out" ;; esac
printf 'one more line\n' >> "$C/specs/baz/spec.md"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) ;; *) fail "確認後沒被點名的 delta 改了要求重審：$out" ;; esac
# 反例：design.md、proposal.md 不算進雜湊，確認後改了不要求重審
printf '# design\n' > "$C/design.md"; printf '# proposal\n' > "$C/proposal.md"
confirm_report "content:$(all_hash)"; rm -rf "$STOP_STATE"
printf 'one more line\n' >> "$C/design.md"; printf 'one more line\n' >> "$C/proposal.md"
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$(all_hash)" "design.md、proposal.md 不算進雜湊"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) fail "確認後 design.md 改了不該要求重審：$out" ;; esac
# 反例：tasks.md 用完整路徑點名本卡 design.md、proposal.md（review 寫的 R task 就是 path:line）時也不算
cp "$C/tasks.md" "$C/tasks.md.bak"
printf -- '- [x] R1.1 openspec/changes/spec-only/design.md:3 改掉；也見 openspec/changes/spec-only/proposal.md\n' >> "$C/tasks.md"
printf 'one more line\n' >> "$C/design.md"; printf 'one more line\n' >> "$C/proposal.md"
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$(all_hash)" "點名的本卡 design.md、proposal.md 不算進雜湊"
mv "$C/tasks.md.bak" "$C/tasks.md"
# 反例：本卡 specs/ 底下的隱藏檔（Finder 的 .DS_Store、vim 的 .swp）不算
printf 'x' > "$C/specs/.DS_Store"; printf 'x' > "$C/specs/bar/.spec.md.swp"
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$(all_hash)" "specs/ 底下的隱藏檔不算進雜湊"
confirm_report "content:$(all_hash)"; printf 'y' > "$C/specs/.DS_Store"; rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) fail "確認後只有 .DS_Store 變了不該要求重審：$out" ;; esac
rm -f "$C/specs/.DS_Store" "$C/specs/bar/.spec.md.swp"
# tasks.md 沒點名任何檔、卡有 specs/ 時照樣印雜湊（不再當成沒內容可確認）
cp "$C/tasks.md" "$C/tasks.md.bak"
printf '## 1. x\n\n- [x] 1.1 改規格\n  - 測試：無 · 文件\n' > "$C/tasks.md"
only_hash() { printf '%s%s' "$(ch_line "$BAR")"$'\n' "$(ch_line "$BAZ")"$'\n' | git hash-object --stdin; }
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$(only_hash)" "沒點名檔、有 delta 時照樣印雜湊"
# 沒點名的 delta 照 LC_ALL=C 排序：照 z、_、Y 的順序建，C locale 排成 Y、_、bar、baz、z（APFS 不分大小寫，所以不用同字母的大小寫）
mkdir -p "$C/specs/z" "$C/specs/_" "$C/specs/Y"
printf 'z\n' > "$C/specs/z/s.md"; printf '_\n' > "$C/specs/_/s.md"; printf 'Y\n' > "$C/specs/Y/s.md"
CS=openspec/changes/spec-only/specs
sorted_hash() { printf '%s%s%s%s%s' "$(ch_line "$CS/Y/s.md")"$'\n' "$(ch_line "$CS/_/s.md")"$'\n' "$(ch_line "$BAR")"$'\n' "$(ch_line "$BAZ")"$'\n' "$(ch_line "$CS/z/s.md")"$'\n' | git hash-object --stdin; }
assert_eq "$(bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" 2>&1)" "content:$(sorted_hash)" "沒點名的 delta 照 LC_ALL=C 排序"
rm -rf "$C/specs/z" "$C/specs/_" "$C/specs/Y"
# 沒點名、也沒有 specs/：照舊退出 1 說沒有檔可算
mv "$C/specs" "$FX/card-specs.bak"
rc=0; bash "$OPSX_ROOT/bin/opsx" content-hash spec-only --repo "$R" > "$FX/ch.out" 2> "$FX/ch.err" || rc=$?
assert_eq "$rc" 1 "沒點名檔也沒有 delta 退出 1"
assert_grep '沒點名' "$FX/ch.err"
mv "$FX/card-specs.bak" "$C/specs"
mv "$C/tasks.md.bak" "$C/tasks.md"
rm -rf "$C/specs" "$C/design.md" "$C/proposal.md"

# 反例：有 commit 的卡照舊看 sha；tasks.md 點名的 openspec 檔不存在也不影響（沒去讀）
git -C "$R" checkout -q feat/code-card/mikaela
C="$R/openspec/changes/code-card"; mkdir -p "$C"
printf 'schema: opsx\ncreated: 2026-12-23\nkind: chore\n' > "$C/.openspec.yaml"
printf '## 1. x\n\n- [x] 1.1 改 openspec/specs/missing/spec.md\n  - 驗收：R\n  - 測試：無 · 文件\n' > "$C/tasks.md"
printf '{"phase":"review","step":2,"total":2,"label":"x","tests":"green","at":"2026-12-23T14:00:00+08:00"}' > "$C/status.json"
git -C "$R" commit -q --allow-empty -m code
confirm_report "$(git -C "$R" rev-parse HEAD)"
touch -t 202601010000 "$C/report.md"
rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *"再跑一次 /opsx-workflow:review"*) fail "有 commit 的卡確認行是 HEAD 不該要求重審：$out" ;; esac

# review 寫完 report.md 之後才答的決定題：Stop hook 推 review 不推 archive；report.md 重寫後推 archive。lib.sh 的 TZ 是 Asia/Taipei
# 驗收：openspec/changes/archive-unapplied-gate-answer/specs/review-late-gate-answer/spec.md「Stop hook 推 review」
R="$(mk_repo Lateco git@gitlab.example.com:acmecorp/Lateco.git)"
git -C "$R" update-ref refs/remotes/origin/main HEAD
git -C "$R" branch feat/late/mikaela
C="$R/openspec/changes/late"; mk_change "$R" late
printf 'features:\n  - name: f\n    prs:\n      - name: late\n        branch: feat/late/mikaela\n        status: pending\n        mr: none\n        changes:\n          - name: late\n            status: pending\n' > "$R/openspec/workplan.yaml"
printf 'schema: opsx\ncreated: 2026-12-30\nkind: chore\n' > "$C/.openspec.yaml"
printf '## 1. x\n\n- [x] 1.1 改 `openspec/specs/foo/spec.md`\n  - 驗收：R\n  - 測試：無 · 文件\n' > "$C/tasks.md"
printf '{"phase":"review","step":2,"total":2,"label":"x","tests":"green","at":"2026-12-30T12:26:35+08:00"}' > "$C/status.json"
mkdir -p "$R/openspec/specs/foo"; printf '# foo\n' > "$R/openspec/specs/foo/spec.md"
printf '# report\n\n確認: %s\n\n### 待修（範圍內）\n\n### 範圍外\n' "$(bash "$OPSX_ROOT/bin/opsx" content-hash late --repo "$R")" > "$C/report.md"
printf '## d1-mr-source-contradiction\nby: coordinator\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:25:51+08:00\n問題: D1 要不要改？\nanswer: 協調者判斷：改 D1\nanswered_at: 2026-12-30T12:27:40+08:00\n' > "$C/gates.md"
touch -t 202612301226.35 "$C/report.md"
rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in */opsx-workflow:review*) ;; *) fail "晚答的決定題要推 /opsx-workflow:review：$out" ;; esac
case "$(reason "$out")" in */opsx-workflow:archive*) fail "晚答的決定題不該推 archive：$out" ;; esac
touch -t 202612301229.38 "$C/report.md"
rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in */opsx-workflow:archive*) ;; *) fail "report.md 重寫後推 archive：$out" ;; esac

echo "stop-gate-no-mr ok"
