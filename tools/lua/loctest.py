"""İngilizce arayüz denetimi: ClaudeChat.lua'daki çeviri anahtarları Locale_en.lua'da var mı?

Anahtar Türkçe yazının kendisi: L"..." çağrıları ve dosya düzeyinde kurulup Feat.localize ya
da kullanıldığı yerde çevrilen tablolar (APP_TEXT, PREFIX, hazır sorular, ayarlar, zindan
kartı etiketleri, yuva ve kalite adları...). Denetler: eksik ve kullanılmayan anahtar, %s/%d sırası, |c...|r sayısı,
İngilizcede kalmış Türkçe harf.

python tools/lua/loctest.py ClaudeChat/ClaudeChat.lua ClaudeChat/Locale_en.lua [--eksik]
"""
import re
import sys

p = sys.argv[1]
src = open(p, encoding="utf-8").read()
LIT = r'"((?:[^"\\\n]|\\.)*)"'

keys = []


def add(k):
    if k not in keys:
        keys.append(k)


def block(start_pat, end_pat):
    a = code.index(start_pat)
    b = code.index(end_pat, a)
    return code[a:b]


# 1) L"..." çağrıları (yorumlar dışında)
code = re.sub(r"--\[(=*)\[.*?\]\1\]", "", src, flags=re.S)
code_lines = []
for line in code.split("\n"):
    # dizge dışındaki -- yorumunu at
    out, q, j = "", False, 0
    while j < len(line):
        c = line[j]
        if c == "\\" and q:
            out += line[j:j + 2]; j += 2; continue
        if c == '"':
            q = not q
        if not q and line.startswith("--", j):
            break
        out += c; j += 1
    code_lines.append(out)
code = "\n".join(code_lines)

# 2) Dosya düzeyinde kurulup Feat.localize / kullanıldığı yerde çevrilenler
file_level = []
file_level.append(re.search(r'local TITLE = ' + LIT, code).group(1))
for name in ("TEXT_READY", "TEXT_SENT", "TEXT_COPY"):
    file_level.append(re.search(r"local " + name + " = " + LIT, code).group(1))
for name in ("local APP_TEXT = {", "local PREFIX = {", "local QUICK_QUESTIONS = {", "Tr.MODE_TEXT = {",
             "Remind.WHEN = {", "local CHANNEL_NAMES = {", "local WINDOW_TEXT = {", "local SLOT_NAMES = {",
             "local QUALITY_NAMES = {"):
    seg = block(name, "\n}" if name in ("local APP_TEXT = {", "local QUICK_QUESTIONS = {") else "}\n")
    for m in re.finditer(LIT, seg):
        t = m.group(1)
        is_key = seg[m.start() - 1:m.start()] == "[" and seg[m.end():m.end() + 1] == "]"
        if not is_key and re.search(r"[A-Za-zçğıöşüÇĞİÖŞÜ]{2,}", t):
            file_level.append(t)
for m in re.finditer(r"BINDING_NAME_CLAUDECHAT_\w+ = " + LIT, code):
    file_level.append(m.group(1))
seg = block("Feat.SETTINGS = {", "local function defaultHelp()")
for m in re.finditer(r"(?:title|label|help) = " + LIT, seg):
    file_level.append(m.group(1))
# Phrase categories (L(c.cat) at use); the tr/en texts are picked by language, not translated.
seg = block("Feat.PHRASES = {", "\n}\n")
for m in re.finditer(r"cat = " + LIT, seg):
    file_level.append(m.group(1))
seg = block("Feat.CARD_COLORS, Feat.CARD_LABELS", "end\n")
for m in re.finditer(r'\[' + LIT + r'\]|(\b[A-Z][a-z]+) =', seg):
    file_level.append(m.group(1) or m.group(2))

for m in re.finditer(r"\bL" + LIT, code):
    add(m.group(1))
for t in file_level:
    add(t)


en_src = open(sys.argv[2], encoding="utf-8").read()
en = {}
for m in re.finditer(r'^  \[' + LIT + r'\] = ' + LIT + r',$', en_src, re.M):
    en[m.group(1)] = m.group(2)

FMT = re.compile(r"%[-0-9.]*[sdfx%]")
# Türkçe kalabilecekler: komut adları, dosya adı, dil adı
ALLOWED_TR = ("/cevir", "Türkçe", "Dil / Language")
problems = []
missing = [k for k in keys if k not in en]
unused = [k for k in en if k not in keys]
for k in missing:
    problems.append("eksik: " + k)
for k in unused:
    problems.append("kullanılmıyor: " + k)
for k, v in en.items():
    # %% düz yüzde işareti: yeri dile göre değişebilir ("%45" / "45%")
    if [f for f in FMT.findall(k) if f != "%%"] != [f for f in FMT.findall(v) if f != "%%"]:
        problems.append(f"biçim uyuşmuyor: {k!r} -> {v!r}")
    if k.count("|c") != v.count("|c") or k.count("|r") != v.count("|r"):
        problems.append(f"renk kodu uyuşmuyor: {k!r} -> {v!r}")
    if re.search(r"[çğıöşüÇĞİÖŞÜ]", v) and not any(a in v for a in ALLOWED_TR):
        problems.append(f"İngilizcede Türkçe harf: {v!r}")
if "--eksik" in sys.argv:
    for k in missing:
        print(f'  ["{k}"] = "",')
    sys.exit(0)
for line in problems:
    print(line)
print(f"anahtar {len(keys)}, çeviri {len(en)}, sorun {len(problems)}")
sys.exit(1 if problems else 0)
