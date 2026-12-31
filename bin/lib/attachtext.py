"""印出附件裡能用 UTF-8 解開的文字，給 opsx new 的守衛字眼檢查（specs/guard-finding-intake）。
用法：attachtext.py <檔>…
每個檔只讀前 LIMIT bytes；有 NUL 或解不開的檔當二進位，不印。new.sh 先確認每個檔存在、是一般檔案、不超過上限才交過來；讀不到的檔略過。
"""
import sys

LIMIT = 65536


def text_of(path: str) -> str:
    try:
        with open(path, "rb") as f:
            data = f.read(LIMIT)
    except OSError:
        return ""
    if b"\0" in data:
        return ""
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError as e:
        # 讀到上限時最後一個字可能被切半：只有「字沒讀完」這種錯、而且錯在最後三個 bytes 內才算文字
        if len(data) == LIMIT and e.start >= LIMIT - 3 and e.reason == "unexpected end of data":
            return data[:e.start].decode("utf-8")
        return ""


def main(paths: list) -> None:
    for p in paths:
        t = text_of(p)
        if t:
            sys.stdout.write(t + "\n")


if __name__ == "__main__":
    main(sys.argv[1:])
