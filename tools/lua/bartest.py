"""Eylem çubuğuna yetenek dizme (Feat.placeBar / Feat.undoBar / Feat.barSlot) sahte bir
eylem çubuğu, imleç, yetenek kitabı (yeni ve Classic API'leri) ve makrolarla."""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
body = src[src.index("-- quiet: eylem çubuğu dizilirken"):src.index("-- Takipteki görev:")]

prelude = r'''
local out = {}
local function log(...) local t = {} for i = 1, select("#", ...) do t[#t+1] = tostring((select(i, ...))) end out[#out+1] = table.concat(t, " ") end
local function check(label, ok) log((ok and "TAMAM " or "HATA  ") .. label) end
function strtrim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local function safe(fn, ...) local ok, a, b, c = pcall(fn, ...) if ok then return a, b, c end log("SAFE HATA: " .. tostring(a)) end
local function utf8sub(s, n) return tostring(s):sub(1, n) end
local function display(kind, t) log("YAZI: " .. tostring(t)) end
local function actionLink(kind, n, e, label) return "<" .. kind .. ":" .. label .. ">" end
local DB = {}
local function charKey() return "Berk-Forever" end
function time() return 1800000000 end
local Feat = {}
local function L(text) return text end -- Türkçe arayüz: çevirisiz
local combat = false
function InCombatLockdown() return combat end

-- Eylem çubuğu ve imleç
local actions, cursor = {}, nil
function GetCursorInfo() return cursor and cursor.kind end
function ClearCursor() cursor = nil end
function PlaceAction(slot) local prev = actions[slot] actions[slot] = cursor cursor = prev end
function PickupAction(slot) cursor = actions[slot] actions[slot] = nil end
function GetActionInfo(slot) local a = actions[slot] if a then return a.kind, a.id end end
for i = 1, 12 do _G["ActionButton" .. i] = { action = i } end

-- Yetenekler (yeni API)
local known = { [100] = "Charge", [78] = "Heroic Strike", [772] = "Rend", [999] = "Eski Büyü" }
local function byName(n) for id, name in pairs(known) do if name:lower() == tostring(n):lower() then return id end end end
C_Spell = {
  GetSpellInfo = function(n) local id = byName(n) if id then return { spellID = id, name = known[id] } end end,
  PickupSpell = function(id) if known[id] then cursor = { kind = "spell", id = id } end end,
}
function IsPlayerSpell(id) return known[id] ~= nil end

-- Makrolar: yeni makro başa eklenir (gerçekteki gibi sıra, yani numaralar kayar)
local macros = { { name = "Eski" } }
function GetMacroIndexByName(n) for i, m in ipairs(macros) do if m.name == n then return i end end return 0 end
function GetMacroInfo(i) return macros[i] and macros[i].name end
function GetNumMacros() return 0, #macros end
function CreateMacro(n, icon, body, per) table.insert(macros, 1, { name = n, body = body }) return 1 end
function EditMacro(i, n, icon, body) macros[i].body = body return i end
function PickupMacro(i) if macros[i] then cursor = { kind = "macro", id = i } end end
MAX_CHARACTER_MACROS, MAX_ACCOUNT_MACROS = 18, 120

-- Çanta
function GetItemCount(n) return n == "Hearthstone" and 1 or 0 end
function PickupItem(n) if n == "Hearthstone" or n == 6948 then cursor = { kind = "item", id = 6948 } end end

local function bar(slot) local a = actions[slot] return a and (a.kind .. ":" .. tostring(a.id)) or "boş" end
'''

tests = r'''
-- Başlangıç: 1'de eski büyü, 2'de "Eski" makrosu, 3 ve sonrası boş
actions[1] = { kind = "spell", id = 999 }
actions[2] = { kind = "macro", id = 1 }
local entry = {
  m = { { name = "Saldiri", body = "/startattack\n/cast Heroic Strike" } },
  b = { { slot = 1, name = "Charge" }, { slot = 2, name = "heroic strike" }, { slot = 3, name = "Rend (Rank 2)" },
        { slot = 4, name = "Battle Shout" }, { slot = 5, name = "Saldiri" }, { slot = 10, name = "Hearthstone" } },
}
Feat.placeBar(entry)
log("çubuk: 1=" .. bar(1), "2=" .. bar(2), "3=" .. bar(3), "4=" .. bar(4), "5=" .. bar(5), "10=" .. bar(10))
check("büyüler dizildi (ad büyük/küçük harf ve rütbe yok sayıldı)", bar(1) == "spell:100" and bar(2) == "spell:78" and bar(3) == "spell:772")
check("bilinmeyen büyü boş kaldı", bar(4) == "boş")
check("cevaptaki makro oluşturulup kondu", bar(5) == "macro:1" and macros[1].name == "Saldiri")
check("çantadaki eşya kondu", bar(10) == "item:6948")
check("imleç boş", cursor == nil)
check("yedek kaydedildi", DB.barUndo and DB.barUndo["Berk-Forever"] and #DB.barUndo["Berk-Forever"].slots == 5)

-- Geri al: "Eski" makrosunun numarası yeni makro yüzünden 1'den 2'ye kaydı
Feat.undoBar()
log("geri: 1=" .. bar(1), "2=" .. bar(2), "3=" .. bar(3), "5=" .. bar(5), "10=" .. bar(10))
check("eski düzen geri geldi (makro adıyla bulundu)", bar(1) == "spell:999" and bar(2) == "macro:2" and bar(3) == "boş" and bar(5) == "boş" and bar(10) == "boş")
check("yedek silindi", DB.barUndo["Berk-Forever"] == nil)
Feat.undoBar()

-- Dövüşte: dokunulmaz
combat = true
Feat.placeBar(entry)
check("dövüşte çubuk değişmedi", bar(1) == "spell:999")
combat = false

-- Duruş/biçim çubuğu: 1. tuş 73. yuvada
for i = 1, 12 do _G["ActionButton" .. i].action = 72 + i end
Feat.placeBar({ b = { { slot = 1, name = "Charge" } } })
check("duruş çubuğunda 73. yuvaya kondu", bar(73) == "spell:100" and bar(1) == "spell:999")
-- Düğme yoksa sayfa hesabı: 2. sayfa, 1. tuş = 13. yuva
for i = 1, 12 do _G["ActionButton" .. i] = nil end
function GetActionBarPage() return 2 end
function GetBonusBarOffset() return 0 end
check("2. sayfada 1. tuş 13. yuva", Feat.barSlot(1) == 13)
function GetActionBarPage() return 1 end
function GetBonusBarOffset() return 1 end
check("duruş çubuğu hesabı: 73", Feat.barSlot(1) == 73)

-- Classic: adla bulunamayan büyü yetenek kitabında; en yüksek rütbe seçilir
for i = 1, 12 do _G["ActionButton" .. i] = { action = i } end
C_Spell, C_SpellBook = nil, nil
function GetSpellInfo() return nil end
function PickupSpell(id) if id == 78 or id == 284 or id == 100 then cursor = { kind = "spell", id = id } end end
IsPlayerSpell = nil
local book = { { "Heroic Strike", 78 }, { "Heroic Strike", 284 }, { "Charge", 100 }, { "Shoot", 0, "FUTURESPELL" } }
function GetNumSpellTabs() return 1 end
function GetSpellTabInfo() return "General", nil, 0, #book end
function GetSpellBookItemName(i) return book[i][1] end
function GetSpellBookItemInfo(i) return book[i][3] or "SPELL", book[i][2] end
Feat.placeBar({ b = { { slot = 6, name = "Heroic Strike" }, { slot = 7, name = "Shoot" } } })
check("Classic: en yüksek rütbe (284)", bar(6) == "spell:284")
check("Classic: öğrenilmemiş büyü konmadı", bar(7) == "boş")
return table.concat(out, "\n")
'''

chunk = (prelude + body + tests).encode("utf-8")
lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
L = lua.luaL_newstate()
lua.luaL_openlibs(L)
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=bartest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
text = (lua.lua_tolstring(L, -1, None) or b"").decode("utf-8", "replace")
sys.stdout.reconfigure(encoding="utf-8")
print(text if r == 0 else "LUA HATASI: " + text)
sys.exit(0 if r == 0 and "HATA  " not in text and "SAFE HATA" not in text else 1)
