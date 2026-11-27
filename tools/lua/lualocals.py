"""Lua 5.1 sınırı: ana parçada (chunk) aynı anda en fazla 200 etkin yerel.
Sütun 0'daki 'local' satırlarını sayar. Sütun 0'da yalnız 'do' olan satır bir blok
açar; sütun 0'da yorumlu 'end' ('end -- ... bloğu') onu kapatır ve içindeki yereller
düşer. Dosya düzeyi toplam ve her bloğun kendi sayısı yazılır; en yüksek etkin sayı
(dosya düzeyi + o an açık blok) sınırla karşılaştırılır."""
import re
import sys

LIMIT = 200
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")


def count(line):
    if re.match(r"local\s+function\s+\w+", line):
        return 1
    m = re.match(r"local\s+([\w\s,]+?)\s*(=|$)", line)
    return len([x for x in m.group(1).split(",") if x.strip()]) if m else 0


top = 0  # dosya düzeyi
inner = None  # açık bloğun yerelleri (yoksa None)
blocks = []  # (başladığı satır, yerel sayısı, o andaki en yüksek etkin)
start = 0
peak = 0
for number, line in enumerate(lines, 1):
    if inner is None and re.match(r"do\s*$", line):
        inner, start = 0, number
        continue
    if inner is not None and re.match(r"end\s*--", line):
        blocks.append((start, inner, top + inner))
        inner = None
        continue
    n = count(line)
    if inner is None:
        top += n
    else:
        inner += n
    peak = max(peak, top + (inner or 0))

print(f"dosya düzeyi {top}")
for start, n, active in blocks:
    print(f"  blok (satır {start}): {n} yerel, içindeyken etkin {active}")
print(f"en yüksek etkin: {peak} / {LIMIT}", "tamam" if peak <= LIMIT else "SINIRI AŞIYOR")
