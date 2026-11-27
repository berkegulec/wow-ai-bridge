"""Kaba Lua denetimi: blok dengesi + bildirilmemiş adlar (yorum/dize atlanır)."""
import re
import sys

KEYWORDS = set("and break do else elseif end false for function goto if in local nil not or repeat return then true until while".split())


def tokens(src):
    i, n, line = 0, len(src), 1
    while i < n:
        c = src[i]
        if c == "\n":
            line += 1
            i += 1
            continue
        if c.isspace():
            i += 1
            continue
        if src.startswith("--", i):
            m = re.match(r"--\[(=*)\[", src[i:])
            if m:
                close = "]" + m.group(1) + "]"
                j = src.find(close, i)
                if j < 0:
                    raise SystemExit(f"kapanmayan uzun yorum, satır {line}")
                line += src.count("\n", i, j)
                i = j + len(close)
            else:
                j = src.find("\n", i)
                i = n if j < 0 else j
            continue
        m = re.match(r"\[(=*)\[", src[i:])
        if m:
            close = "]" + m.group(1) + "]"
            j = src.find(close, i)
            if j < 0:
                raise SystemExit(f"kapanmayan uzun dize, satır {line}")
            line += src.count("\n", i, j)
            yield ("str", "", line)
            i = j + len(close)
            continue
        if c in "\"'":
            j = i + 1
            while j < n and src[j] != c:
                if src[j] == "\\":
                    j += 1
                if src[j] == "\n":
                    raise SystemExit(f"satır sonunda kapanmayan dize, satır {line}")
                j += 1
            yield ("str", "", line)
            i = j + 1
            continue
        m = re.match(r"[A-Za-z_][A-Za-z0-9_]*", src[i:])
        if m:
            yield ("name", m.group(0), line)
            i += len(m.group(0))
            continue
        m = re.match(r"0[xX][0-9a-fA-F]+|\d+\.?\d*(?:[eE][+-]?\d+)?", src[i:])
        if m:
            yield ("num", m.group(0), line)
            i += len(m.group(0))
            continue
        m = re.match(r"\.\.\.|\.\.|==|~=|<=|>=|::|[^\s]", src[i:])
        yield ("op", m.group(0), line)
        i += len(m.group(0))


def check(path, extra_known):
    src = open(path, encoding="utf-8").read()
    toks = list(tokens(src))
    stack = []
    declared = set()
    used = {}
    prev = None
    for idx, (kind, val, line) in enumerate(toks):
        if kind == "name" and val in KEYWORDS:
            if val in ("function", "if", "do", "repeat"):
                # "while x do" / "for x do": do açar, while/for açmaz
                stack.append((val, line))
            elif val == "end":
                if not stack:
                    print(f"{path}:{line}: fazladan 'end'")
                    return False
                stack.pop()
            elif val == "until":
                if not stack or stack[-1][0] != "repeat":
                    print(f"{path}:{line}: eşsiz 'until'")
                    return False
                stack.pop()
        elif kind == "name":
            p = toks[idx - 1] if idx else None
            if p and p[0] == "op" and p[1] in (".", ":"):
                pass
            elif p and p[0] == "name" and p[1] in ("local", "function", "for"):
                declared.add(val)
            else:
                nxt = toks[idx + 1] if idx + 1 < len(toks) else None
                if nxt and nxt[0] == "op" and nxt[1] == "=" and p and p[0] == "op" and p[1] in ("{", ","):
                    pass  # tablo alanı { a = 1 }
                else:
                    used.setdefault(val, line)
        prev = (kind, val)
    if stack:
        print(f"{path}: kapanmayan bloklar: {stack[-5:]}")
        return False
    # parametreler ve çoklu local / for değişkenleri
    for m in re.finditer(r"function\s*[\w.:]*\s*\(([^)]*)\)", src):
        for a in m.group(1).split(","):
            a = a.strip()
            if a and a != "...":
                declared.add(a)
    for m in re.finditer(r"\blocal\s+([\w\s,]+?)\s*(?:=|\n)", src):
        for a in m.group(1).split(","):
            declared.add(a.strip())
    for m in re.finditer(r"\bfor\s+([\w\s,]+?)\s+in\b", src):
        for a in m.group(1).split(","):
            declared.add(a.strip())
    unknown = sorted((n, l) for n, l in used.items() if n not in declared and n not in extra_known)
    print(f"{path}: bloklar dengeli; bildirilmemiş adlar (global olmalı):")
    for n, l in unknown:
        print(f"   {n} (ilk satır {l})")
    return True


if __name__ == "__main__":
    ok = all(check(p, set()) for p in sys.argv[1:])
    sys.exit(0 if ok else 1)
