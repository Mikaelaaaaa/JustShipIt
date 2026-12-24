#!/usr/bin/env bash
# 密鑰 pattern 只有 hooks/secret-patterns.txt 一份：commit 掃描（perl）與 transcript 抽取（jq）都讀它。
# 驗收：openspec/changes/runtime-fixes-followups/subs/transcript-redact/specs/transcript-redact/spec.md
# 「commit 掃描照舊擋下密鑰（正例）」「讀不到 pattern 檔時 deny（反例）」，以及每條 pattern 在 perl 與 jq 命中同一個樣本
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"
P="$OPSX_ROOT/hooks/secret-patterns.txt"
assert_file "$P"

# 樣本用拼接產生，這個檔本身被 commit 掃描時才不會被擋
q='"'
rep() { printf "%${2}s" "" | tr ' ' "$1"; }
SAMPLES=(
  "AWS Access Key|AKIA""ABCDEFGHIJKLMNOP"
  "OpenAI API Key|sk-proj-$(rep a 80)"
  "HuggingFace Token|hf_$(rep a 34)"
  "Slack Bot/User Token|xoxb-""1234567890-$(rep a 20)"
  "Slack Webhook|https://hooks.slack.com/services/T""ABC/B""DEF/xyz"
  "GitHub PAT|ghp_$(rep a 36)"
  "GitHub PAT (fine-grained)|github_pat_$(rep a 82)"
  "Google API Key|AIza$(rep a 35)"
  "Stripe Secret Key|sk_live_$(rep a 24)"
  "Anthropic API Key|sk-ant-$(rep a 80)"
  "Private Key Header|-----BEGIN OPENSSH ""PRIVATE KEY-----"
  "Hardcoded Password|password = ${q}hunter2hunter2${q}"
  "Hardcoded Secret/Token|token = ${q}abcdefghij${q}"
  "Database URL|postgres:""//user:pw@host:5432/db"
)
sample_of() { local s; for s in "${SAMPLES[@]}"; do [ "${s%%|*}" = "$1" ] && { printf '%s' "${s#*|}"; return 0; }; done; return 1; }

# 每一條 pattern 都有樣本，perl 與 jq 都命中它
n=0
while IFS= read -r entry; do
  [ -n "$entry" ] || continue
  label="${entry%%:::*}"; re="${entry##*:::}"; n=$((n + 1))
  s="$(sample_of "$label")" || fail "pattern「${label}」沒有樣本"
  PAT="$re" perl -e 'exit($ARGV[0] =~ $ENV{PAT} ? 0 : 1)' -- "$s" || fail "perl 沒命中「${label}」的樣本：${s}"
  assert_eq "$(jq -n --arg s "$s" --arg re "$re" '$s | test($re)')" true "jq 沒命中「${label}」的樣本：${s}"
  assert_eq "$(jq -n -r --arg s "x $s y" --arg re "$re" '$s | gsub($re; "[REDACTED]")' | grep -cF -- "$s")" 0 "jq 遮完不能留「${label}」的樣本"
done < "$P"
assert_eq "$n" "${#SAMPLES[@]}" "pattern 檔的條數跟樣本數一樣"

# commit 掃描照舊擋下密鑰（正例）
REPO="$(mk_repo leak)"; git -C "$REPO" checkout -q -b feat
printf 'key = %s\n' "$(sample_of 'GitHub PAT')" > "$REPO/k.txt"; git -C "$REPO" add k.txt
at() { run_hook security-guard.sh "$(j "$REPO" Bash "$(cmdj 'git commit -m x')")"; }
out="$(at)"
assert_eq "$(decision "$out")" deny "staged diff 有 GitHub PAT 要擋：$(reason "$out")"
reason "$out" | grep -qF 'CREDENTIAL LEAK' || fail "理由要說 CREDENTIAL LEAK：$(reason "$out")"
reason "$out" | grep -qF 'GitHub PAT' || fail "理由要列出 GitHub PAT：$(reason "$out")"

# 讀不到 pattern 檔時 deny（反例）：拿一份沒有 pattern 檔的 hooks 跑
mkdir -p "$FX/root"; cp -R "$OPSX_ROOT/bin" "$OPSX_ROOT/hooks" "$FX/root/"; rm "$FX/root/hooks/secret-patterns.txt"
printf 'plain line\n' > "$REPO/k.txt"; git -C "$REPO" add k.txt
H="$FX/root/hooks"
out="$(at)"
assert_eq "$(decision "$out")" deny "讀不到 pattern 檔要擋：$(reason "$out") $(cat "$FX/hook.err")"
reason "$out" | grep -qF 'secret-patterns.txt' || fail "理由要說讀不到 secret-patterns.txt：$(reason "$out")"

# pattern 檔存成 CRLF（每行尾多一個 \r）：commit 掃描照樣擋、抽取照樣遮，不能因為 \r 讓 14 條全對不到
perl -pe 's/\n/\r\n/' "$P" > "$H/secret-patterns.txt"
grep -q $'\r' "$H/secret-patterns.txt" || fail "測試用的 pattern 檔要真的是 CRLF"
GH="$(sample_of 'GitHub PAT')"
printf 'key = %s\n' "$GH" > "$REPO/k.txt"; git -C "$REPO" add k.txt
out="$(at)"
assert_eq "$(decision "$out")" deny "CRLF 的 pattern 檔也要擋下 GitHub PAT：$(reason "$out") $(cat "$FX/hook.err")"
reason "$out" | grep -qF 'GitHub PAT' || fail "CRLF 時理由也要列出 GitHub PAT：$(reason "$out")"
ext="$(jq -nc --arg c "key $GH" '{type:"user",message:{content:$c}}' | jq -c -R --rawfile pats "$H/secret-patterns.txt" -f "$OPSX_ROOT/bin/lib/transcript-filter.jq")"
case "$ext" in *"$GH"*) fail "CRLF 的 pattern 檔抽取時也要遮：$ext" ;; esac
case "$ext" in *'[REDACTED]'*) ;; *) fail "CRLF 時抽取要換成 [REDACTED]：$ext" ;; esac
echo ok
