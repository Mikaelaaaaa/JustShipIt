#!/usr/bin/env bash
# opsx check 點名 review 寫完 report.md 之後才答的決定題。lib.sh 的 TZ 是 Asia/Taipei，touch -t 照它解讀
# 驗收：openspec/changes/archive-unapplied-gate-answer/specs/review-late-gate-answer/spec.md「opsx check 點名晚答的 gate」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

R="$(mk_repo late)"; C="$R/openspec/changes/c"
mkdir -p "$C"; printf 'schema: opsx\nkind: dev\n' > "$C/.openspec.yaml"
printf '## 1\n- [x] 1.1 a\n' > "$C/tasks.md"
printf '# report\n沒有 MR\n' > "$C/report.md"
printf '## d1-mr-source-contradiction\nby: coordinator\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:25:51+08:00\n問題: D1 要不要改？\nanswered_at: 2026-12-30T12:27:40+08:00\n' > "$C/gates.md"
touch -t 202612301226.35 "$C/report.md"

# 正例：晚答的 gate 印一行、算缺項
rc=0; out="$(cd "$R" && opsx check c 2>&1)" || rc=$?
assert_eq "$rc" 1 "晚答的 gate 算缺項: $out"
case "$out" in *"gate d1-mr-source-contradiction 在 review 之後才答，答案還沒寫回：跑 /opsx-workflow:review c"*) ;; *) fail "要點名晚答的 gate: $out" ;; esac

# 反例：report.md 重寫、修改時間晚於 answered_at，不印
touch -t 202612301229.38 "$C/report.md"
out="$(cd "$R" && opsx check c 2>&1)" || fail "report.md 重寫後不報: $out"
case "$out" in *"在 review 之後才答"*) fail "report.md 晚於 answered_at 不該印: $out" ;; esac

# 正例：兩個晚答的 gate 各印一行
printf '\n## d2-second\ntype: decision\nstatus: answered\nopened_at: 2026-12-30T12:26:00+08:00\nanswered_at: 2026-12-30T12:28:00+08:00\n' >> "$C/gates.md"
touch -t 202612301226.35 "$C/report.md"
out="$(cd "$R" && opsx check c 2>&1)"
assert_eq "$(printf '%s\n' "$out" | grep -c '在 review 之後才答')" 2 "兩個晚答的 gate 各一行: $out"
case "$out" in *"gate d2-second 在 review 之後才答"*) ;; *) fail "第二個 gate 也要點名: $out" ;; esac

# 反例：review 退回的 task 還沒勾，下一站是 apply，不印
printf '## 1\n- [x] 1.1 a\n\n## R1. review 退回\n- [ ] R1.1 b\n' > "$C/tasks.md"; touch -t 202612301226.35 "$C/report.md"
out="$(cd "$R" && opsx check c 2>&1)"
case "$out" in *"在 review 之後才答"*) fail "tasks 沒勾完不該印: $out" ;; esac
printf '## 1\n- [x] 1.1 a\n' > "$C/tasks.md"

# 反例：report.md 已有 MR 網址，babysit 管裁示，不印
printf '# report\n\n## MR\nhttps://gitlab.example.com/g/p/-/merge_requests/9\n' > "$C/report.md"; touch -t 202612301226.35 "$C/report.md"
out="$(cd "$R" && opsx check c 2>&1)"
case "$out" in *"在 review 之後才答"*) fail "已開 MR 不該印: $out" ;; esac

echo ok
