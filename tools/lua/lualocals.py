"""Lua 5.1 sınırı: ana parçada (chunk) aynı anda en fazla 200 etkin yerel.
Sütun 0'daki 'local' satırlarını sayar. Sütun 0'da yalnız 'do' olan satır bir blok
açar; sütun 0'da '-- ... bloğu' yorumlu 'end' onu kapatır ve içindeki yereller düşer.
Bloğun önü, içi ve arkası ayrı yazılır; en yüksek etkin sayı sınırla karşılaştırılır."""
import re
import sys

LIMIT = 200
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")


def count(line):
    if re.match(r"local\s+function\s+\w+", line):
        return 1
    m = re.match(r"local\s+([\w\s,]+?)\s*(=|$)", line)
    return len([x for x in m.group(1).split(",") if x.strip()]) if m else 0


before = inner = after = 0
section = "before"
peak = 0
for line in lines:
    if section == "before" and re.match(r"do\s*$", line):
        section = "inner"
        continue
    if section == "inner" and re.match(r"end\s*--.*blo", line):
        section = "after"
        continue
    n = count(line)
    if section == "before":
        before += n
    elif section == "inner":
        inner += n
    else:
        after += n
    active = before + (inner if section == "inner" else 0) + after
    peak = max(peak, active)

print(f"blok önü {before}, blok içi {inner}, blok arkası {after}")
print(f"en yüksek etkin: {peak} / {LIMIT}", "tamam" if peak <= LIMIT else "SINIRI AŞIYOR")
