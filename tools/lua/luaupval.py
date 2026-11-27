"""Lua 5.1 sınırı: bir fonksiyon en fazla 60 üst değer (upvalue) kullanabilir.
Dosya düzeyindeki her fonksiyon için, gövdesinde (iç içe kapanışlar dahil) adı geçen
dosya düzeyi yerelleri sayar. Fazla sayar (gölgelemeyi görmez), eksik saymaz."""
import re
import sys

LIMIT = 60
src = open(sys.argv[1], encoding="utf-8").read()


def blank(m):
    return re.sub(r"[^\n]", " ", m.group(0))


code = re.sub(r"--\[(=*)\[.*?\]\1\]", blank, src, flags=re.S)
code = re.sub(r"--[^\n]*", blank, code)
code = re.sub(r'"(?:\\.|[^"\\\n])*"', blank, code)
code = re.sub(r"'(?:\\.|[^'\\\n])*'", blank, code)
lines = code.split("\n")

# dosya düzeyi yereller (sütun 0'da "local ...")
top = {}
for i, line in enumerate(lines, 1):
    m = re.match(r"local\s+function\s+(\w+)", line)
    if m:
        top.setdefault(m.group(1), i)
        continue
    m = re.match(r"local\s+([\w\s,]+?)\s*(=|$)", line)
    if m:
        for n in m.group(1).split(","):
            n = n.strip()
            if n:
                top.setdefault(n, i)

# dosya düzeyi fonksiyonlar: sütun 0'da başlar, sütun 0'daki "end" ile biter
worst = []
i = 0
while i < len(lines):
    m = re.match(r"(?:local\s+)?function\s+([\w.:]+)", lines[i])
    if not m:
        m2 = re.match(r"\w[\w.]*\s*=\s*function\b", lines[i])
        m = m2
    if m:
        start = i
        j = i + 1
        while j < len(lines) and not re.match(r"end\b", lines[j]) and not re.match(r"end\)", lines[j]):
            j += 1
        body = "\n".join(lines[start : j + 1])
        name = (m.group(1) if m.lastindex else lines[i].split("=")[0].strip())
        used = set()
        for ident in set(re.findall(r"(?<![\w.:])([A-Za-z_]\w*)", body)):
            # fonksiyonun kendisinden önce bildirilmiş dosya yerelleri üst değerdir
            if ident in top and top[ident] < start + 1 + 1 and ident != name:
                used.add(ident)
        worst.append((len(used), name, start + 1))
        i = j + 1
        continue
    i += 1

worst.sort(reverse=True)
for count, name, line in worst[:8]:
    flag = "  << SINIRI AŞIYOR" if count > LIMIT else ""
    print(f"{count:3d}  {name} (satır {line}){flag}")
print("tamam" if all(c <= LIMIT for c, _, _ in worst) else "SORUN VAR")
