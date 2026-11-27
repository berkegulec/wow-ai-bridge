"""Yerel bir ad bildiriminden önce metinde geçiyorsa (ileri bildirim yoksa) uyarır."""
import re
import sys

src = open(sys.argv[1], encoding="utf-8").read()
# yorumları ve dizeleri kaba biçimde sil (satır sayısı korunur)
def blank(m):
    return re.sub(r"[^\n]", " ", m.group(0))
code = re.sub(r"--\[(=*)\[.*?\]\1\]", blank, src, flags=re.S)
code = re.sub(r"--[^\n]*", blank, code)
code = re.sub(r'"(?:\\.|[^"\\\n])*"', blank, code)
code = re.sub(r"'(?:\\.|[^'\\\n])*'", blank, code)
lines = code.split("\n")

decl = {}
for i, line in enumerate(lines, 1):
    m = re.match(r"\s*local\s+function\s+(\w+)", line)
    if m:
        decl.setdefault(m.group(1), []).append(i)
        continue
    m = re.match(r"^local\s+([\w\s,]+?)\s*(=|$)", line)
    if m:
        for n in m.group(1).split(","):
            decl.setdefault(n.strip(), []).append(i)

bad = 0
for name, where in decl.items():
    first_decl = min(where)
    for i, line in enumerate(lines[: first_decl - 1], 1):
        if re.search(r"(?<![\w.:])" + re.escape(name) + r"(?!\w)", line):
            print(f"{name}: satır {i}'de kullanılmış, bildirimi satır {first_decl}")
            bad += 1
            break
print("tamam" if bad == 0 else f"{bad} sorun")
