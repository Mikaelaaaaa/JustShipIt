#!/usr/bin/env bash
# 授權閘門只在寫入 CI 檔時判第三級「改 CI」，讀取或只在參數裡提到 CI 路徑的指令不擋。
# 驗收：openspec/changes/untested-tests-cannot-pass/specs/grant-gate-ci-read/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"

# 讀 CI 檔放行（一般場景與邊界場景）
for c in 'cat .gitlab-ci.yml' 'grep -n ring3 .gitlab-ci.yml' "awk '/ring3/' .gitlab-ci.yml" 'ls .github/workflows' 'git log --oneline -- .gitlab-ci.yml' "grep -rn 'github/workflows' docs"; do
  out="$(gg "$c")"
  [ "$(decision "$out")" != deny ] || fail "讀 CI 檔不該被擋（${c}）: $(reason "$out")"
  ! reason "$out" | grep -qF '改 CI' || fail "讀 CI 檔不該判改 CI（${c}）: $(reason "$out")"
done

# 寫 CI 檔仍被擋
for c in 'echo x > .gitlab-ci.yml' 'echo x >> .github/workflows/ci.yml' "sed -i 's/a/b/' .gitlab-ci.yml" 'printf x | tee .gitlab-ci.yml'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "寫 CI 檔要擋（${c}）: $(cat "$FX/hook.err")"
  reason "$out" | grep -qF '改 CI' || fail "寫 CI 檔要判改 CI（${c}）: $(reason "$out")"
done

# 不在唯讀清單的命令碰 CI 檔：刪、暫存、還原、搬都算改 CI
for c in 'rm .gitlab-ci.yml' 'git add .gitlab-ci.yml' 'git checkout -- .github/workflows/ci.yml' 'find .github/workflows -delete' 'cp /tmp/x .gitlab-ci.yml'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "要判改 CI（${c}）: $(cat "$FX/hook.err")"
done
# 讀 CI 檔、寫到別處：放行
out="$(gg 'cp .gitlab-ci.yml /tmp/ci-copy.yml')"; [ "$(decision "$out")" != deny ] || fail "複製 CI 檔到別處不是改 CI: $(reason "$out")"
# CI 路徑藏在帶空白的引號裡：讀不出來，擋
out="$(gg 'cat ".github/workflows/my ci.yml"')"; assert_eq "$(decision "$out")" deny "引號裡讀不出來的 CI 路徑要擋: $(reason "$out")"
# 寫檔目標讀不出來、指令又提到 CI 檔：擋
out="$(gg 'echo x > "$D/.gitlab-ci.yml"')"; assert_eq "$(decision "$out")" deny "目標讀不出來的 CI 寫入要擋: $(reason "$out")"

# 就地改寫、搬走、把 CI 檔名餵給會執行指令的程式：都算改 CI。漏掉的一次列完
missed=""
while IFS= read -r c; do
  out="$(gg "$c")"
  { [ "$(decision "$out")" = deny ] && reason "$out" | grep -qF '改 CI'; } || missed="$missed"$'\n'"  $c"
done <<'EOF'
sed -i --expression=s/a/b/ .gitlab-ci.yml
sed -i -es/a/b/ .gitlab-ci.yml
sed -i --file=fix.sed .gitlab-ci.yml
sed -i -ffix.sed .gitlab-ci.yml
sed -ne s/a/b/p -i .gitlab-ci.yml
sed -i.bak -e s/a/b/ .github/workflows/ci.yml
yq -i .a=1 .gitlab-ci.yml
yq -Pi .a=1 .github/workflows/ci.yml
yq --inplace '.a = 1' .gitlab-ci.yml
awk -i inplace '{print}' .gitlab-ci.yml
awk -iinplace 1 .gitlab-ci.yml
awk --include=inplace 1 .gitlab-ci.yml
mv .gitlab-ci.yml /tmp/old-ci.yml
git mv .gitlab-ci.yml old-ci.yml
git -C . mv .github/workflows/ci.yml old-ci.yml
command mv .gitlab-ci.yml /tmp/old-ci.yml
ls .gitlab-ci.yml | xargs rm
ls .github/workflows/ci.yml | sort | sudo xargs rm
cat .gitlab-ci.yml | sh
cat .gitlab-ci.yml | /bin/bash
ls .gitlab-ci.yml | parallel rm
echo $(ls .gitlab-ci.yml | xargs rm)
echo $(ls .gitlab-ci.yml) | xargs rm
echo x > deploy.gitlab-ci.yml
sed -i s/a/b/ ci/deploy.gitlab-ci.yml
cat .gitlab-ci.yml; python3 -c "open('.gitlab-ci.yml', 'w').write('x')"
ls .github/workflows && ruby -e 'File.write(".github/workflows/x.yml", "a b")'
cp /tmp/x.yml .github/workflows
cp -r /tmp/flows/. ./.github/workflows
mv /tmp/x.yml .github/workflows
cp -t .github/workflows /tmp/x.yml
cp -vt .github/workflows /tmp/x.yml
cp --target-directory=.github/workflows /tmp/x.yml
cp --target-directory .github/workflows /tmp/x.yml
git diff --output=.gitlab-ci.yml HEAD~1
git log -p --output .github/workflows/ci.yml
git show HEAD --outpu=.gitlab-ci.yml
git grep -Orm stages .gitlab-ci.yml
awk '{print "x" > FILENAME}' .gitlab-ci.yml
awk '{ print $1 | "tee x" }' .gitlab-ci.yml
awk '{system("rm " FILENAME)}' .gitlab-ci.yml
awk -v c=sh '{print ";" | c}' .gitlab-ci.yml
awk -v f=system '{@f("rm x")}' .gitlab-ci.yml
awk -f edit.awk .gitlab-ci.yml
sed s/a/b/w.gitlab-ci.yml /tmp/x
sed -n w.gitlab-ci.yml /tmp/x
sed 's/a/b/e' .gitlab-ci.yml
sed -n -e 1p -e 'w out' .gitlab-ci.yml
sed -f edit.sed .gitlab-ci.yml
bash -c "awk '{print \"x\" > FILENAME}' .gitlab-ci.yml"
rg --pre ./x.sh stages .gitlab-ci.yml
rg --pre=./x.sh stages .github/workflows
rg -n --pre ./x.sh --pre-glob '*.yml' stages .gitlab-ci.yml
yq --split-exp '.a' .gitlab-ci.yml
yq --split-exp=.a .github/workflows/ci.yml
yq -s '.a' .gitlab-ci.yml
yq -Ps '.a' .gitlab-ci.yml
EOF
[ -z "$missed" ] || fail "這些要判改 CI：$missed"

# 長得像、但只是讀：不擋
for c in "sed -n --expression=/ring3/p .gitlab-ci.yml" 'yq .stages .gitlab-ci.yml' "awk '{print}' .gitlab-ci.yml" 'cat .gitlab-ci.yml | grep sh' 'cat .gitlab-ci.yml | sort | head -5' 'cat .gitlab-ci.yml; ls docs | xargs wc -l' 'cat deploy.gitlab-ci.yml' \
  "sed -n '1,40p' .gitlab-ci.yml" "sed -n '/^stages:/,/^build:/p' .gitlab-ci.yml 2>/dev/null" "sed -e 's/#.*//' -e '/^ *\$/d' .gitlab-ci.yml | head" 'sed -n 1,5p < .gitlab-ci.yml' "sed '10q;d' .gitlab-ci.yml" \
  "awk '{print \$1, \$2}' .gitlab-ci.yml" "awk -F'|' 'NR==3 || /build|test/ {print \$1}' .gitlab-ci.yml 2>/dev/null | sort" "awk -v n=3 'NR<n' .gitlab-ci.yml" \
  'git diff HEAD~1 --stat -- .gitlab-ci.yml' 'cp .github/workflows/ci.yml /tmp/out' "cat .gitlab-ci.yml && echo 'a b'" \
  'rg -n stages .gitlab-ci.yml' 'rg --no-ignore -S presets .github/workflows' 'yq -P .stages .gitlab-ci.yml' "yq -o json '.stages' .gitlab-ci.yml"; do
  out="$(gg "$c")"
  ! reason "$out" | grep -qF '改 CI' || fail "讀 CI 檔不該判改 CI（${c}）: $(reason "$out")"
done
out="$(run_hook opsx-grant-gate.sh "$(j "$R" Edit "$(printf '{"file_path":"%s/deploy.gitlab-ci.yml","old_string":"a","new_string":"b"}' "$R")")")"
assert_eq "$(decision "$out")" deny "Edit 寫 deploy.gitlab-ci.yml 要擋: $(reason "$out")"

# Edit／Write 寫 CI 檔仍被擋
out="$(run_hook opsx-grant-gate.sh "$(j "$R" Edit "$(printf '{"file_path":"%s/.gitlab-ci.yml","old_string":"a","new_string":"b"}' "$R")")")"
assert_eq "$(decision "$out")" deny "Edit 寫 CI 檔要擋: $(reason "$out")"

# sops 加密照舊是第三級
out="$(gg 'sops -e secrets.yaml')"; assert_eq "$(decision "$out")" deny "sops -e 要擋: $(reason "$out")"
reason "$out" | grep -qF '改 CI / secrets' || fail "sops -e 要判改 CI / secrets: $(reason "$out")"
echo "grant-gate-ci-read ok"
