#!/usr/bin/env bash
# opsx-grant-gate：{、if、then、!、帶選項的 sudo 這類前綴後面的 cp、mv、tee 照樣判斷寫檔目標；目標的大括號展開後逐個判斷。
# 驗收：openspec/changes/guard-command-recognition/specs/grant-gate-write-prefixes/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"
expect_env() { # <command>
  local out; out="$(gg "$1")"
  assert_eq "$(decision "$out")" deny "寫 env 檔要 env 授權（$1）: $(reason "$out")"
  reason "$out" | grep -qF 'action: env' || fail "deny 要帶 action: env（$1）: $(reason "$out")"
}
expect_quiet() { # <command>
  local out; out="$(gg "$1")"
  assert_eq "$out" "" "不出聲（$1）"
}

# Scenario: 前綴後面寫 env 檔
for c in '{ cp /tmp/k app/.env; }' 'if true; then cp /tmp/k app/.env; fi' '! cp /tmp/k app/.env' 'sudo -n cp /tmp/k app/.env' \
  'sudo -u root cp /tmp/k app/.env' 'while false; do tee app/.env; done' 'env -u X cp /tmp/k app/.env' 'nice -n 5 mv /tmp/k app/.env' \
  'if false; then :; else cp /tmp/k app/.env; fi'; do
  expect_env "$c"
done

# Scenario: 前綴後面寫一般檔案不出聲
for c in '{ cp /tmp/k app/notes.txt; }' 'sudo -u root cp /tmp/k app/notes.txt' 'if true; then tee out.log; fi'; do
  expect_quiet "$c"
done

# Scenario: 展開出 env 檔
for c in 'cp app/.env{.example,}' 'cp /tmp/k app/.en{v,}' 'tee app/.env{,.bak}' 'tee app/.en{v,}' 'cp /tmp/k app/{a,.env}' \
  'mv /tmp/k app/.env{,}'; do
  expect_env "$c"
done

# Scenario: 展開後都不是 env 檔
for c in 'cp a.txt b{1,2}.txt' 'cp a.txt b{1..3}.txt' 'cp a.txt app/{x}.txt'; do
  expect_quiet "$c"
done

# 展開出太多字（25 組 {a,b} 是 3 千多萬個）：不展開，讀不出目標就擋，而且在 hook 逾時前
t0=$(date +%s)
out="$(gg "cp /tmp/k out/x$(printf '{a,b}%.0s' $(seq 25))")"
assert_eq "$(decision "$out")" deny "大括號展開太多要擋: $(reason "$out")"
[ $(( $(date +%s) - t0 )) -le 5 ] || fail "25 組大括號要在 5 秒內擋下，花了 $(( $(date +%s) - t0 )) 秒"
t0=$(date +%s)
out="$(gg "cp /tmp/k out/x$(printf '{a%.0s' $(seq 10000))$(printf '}%.0s' $(seq 10000))")"
assert_eq "$(decision "$out")" deny "巢狀大括號太長要擋: $(reason "$out")"
[ $(( $(date +%s) - t0 )) -le 5 ] || fail "1 萬層巢狀大括號要在 5 秒內擋下，花了 $(( $(date +%s) - t0 )) 秒"

echo "grant-gate-write-prefixes ok"
