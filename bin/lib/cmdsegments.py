"""指令骨架（hooks/cmd-skeleton.pl 的輸出）的三種拆法，給 hooks/opsx-grant-gate.sh 用。

    cmdsegments.py split    stdin 一條骨架，每一段印一行。段以 &&、||、;、|、&、換行與子 shell 括號分隔；
                            重導向裡的 &（2>&1、>&2、>&檔名、&>檔名）不算分隔；$(…)、反引號、<(…)、>(…) 與算術 $((…)) 裡的
                            命令替換拆成自己的段。heredoc 骨架已經處理過（非直譯器的本體與結尾行已移掉），這裡不再碰。
    cmdsegments.py writes   stdin 一條骨架，每個寫檔目標印一行：重導向 >、>>、>&檔名，tee，cp 與 mv 的最後一個參數，git mv 的最後一個參數；
                            命令字前的 NAME=值、command、env、sudo 與路徑前綴不算。
    cmdsegments.py segment  stdin 一段指令，第一行印命令種類（cp、mv、tee、git mv 印 writer，其餘印命令字的 basename），其後每行一個寫檔目標。
    cmdsegments.py gitdirs <cwd>
                            stdin 一條骨架，每個 git push／commit 段印一行「子命令、目標目錄、那一段」，以 \x1f 分隔
                            （目錄是空字串時 bash 的 read 才不會把欄位併掉），hooks/security-guard.sh 用。
                            目標目錄從 cwd 起依序疊上前面的 cd、pushd 與這段自己的 -C；算不準（變數、引號、~、-、glob、
                            popd、沒有參數的 cd、子 shell、命令替換或直譯器 heredoc 裡的 cd、不一定執行的 cd）就印空字串。

骨架已經把引號內的字串去掉，所以這裡看到的運算子都是真的。
shortcut: 只認 >、>>、tee、cp、mv、git mv 的目的地；install、ln、rsync、sed -i、cp -t 與直譯器自己開檔寫入認不得，等真的有人用這些繞過再補。
"""
from __future__ import annotations

import os
import re
import sys

REDIRECT_AMP = re.compile(r"\d*>&\d*-?|&>>?|\d*<&\d*-?")
SPLIT = re.compile(r"&&|\|\||;|\||&|\n|\(|\)")
# 寫檔：>file、>>file、1>file、&>file、>|file，與 >&file（目標不是數字或 - 才是檔案，>&2 是 fd 複製）
REDIRECT = re.compile(r"(?:\d*|&)>>?\|?\s*([^\s<>&|;()]+)|>&(?!\d+(?:\s|$|[;&|)])|-)([^\s<>&|;()]+)")
PLACEHOLDER = "\0"
SPLIT_SUBST = " X "     # 切段時外層留一個獨立的 token
WRITE_SUBST = "$S"      # 找寫檔目標時黏在路徑上：$S/a.test.ts 的目錄含 $，呼叫者會當成讀不到
COMMAND_PREFIXES = ("command", "env", "sudo", "exec", "nohup", "time")
ASSIGNMENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=")
GIT_VALUED = ("-C", "-c", "--git-dir", "--work-tree", "--namespace", "--super-prefix", "--config-env", "--exec-path")
GIT_TARGETED = ("push", "commit")
CD_FLAGS = re.compile(r"-[PLe@]+|--")
CD_WORDS = ("cd", "pushd", "popd")
# 段開頭的 shell 關鍵字與 builtin：後面接的才是真的命令字
SHELL_KEYWORDS = ("if", "then", "elif", "else", "while", "until", "do", "!", "{", "builtin")
# 這些之後的段，不管前面的 cd 有沒有執行都會跑
CHAIN_BREAKS = (";", "\n", "||", "&")
# heredoc 本體交給這些直譯器在子程序執行，本體裡的 cd 帶不出來
SHELL_EXECUTORS = ("bash", "sh", "zsh", "dash", "ksh")
SHELL_EXITS = ("exit", "return")
# 骨架把含空白或 $ 的引號字串收成 "" 或 ''、命令替換收成 $S、目錄位置的跳脫留著反斜線：這些字元在就讀不出真的路徑
UNREADABLE_DIR = re.compile(r"[$`\"'\\*?\[{]")


def matching_paren(text: str, open_index: int) -> int:
    """text[open_index] 是 (，回與它配對的 ) 的位置；沒配對到回最後一個字元。"""
    depth = 0
    for i in range(open_index, len(text)):
        if text[i] == "(":
            depth += 1
        elif text[i] == ")":
            depth -= 1
            if depth == 0:
                return i
    return len(text) - 1


def lift_substitutions(text: str, repl: str) -> tuple[str, list[str]]:
    """把 $(…)、反引號、<(…)、>(…) 的內容拆出來，外層換成 repl。回 (外層, 內層文字們)。
    $((…)) 以 )) 結尾才是算術：本體裡的命令替換照拆，算術本身換成 repl；不以 )) 結尾的（$((cmd) )）是 $( 加子 shell，整個當命令替換。"""
    outer, inner, i = [], [], 0
    while i < len(text):
        if text[i] == "\\":
            outer.append(text[i:i + 2])   # 跳脫：下一個字元是字面字元，不是命令替換的開頭
            i += 2
        elif text.startswith("$((", i):
            end = matching_paren(text, i + 1)
            if end - 1 > i + 2 and text[end - 1] == ")":
                _, found = lift_substitutions(text[i + 3:end - 1], repl)
                inner += found
            else:
                inner.append(text[i + 2:end])
            outer.append(repl)
            i = end + 1
        elif text.startswith("$(", i) or text.startswith("<(", i) or text.startswith(">(", i):
            end = matching_paren(text, i + 1)
            inner.append(text[i + 2:end])
            outer.append(repl)
            i = end + 1
        elif text[i] == "`":
            # 本體裡的 \`、\\、\$ 是跳脫，要還原才是內層真正的文字（內層的反引號再由遞迴拆）
            body, j = [], i + 1
            while j < len(text) and text[j] != "`":
                if text[j] == "\\" and text[j + 1:j + 2] in ("`", "\\", "$"):
                    body.append(text[j + 1])
                    j += 2
                else:
                    body.append(text[j])
                    j += 1
            inner.append("".join(body))
            outer.append(repl)
            i = j + 1
        else:
            outer.append(text[i])
            i += 1
    return "".join(outer), inner


def split_text(text: str, repl: str) -> list[str]:
    outer, inner = lift_substitutions(text, repl)
    protected = REDIRECT_AMP.sub(lambda m: m.group(0).replace("&", PLACEHOLDER), outer)
    segments = [p.replace(PLACEHOLDER, "&").strip() for p in SPLIT.split(protected) if p.strip()]
    for body in inner:
        segments += split_text(body, repl)
    return segments


def positional(tokens: list[str]) -> list[str]:
    return [t for t in tokens if not t.startswith("-")]


def git_subcommand_args(tokens: list[str]) -> tuple[str, list[str]]:
    """git 之後略過全域選項（-C、-c 等帶一個值），回 (子命令, 子命令之後的 token)。"""
    i = 1
    while i < len(tokens) and tokens[i].startswith("-"):
        i += 2 if tokens[i] in GIT_VALUED else 1
    if i >= len(tokens):
        return "", []
    return tokens[i], tokens[i + 1:]


def command_tokens(segment: str) -> list[str]:
    """照空白切（骨架裡引號內有空白或 $ 的字串已換成 ""、沒有空白的已去掉引號，所以照空白切就是 token），
    去掉命令字前的 NAME=值 與 command、env、sudo 等前綴。"""
    tokens = segment.split()
    while tokens and (ASSIGNMENT.match(tokens[0]) or tokens[0] in COMMAND_PREFIXES):
        tokens = tokens[1:]
    return tokens


def segment_command(segment: str) -> tuple[str, list[str]]:
    """回 (命令種類, 寫檔目標們)。cp、mv、tee、git mv 的種類是 writer，其餘是命令字的 basename，空段是空字串。
    留在目標裡的 "" 代表骨架拿掉了一塊，呼叫者看到引號就知道這個路徑讀不全。"""
    targets = [m.group(1) or m.group(2) for m in REDIRECT.finditer(segment)]
    tokens = command_tokens(segment)
    if not tokens:
        return "", targets
    word = tokens[0].rsplit("/", 1)[-1]
    if word == "tee":
        return "writer", targets + positional(tokens[1:])
    if word in ("cp", "mv"):
        args = positional(tokens[1:])
        return "writer", targets + (args[-1:] if len(args) >= 2 else [])
    if word == "git":
        sub, rest = git_subcommand_args(tokens)
        args = positional(rest)
        if sub == "mv":
            return "writer", targets + (args[-1:] if len(args) >= 2 else [])
    return word, targets


def resolve_dir(base: str | None, arg: str, physical: bool) -> str | None:
    """arg 疊在 base 上的目錄；base 已經算不準，或 arg 讀不出真的路徑，回 None。
    git -C 與 cd -P 照實體路徑走（symlink 的 x/.. 是 symlink 目標的上一層），一般的 cd 照字面化簡 ..。"""
    if base is None or arg == "-" or arg.startswith("~") or UNREADABLE_DIR.search(arg):
        return None
    joined = os.path.join(base, arg)
    return os.path.realpath(joined) if physical else os.path.normpath(joined)


def cd_target(base: str | None, args: list[str]) -> str | None:
    physical = False
    while args and CD_FLAGS.fullmatch(args[0]):
        physical = physical or "P" in args[0]
        args = args[1:]
    return resolve_dir(base, args[0], physical) if args else None


def git_target(base: str | None, tokens: list[str]) -> tuple[str, str | None] | None:
    """段裡任一個 git 字的子命令是 push 或 commit 就回 (子命令, 疊上 -C 之後的目錄)，否則回 None。
    每個 git 字都試：exec -a git git push 的第一個 git 是參數，不是命令。"""
    for start in (i for i, t in enumerate(tokens) if t.rsplit("/", 1)[-1] == "git"):
        i, target = start + 1, base
        while i < len(tokens) and tokens[i].startswith("-"):
            if tokens[i] == "-C":
                target = resolve_dir(target, tokens[i + 1], True) if i + 1 < len(tokens) else None
            i += 2 if tokens[i] in GIT_VALUED else 1
        if i < len(tokens) and tokens[i] in GIT_TARGETED:
            return tokens[i], target
    return None


def split_with_ops(text: str) -> list[tuple[str, str, str]]:
    """跟 split_text 一樣拆段（不拆命令替換，呼叫者先 lift），每段帶著前後的運算子 (前, 段, 後)，開頭與結尾是空字串。
    兩段之間夾了幾個運算子（&& 後面換行）時取不是換行的那個，換行只是排版。"""
    protected = REDIRECT_AMP.sub(lambda m: m.group(0).replace("&", PLACEHOLDER), text)
    parts = re.split("(%s)" % SPLIT.pattern, protected)
    segments, ops, gap = [], [], []
    for k, part in enumerate(parts):
        if k % 2:
            gap.append(part)
            continue
        seg = part.replace(PLACEHOLDER, "&").strip()
        if not seg:
            continue
        ops.append(next((op for op in gap if op != "\n"), gap[0] if gap else ""))
        segments.append(seg)
        gap = []
    ops.append("")
    return [(ops[k], seg, ops[k + 1]) for k, seg in enumerate(segments)]


def stripped_tokens(segment: str) -> list[str]:
    tokens = command_tokens(segment)
    while tokens and tokens[0] in SHELL_KEYWORDS:
        tokens = command_tokens(" ".join(tokens[1:]))
    return tokens


def walk_git_dirs(parts: list[tuple[str, str, str]], here: str | None, subshell: bool) -> tuple[list[tuple[str, str | None, str]], bool]:
    """依序走過各段，回 (每個 push／commit 段的 (子命令, 目錄, 段), 有沒有換過目錄)。
    cd 不一定執行時（&&／|| 之後，或後面接的 || 不是 exit），它的 && 鏈一斷，目錄就看執行期，算不準；
    管線與背景的 cd 跑在子 shell，目錄不變。有子 shell 括號或直譯器 heredoc 時看不出 cd 在不在裡面，換過目錄之後一律算不準。"""
    found, moved, before_cd, in_executor = [], False, None, False
    for k, (before, seg, after) in enumerate(parts):
        if before_cd is not None and before in CHAIN_BREAKS:
            here = here if here == before_cd else None
            before_cd = None
        tokens = stripped_tokens(seg)
        if not tokens:
            continue
        word = tokens[0].rsplit("/", 1)[-1]
        in_executor = in_executor or (word in SHELL_EXECUTORS and "<<" in seg)
        if word not in CD_WORDS:
            hit = git_target(here, tokens)
            if hit:
                found.append((hit[0], hit[1], seg))
            continue
        moved = True
        if before == "|" or after in ("|", "&"):
            continue
        if subshell or in_executor or word == "popd":
            here = None
            continue
        rescue = stripped_tokens(parts[k + 1][1]) if after == "||" and k + 1 < len(parts) else []
        if before in ("&&", "||") or (after == "||" and (not rescue or rescue[0] not in SHELL_EXITS)):
            before_cd = here if before_cd is None else before_cd
        here = cd_target(here, tokens[1:])
    return found, moved


def git_dirs(skeleton: str, cwd: str | None, subshell: bool = False) -> list[tuple[str, str | None, str]]:
    """命令替換的本體拆出來另走一遍，看不出它在哪個 cd 之後執行：外層換過目錄，本體就從算不準起算。"""
    outer, inner = lift_substitutions(skeleton, WRITE_SUBST)
    found, moved = walk_git_dirs(split_with_ops(outer), cwd, subshell or "(" in outer or ")" in outer)
    for body in inner:
        found += git_dirs(body, None if moved else cwd, True)
    return found


def main(mode: str, text: str, args: list[str]) -> int:
    if mode == "gitdirs":
        if len(args) != 1:
            print("cmdsegments: gitdirs 要一個參數 <cwd>，拿到 %r" % args, file=sys.stderr)
            return 2
        for sub, target, seg in git_dirs(text, args[0]):
            print("\x1f".join((sub, target or "", seg.replace("\x1f", " ").replace(WRITE_SUBST, "$(…)"))))
        return 0
    if args:
        print("cmdsegments: %s 不吃參數，拿到 %r" % (mode, args), file=sys.stderr)
        return 2
    if mode == "split":
        lines = split_text(text, SPLIT_SUBST)
    elif mode == "writes":
        lines = [t for seg in split_text(text, WRITE_SUBST) for t in segment_command(seg)[1]]
    elif mode == "segment":
        kind, targets = segment_command(text.strip())
        lines = [kind] + targets
    else:
        print("cmdsegments: 不認得的模式 %r（split、writes、segment 或 gitdirs）" % mode, file=sys.stderr)
        return 2
    for line in lines:
        print(line)
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("用法：cmdsegments.py split|writes|segment|gitdirs <cwd>（stdin 一條指令骨架或一段指令）", file=sys.stderr)
        sys.exit(2)
    sys.exit(main(sys.argv[1], sys.stdin.read(), sys.argv[2:]))
