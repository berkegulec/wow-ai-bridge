"""ClaudeChat.lua'nın 0.6 parçalarını (çanta/banka/karakter dökümü ve 0.6 bloğu)
sahte oyun API'leriyle OBS'nin lua51.dll'inde çalıştırır."""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
ctx_body = src[src.index("local QUALITY_NAMES"):src.index("-- Soruya eklenmiş görev ve eşyalar")]
feat_start = src.index("-- 0.6: sınama")
feat_start = src.rindex("\n----", 0, feat_start)
feat_end = src.index("end -- 0.6 özellikleri") + len("end -- 0.6 özellikleri")
feat_body = src[feat_start:feat_end]

prelude = r'''
local out = {}
local function log(...) local t = {} for i = 1, select("#", ...) do t[#t+1] = tostring((select(i, ...))) end out[#out+1] = table.concat(t, " ") end
function strtrim(s) return (tostring(s):gsub("^%s+", ""):gsub("%s+$", "")) end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
tinsert = table.insert
date = os.date
UISpecialFrames = {}
local function plain(v) return v end
local function safe(fn, ...) local ok, a, b, c = pcall(fn, ...) if ok then return a, b, c end log("SAFE HATA: " .. tostring(a)) end
local function clean(s) return (tostring(s or ""):gsub("\n", " ")) end
local function utf8sub(s, n) return tostring(s):sub(1, n) end
local function plainAnswer(s) return clean(s) end
local VERSION = "0.6.0"
local TITLE = "AI Sohbet"
local ANSWER_TIMEOUT = 360
local SLOT_NAMES = { [5] = "Göğüs", [16] = "Ana el" }
local INV_SLOTS = { INVTYPE_CHEST = { 5 }, INVTYPE_WEAPON = { 16, 17 } }
local function bagText() return "Çanta: 12/64 yer boş" end
local now = 1800000000
function time() return now end
function GetTime() return 1000 end
NUM_BAG_SLOTS = 4
Enum = { BagIndex = { Backpack = 0, Bag_1 = 1, Bag_2 = 2, Bag_3 = 3, Bag_4 = 4, ReagentBag = 5,
  CharacterBankTab_1 = 6, CharacterBankTab_2 = 7, AccountBankTab_1 = 12, Bank = -1, Reagentbank = -3, Bankbag = -4 },
  PlayerInteractionType = { Banker = 8, GuildBanker = 10, AccountBanker = 68, Merchant = 5 } }
local bags = {
  [0] = { { link = "|cff1eff00|Hitem:1001::|h[Mail Vest]|h|r", count = 1, q = 2, id = 1001 } },
  [6] = { { link = "|cffffffff|Hitem:3001::|h[Gnoll Paw]|h|r", count = 4, q = 1, id = 3001 }, false },
  [-1] = { { link = "|cff9d9d9d|Hitem:2001::|h[Broken Fang]|h|r", count = 2, q = 0, id = 2001 } },
  [12] = { { link = "|cffffffff|Hitem:4001::|h[Linen Cloth]|h|r", count = 20, q = 1, id = 4001 } },
}
C_Container = {
  GetContainerNumSlots = function(b) return bags[b] and #bags[b] or 0 end,
  GetContainerItemInfo = function(b, s)
    local it = bags[b] and bags[b][s]
    if it then return { hyperlink = it.link, stackCount = it.count, quality = it.q, itemID = it.id } end
  end,
}
local info = {
  [1001] = { "Mail Vest", nil, 2, 15, 10, "Armor", "Mail", 1, "INVTYPE_CHEST", nil, 523, 4 },
  [2001] = { "Broken Fang", nil, 0, 5, 0, "Junk", "Junk", 20, "", nil, 12, 15 },
  [3001] = { "Gnoll Paw", nil, 1, 5, 0, "Quest", "Quest", 20, "", nil, 0, 12 },
  [4001] = { "Linen Cloth", nil, 1, 5, 0, "Trade", "Cloth", 20, "", nil, 13, 7 },
}
local function GetItemInfoAny(link)
  local t = info[tonumber(link:match("item:(%d+)"))]
  if t then return unpack(t, 1, 12) end
end
function UnitLevel() return 17 end
function UnitClass() return "Warrior" end
function GetMoney() return 123456 end
function GetRealZoneText() return "Westfall" end
function UnitName() return "Berk" end
function GetRealmName() return "Forever" end
local DB = { journal = {}, pending = {} }
local function charKey() return UnitName("player") .. "-" .. GetRealmName() end
local Feat = {}
local function L(text) return text end -- Türkçe arayüz: çevirisiz
local testLang = "tr"
function Feat.lang() return testLang end
function Feat.spellbook() return "Yetenek kitabı (bildiği büyüler, en yüksek rütbe): General: Attack", 1 end -- spelltest.py sınar
local Side = { handlers = {} }
local Death = { logging = true, events = 0 }
local Remind = { list = function() return {} end }
local Tr = { installed = true }
function Tr.print(t) log("CHAT: " .. t) end
function Tr.link(k, n, l) return "[" .. l .. "]" end
local function display(kind, t) log("DISPLAY: " .. tostring(t)) end
local function actionLink(kind, n, e, label) return "<" .. kind .. ":" .. label .. ">" end
local offers = {}
local function offer(key, text, question, extra, run) offers[#offers+1] = { key = key, text = text, question = question, extra = extra } end
local asked = {}
local function ask(q) asked[#asked+1] = q end
local sent = {}
function Side.ask(kind, text, fields, data) sent[#sent+1] = { kind = kind, text = text, fields = fields, data = data } end
local K = { SLOTS = 150, usedSlots = 3, soundOK = true }
function K:FindVoice() return 7 end
function K:AppState() return "ready" end
local cmds = {}
function K:SendCommand(c, t) cmds[#cmds+1] = c .. "=" .. t return true end
local function buildContext() return "Bölge: Westfall" end
local function questLog() return { { id = 1 }, { id = 2 } } end
-- Her yöntemi kabul eden sahte pencere nesnesi.
local function dummy()
  local d = {}
  return setmetatable(d, { __index = function(t, k)
    if k == "GetStringHeight" then return function() return 40 end end
    if k == "GetVerticalScrollRange" or k == "GetVerticalScroll" then return function() return 0 end end
    if k == "CreateFontString" or k == "CreateTexture" then return function() return dummy() end end
    if k == "GetPoint" then return function() return "LEFT", nil, "LEFT", 1, 2 end end
    if k == "SetText" then return function(self, s) rawset(self, "_text", s) end end
    return function() end
  end })
end
function CreateFrame() return dummy() end
UIParent = dummy()
Minimap = dummy()
local frame, messages = dummy(), dummy()
local function showChat() end
local function selectSession() end
local function makeButton() return dummy() end
local function makeBackdrop() end
local buttonFontHighlight, chatFont, smallFont = {}, {}, {}
C_Timer = { After = function(_, fn) end }
function GetBuildInfo() return "1.15.8", "65000", "Nov 1 2026", 11508 end
function GetLocale() return "enUS" end
function Screenshot() end
C_Map = { SetUserWaypoint = function() end }
function InCombatLockdown() return false end
local macros = {}
function GetMacroIndexByName(n) for i, m in ipairs(macros) do if m.name == n then return i end end return 0 end
function GetNumMacros() return 5, #macros end
function CreateMacro(n, icon, body, per) macros[#macros+1] = { name = n, body = body, per = per } return #macros end
function EditMacro(i, n, icon, body) macros[i].body = body return i end
function PickupMacro(i) log("PICKUP " .. i) end
function GetCursorInfo() return nil end
C_SuperTrack = { GetSuperTrackedQuestID = function() return 42 end }
C_QuestLog = { GetQuestWatchType = function(id) if id == 7 then return 0 end end }
IsInInstance = function() return true, "party" end
GetInstanceInfo = function() return "The Deadmines" end
'''

tests = r'''
-- Banka kapları
local own, shared = Feat.bankIDs()
log("own=" .. table.concat(own, ","), "shared=" .. table.concat(shared, ","))
-- Kapalı banka: kayıt yok
log(Feat.bankText())
-- Banka açılır, kaydedilir
Feat.onEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 8)
log("open=" .. tostring(Feat.bankOpen))
Feat.saveBank()
log(Feat.bankText())
Feat.onEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 8)
log("open=" .. tostring(Feat.bankOpen), "guild=" .. tostring(Feat.isBanker(10)))
log(Feat.bankText())
-- Karakterler: başka bir karakter kaydı
DB.inv["Alt-Forever"] = { at = now - 86400, level = 30, class = "Mage", money = 5000, bags = { "Wool Cloth x40" } }
log(Feat.altsText())
-- Çıkış: görülme anı
Feat.onEvent("PLAYER_LOGOUT")
log("seen=" .. tostring(DB.seen["Berk-Forever"]))
-- Kaldığın yer: 1 saat sonra giriş
DB.journal = { { t = now - 4000, c = "Berk-Forever", e = "Westfall bölgesine girdi" }, { t = now - 3700, c = "Berk-Forever", e = "'The Defias Brotherhood' görevini aldı" }, { t = now - 3600, c = "Other-X", e = "başka" } }
DB.guide = { c = "Berk-Forever", steps = { { t = "Gryan'a git", done = true }, { t = "Defias'ları öldür" } } }
now = now + 3600
Feat.recap()
log("offer: " .. tostring(offers[1] and offers[1].text))
log("extra: " .. tostring(offers[1] and offers[1].extra))
-- /reload gibi: kısa ara, öneri yok
offers = {}
DB.seen["Berk-Forever"] = now - 30
Feat.recap()
log("reload offer: " .. tostring(offers[1]))
-- Makro
Feat.makeMacro({ name = "Charge Hamstring", body = "#showtooltip\n/cast Charge\n/cast Hamstring" })
Feat.makeMacro({ name = "Charge Hamstring", body = "/cast Charge" })
log("macros=" .. #macros, macros[1].body, tostring(macros[1].per))
Feat.makeMacro({ name = "Uzun", body = string.rep("x", 300) })
-- Takip
log("track 42=" .. tostring(Feat.questTrack(42)), "7=" .. tostring(Feat.questTrack(7)), "9=" .. tostring(Feat.questTrack(9)))
-- Zindan kartı
Feat.card("")
log("sent=" .. #sent, sent[1] and sent[1].kind, sent[1] and sent[1].text)
Feat.card("")
log("sent again=" .. #sent)
Side.handlers.zindan({ name = "The Deadmines" }, { ok = true }, "Özet: 15-21\nBoss: Rhahk'Zor - kolay\nDikkat: goblin\nnormal satır")
log("card=" .. tostring(DB.cards["The Deadmines"] and DB.cards["The Deadmines"].t))
log(Feat.cardText("Özet: a\n- Boss: b\nGörev: c\nİpucu: d\nUzun etiket burada: x"))
Feat.card("")
log("sent after cache=" .. #sent)
testLang = "en" -- dil değişti: Türkçe saklı kart yeniden sorulur
Feat.card("")
log("sent after lang change=" .. #sent, "lang=" .. tostring(DB.cards["The Deadmines"].lang))
-- İngilizce kart: etiketler Türkçedeki renge ve yazıya bağlanır
log("en card: " .. Feat.cardText("Summary: a\n- Watch out: b\nLoot: c\nQuest: d\nTip: e\nboss: f"))
-- İngilizcede para birimleri g s c
log("en coins: " .. tostring(Feat.altsText():match("para ([^,]+)")))
testLang = "tr"
log("tr coins: " .. tostring(Feat.altsText():match("para ([^,]+)")))
for i = 1, 31 do DB.cards["Z" .. i] = { t = "x", at = i } end
Side.handlers.zindan({ name = "Y" }, { ok = true }, "Özet: y")
local n = 0 for _ in pairs(DB.cards) do n = n + 1 end
log("cards=" .. n, "Z1=" .. tostring(DB.cards.Z1))
-- Bildirim, kopyala, sınama
Feat.toast({ id = 1, name = "Sohbet" }, "cevap metni")
DB.toast = false
Feat.toast({ id = 1, name = "Sohbet" }, "cevap metni")
Feat.copy({ t = "a || b\nikinci satır" })
log("copy=" .. Feat.copyFrame.text)
Feat.selfTest()
Feat.linkClicked("pencere")
Feat.linkClicked("sohbet")
log("cmds=" .. #cmds)
log(cmds[1])
Feat.reloadOffer('azaldı: 10', true) Feat.reloadOffer('azaldı: 9', true) Feat.reloadOffer('bitti')
C_UI = { Reload = function() log('RELOAD') end } Feat.reload()
return table.concat(out, "\n")
'''

chunk = (prelude + ctx_body + feat_body + tests).encode("utf-8")
lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
L = lua.luaL_newstate()
lua.luaL_openlibs(L)
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=feattest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
res = lua.lua_tolstring(L, -1, None)
sys.stdout.reconfigure(encoding="utf-8")
print(("HATA: " if r else "") + (res.decode("utf-8", "replace") if res else "(boş)"))
sys.exit(1 if r else 0)
