# transcript 一行（jq -R）抽成 {t, c}：留文字、工具名與前 400 字的輸入、工具結果的前 300 字，夠看出用了哪個 skill、有沒有出錯；
# thinking 常比對話本身長，丟掉。不是合法 JSON 的行（被砍掉的 session 留下的半行）略過。
# 用法：jq -c -R --rawfile pats <opsx root>/hooks/secret-patterns.txt -f <這個檔> <transcript>
# $pats 是 commit 密鑰掃描用的同一份 pattern 檔（label:::regex 一行一條）。命中的片段換成 [REDACTED]。
# 遮在每個字串上、tostring 之前：tostring 後引號會變成 \"，帶引號的 pattern 就對不到；也在截斷之前，密鑰切在截斷點上時前半段不會漏出。
# 行尾的 \r（檔案存成 CRLF）先去掉，不然每條 regex 都多一個 \r、全部對不到
[$pats | split("\n")[] | rtrimstr("\r") | select(. != "") | split(":::") | last] as $res
# 一條規則都沒有時什麼都遮不到，跟 commit 掃描一樣擋下，不寫出未遮的檔
| if ($res | length) == 0 then error("secret-patterns.txt 沒有任何規則，遮不了密鑰") else . end
| def redact: reduce $res[] as $re (.; gsub($re; "[REDACTED]"));
  # 鍵和值是兩個字串時 pattern 對不到（password 在鍵、密碼在值），所以照鍵名遮值；不認 pwd，它常是工作目錄
  def clean: walk(if type == "string" then redact
    elif type == "object" then with_entries(if (.key | test("password|passwd|secret|token|api_?key|authorization|credential"; "i")) and (.value | type) == "string" then .value = "[REDACTED]" else . end)
    else . end);
  fromjson?
  | select(.type == "user" or .type == "assistant")
  | {t: .type, c: ((.message.content // "") | if type == "string" then redact else ([.[] |
      if .type == "text" then (.text | if type == "string" then redact else . end)
      elif .type == "tool_use" then "[tool] \(.name) \(.input | clean | tostring | .[0:400])"
      elif .type == "tool_result" then "[result\(if .is_error then " error" else "" end)] \(.content | clean | tostring | .[0:300])"
      else empty end] | join("\n")) end)}
  | select(.c != "")
