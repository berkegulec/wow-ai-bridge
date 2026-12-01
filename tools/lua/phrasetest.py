"""ClaudeChat.lua quick English phrases and the abbreviation glossary (Feat.Phrase).

Loads the whole addon with the mocked WoW UI of uitest.py (its prelude is reused as is) in
the Lua 5.1 DLL, captures the chat message filters and the SetItemRef callback, and checks:
incoming lines with abbreviations get a [?] link (group lines next to [Çevir], public lines
alone), everyday words alone and words inside item links do not, the player's own lines and
the setting; [?] prints each term with its meaning; who whispered and who posted LFM last
(a Battle.net |K code is never a /w target); the "İfadeler" submenu of the quick menu, its
categories, the prefix of each target (/w LFM poster for "Grup isteme", /w last whisperer,
/p, /raid, /i, /g on right click, none when alone), nothing sent by the addon (only the
game's chat box opened); [İfadelerime ekle] under a /cevir answer, the saved list, Ctrl+click
delete; /ai sozluk; the English interface.

Usage: python tools/lua/phrasetest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
ui = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "uitest.py"), encoding="utf-8").read()
start = ui.index("prelude = r'''") + len("prelude = r'''")
base_prelude = ui[start:ui.index("'''", start)]

static_ok = True
static_msgs = []


def static(label, ok):
    global static_ok
    static_ok = static_ok and ok
    static_msgs.append(("OK    " if ok else "FAIL  ") + label)


phrase_part = src[src.index("Feat.PHRASES = {"):src.index("-- Rehber modu:")]
static("the phrase code never sends chat (no SendChat / SendChatMessage)",
       "SendChat" not in phrase_part)
static("the phrase code replaces no Blizzard function (no ChatFrame_OpenChat = / SetItemRef =)",
       "ChatFrame_OpenChat =" not in phrase_part and "SetItemRef =" not in phrase_part)
static("Tr.click only handles addon:claudechat: links", '"^addon:claudechat:(%a+):(%d+)"' in src)

common = r'''
local failed = 0
local function check(label, ok, got)
  if not ok then failed = failed + 1 end
  log((ok and "OK    " or "FAIL  ") .. label .. (ok and "" or ("\n      got: " .. tostring(got))))
end
local clock = 1000
function GetTime() return clock end
local filters, callbacks, opened, chatLines = {}, {}, {}, {}
function ChatFrame_AddMessageEventFilter(event, fn) filters[event] = fn end
ChatFrame_OpenChat = function(text) opened[#opened + 1] = text end
EventRegistry = {
  RegisterCallback = function(_, event, fn) callbacks[event] = fn end,
  TriggerEvent = function() end,
}
SELECTED_CHAT_FRAME = { AddMessage = function(_, text) chatLines[#chatLines + 1] = text end }
local inGroup, inRaid, inGuild, ctrl = false, false, false, false
function IsInGroup(cat) return cat == nil and inGroup end
function IsInRaid() return inRaid end
function IsInGuild() return inGuild end
function IsControlKeyDown() return ctrl end
LE_PARTY_CATEGORY_INSTANCE = 2

local loader
for _, f in ipairs(frames) do
  if f._events and f._events.ADDON_LOADED then loader = f end
end
fire(loader, "OnEvent", "ADDON_LOADED", "ClaudeChat")
fire(loader, "OnEvent", "PLAYER_LOGIN")
runTimers()
local DB = ClaudeChatDB

-- filter(event, msg, author, lineID): the shown message (nil when unchanged)
local lineID = 500
local function incoming(event, msg, author)
  lineID = lineID + 1
  local fn = filters[event]
  local _, shown = fn(nil, event, msg, author, "", "", "", "", 0, 0, "", 0, lineID)
  return shown, lineID
end
local function click(link)
  clock = clock + 1 -- Tr.click ignores the same link twice in one frame
  callbacks.SetItemRef(nil, link)
end
local function linkOf(text, kind)
  return text and text:match("|H(addon:claudechat:" .. kind .. ":%d+:0)|h")
end
local quickBtn
for _, f in ipairs(frames) do if f._kind == "Button" and (f._text == "Hazır sorular" or f._text == "Quick questions") then quickBtn = f end end
local function menuRows()
  local rows = {}
  for _, b in ipairs(ClaudeChatMenu and ClaudeChatMenu.buttons or {}) do
    if b._shown then rows[#rows + 1] = b end
  end
  return rows
end
local function row(pattern)
  for _, b in ipairs(menuRows()) do
    if b.text._text:find(pattern, 1, true) then return b end
  end
end
local function openQuick()
  if ClaudeChatMenu and ClaudeChatMenu._shown then ClaudeChatMenu:Hide() end
  quickBtn:Click()
end
check("quick questions button found", quickBtn ~= nil)
check("filters installed for whisper and channel", filters.CHAT_MSG_WHISPER ~= nil and filters.CHAT_MSG_CHANNEL ~= nil)
'''

tests_tr = r'''
-- A group / whisper line: [Çevir] and [?]
local shown, wid = incoming("CHAT_MSG_WHISPER", "lf2m sfk, need heals pst", "Thrall-Forever")
check("whisper with abbreviations: [Çevir] and [?]", linkOf(shown, "tr") and linkOf(shown, "gl"), shown)
-- A public line: [?] only
local pub = incoming("CHAT_MSG_CHANNEL", "LFM SFK need tank, pst", "Jaina")
check("public line: [?] alone, no [Çevir]", linkOf(pub, "gl") and not linkOf(pub, "tr"), pub)
-- Only everyday words: nothing
check("weak words alone (pull, trap, buff): no link", incoming("CHAT_MSG_CHANNEL", "pull the trap and buff me", "Bob") == nil)
check("plain public line: no link", incoming("CHAT_MSG_CHANNEL", "hello everyone", "Bob") == nil)
check("a word inside an item link does not count",
  incoming("CHAT_MSG_CHANNEL", "selling |cff1eff00|Hitem:123::::|h[Wts Afk Bracers]|h|r cheap", "Bob") == nil)
check("own line ignored", incoming("CHAT_MSG_CHANNEL", "lfm sfk", "Berk") == nil)
check("own line with realm ignored", incoming("CHAT_MSG_CHANNEL", "lfm sfk", "Berk-Forever") == nil)

-- [?] explains each term once, in order
local before = #chatLines
click(linkOf(shown, "gl"))
local printedNow = table.concat(chatLines, "\n", before + 1)
check("[?]: lfm explained (lf2m counted as lfm)", printedNow:find("lfm|r (looking for more): Grup eksik oyuncu arıyor", 1, true), printedNow)
check("[?]: sfk, heals and pst too", printedNow:find("sfk|r (Shadowfang Keep)", 1, true) and printedNow:find("heals|r", 1, true)
  and printedNow:find("pst|r (please send tell): Fısılda", 1, true), printedNow)
check("[?]: weak word with a strong one is explained", (function()
  local s = incoming("CHAT_MSG_PARTY", "oom, pull slower", "Ana")
  before = #chatLines
  click(linkOf(s, "gl"))
  local t = table.concat(chatLines, "\n", before + 1)
  return t:find("oom|r", 1, true) and t:find("pull|r: Düşmanı gruba çekmek", 1, true)
end)())

-- Setting off: no [?] anywhere, [Çevir] stays
DB.glossHints = false
check("setting off: public line unchanged", incoming("CHAT_MSG_CHANNEL", "LFM SFK need tank", "Jaina2") == nil)
local s2 = incoming("CHAT_MSG_PARTY", "oom", "Ana")
check("setting off: group line keeps [Çevir], no [?]", linkOf(s2, "tr") and not linkOf(s2, "gl"), s2)
DB.glossHints = nil

-- Battle.net whisper: never a /w target
incoming("CHAT_MSG_BN_WHISPER", "brb", "|Kq5|k")

-- The quick menu's submenu
openQuick()
local entry = row("İfadeler: hazır İngilizce cümleler")
check("quick menu has the Phrases entry", entry ~= nil)
entry:Click("LeftButton")
check("submenu: four categories, my phrases and the glossary", row("Grup isteme ›") and row("Zindan içi ›") and row("Ticaret ›")
  and row("Vedalaşma ›") and row("İfadelerim (0) ›") and row("Kısaltma sözlüğü"))
row("Grup isteme ›"):Click("LeftButton")
local first = row("Grubunuza katılabilir miyim?")
check("category rows: Turkish meaning then the English line", first and first.text._text == "Grubunuza katılabilir miyim?  |cff8a8a8aHi, can I join your group?|r", first and first.text._text)
check("category has back and hint rows", row("« Geri") and row("(Sol tık: grup ya da son fısıldayan"))
first:Click("LeftButton")
-- Jaina2's line came while the hint was off: still the latest LFM poster
check("Grup isteme alone: /w to the last LFM poster", opened[#opened] == "/w Jaina2 Hi, can I join your group?", opened[#opened])

local function pick(cat, text, mouse)
  openQuick()
  row("İfadeler: hazır İngilizce cümleler"):Click("LeftButton")
  row(cat .. " ›"):Click("LeftButton")
  local n = #opened
  row(text):Click(mouse or "LeftButton")
  return #opened > n and opened[#opened] or nil
end
check("other category alone: /w the last whisperer", pick("Ticaret", "Fiyatı ne kadar?") == "/w Thrall-Forever How much do you want for it?")
inGroup = true
local got = pick("Zindan içi", "Hazırım")
check("in a party: /p", got == "/p Ready.", got)
inRaid = true
check("in a raid: /raid", pick("Zindan içi", "Hazırım") == "/raid Ready.")
inRaid = false
IsInGroup = function(cat) if cat == 2 then return true end return inGroup end
check("in an instance group: /i", pick("Zindan içi", "Hazırım") == "/i Ready.")
IsInGroup = function(cat) return cat == nil and inGroup end
inGroup = false
check("right click without a guild: nothing opened", pick("Vedalaşma", "İyi geceler", "RightButton") == nil)
inGuild = true
check("right click: /g", pick("Vedalaşma", "İyi geceler", "RightButton") == "/g Good night all!")
clock = clock + 20 * 60
check("alone, nobody recent: no prefix (say)", pick("Grup isteme", "Davet eder misin?") == "Could you invite me please?")
check("nothing sent by the addon itself", not tostring(rawget(K, "lastPayload") or ""):find("Good night", 1, true))

-- /cevir answer -> [İfadelerime ekle]
SlashCmdList.CLAUDECEVIR("Grubunuza katılabilir miyim")
runTimers()
local tid
for id, p in pairs(DB.pending) do if p.kind == "tren" then tid = id end end
check("/cevir sends a tren side request", tid ~= nil)
K.onInbox({ answers = { { id = tid, ok = true, text = "Can I join your group?" } } })
runTimers()
local trLine = chatLines[#chatLines]
check("translation line has [Sohbete yaz] and [İfadelerime ekle]", linkOf(trLine, "trw") and linkOf(trLine, "trp"), trLine)
click(linkOf(trLine, "trp"))
check("saved with its Turkish source", DB.phrases and #DB.phrases == 1 and DB.phrases[1].en == "Can I join your group?"
  and DB.phrases[1].tr == "Grubunuza katılabilir miyim", DB.phrases and DB.phrases[1] and DB.phrases[1].en)
click(linkOf(trLine, "trp"))
check("saved once", #DB.phrases == 1 and chatLines[#chatLines]:find("zaten kayıtlı", 1, true), chatLines[#chatLines])
openQuick()
row("İfadeler: hazır İngilizce cümleler"):Click("LeftButton")
check("my phrases count", row("İfadelerim (1) ›") ~= nil)
row("İfadelerim (1) ›"):Click("LeftButton")
local mine = row("Can I join your group?")
check("my phrase row with its Turkish source", mine and mine.text._text:find("Grubunuza katılabilir miyim", 1, true) == 1, mine and mine.text._text)
mine:Click("LeftButton")
check("my phrase into the chat box", opened[#opened] == "Can I join your group?", opened[#opened])
openQuick()
row("İfadeler: hazır İngilizce cümleler"):Click("LeftButton")
row("İfadelerim (1) ›"):Click("LeftButton")
ctrl = true
local n = #opened
row("Can I join your group?"):Click("LeftButton")
ctrl = false
check("Ctrl+click deletes, opens nothing", #DB.phrases == 0 and #opened == n)

-- /ai sozluk
before = #chatLines
SlashCmdList.CLAUDECHAT("sozluk LF3M")
check("/ai sozluk lf3m", chatLines[#chatLines]:find("lfm|r (looking for more)", 1, true), chatLines[#chatLines])
SlashCmdList.CLAUDECHAT("sozluk zzz")
local t = table.concat(chatLines, "\n", before + 1)
check("/ai sozluk unknown: says so and lists the terms", t:find("\"zzz\" sözlükte yok.", 1, true) and t:find("aggro, agro", 1, true), t)
local count = 0
for _ in t:match("Sözlük: ([^.]*)"):gmatch("[^,]+") do count = count + 1 end
check("glossary has about 60 terms", count >= 55, count)

-- The setting row exists
SlashCmdList.CLAUDECHAT("ayarlar")
local found
for _, f in ipairs(frames) do if f._text == "Sohbette kısaltma ipucu [?]" then found = true end end
check("settings row", found)

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

tests_en = r'''
local shown = incoming("CHAT_MSG_CHANNEL", "LFM SFK need tank", "Jaina")
local before = #chatLines
click(linkOf(shown, "gl"))
local t = table.concat(chatLines, "\n", before + 1)
check("EN: English meaning", t:find("lfm|r (looking for more): The group needs more players; whisper to join", 1, true), t)
openQuick()
row("Phrases: ready English lines"):Click("LeftButton")
check("EN: categories in English", row("Asking for a group ›") and row("My phrases (0) ›"))
row("Asking for a group ›"):Click("LeftButton")
local first = menuRows()[2]
check("EN: rows show only the English line", first and first.text._text == "Hi, can I join your group?", first and first.text._text)
first:Click("LeftButton")
check("EN: same prefix logic", opened[#opened] == "/w Jaina Hi, can I join your group?", opened[#opened])

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
locale_src = open(os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), "Locale_en.lua"), encoding="utf-8").read()


def run(locale, tests, name):
    prelude = base_prelude.replace("local reloaded", 'LOCALE = "' + locale + '"\nlocal reloaded')
    loc = "(function(...)\n" + locale_src + "\nend)(\"ClaudeChat\", ns)\n"
    chunk = (prelude + loc + "\nlocal chunk = function(...)\n" + src + "\nend\nchunk(\"ClaudeChat\", ns)\n"
             + common + tests).encode("utf-8")
    L = lua.luaL_newstate()
    lua.luaL_openlibs(L)
    r = lua.luaL_loadbuffer(L, chunk, len(chunk), name.encode())
    if r == 0:
        r = lua.lua_pcall(L, 0, 1, 0)
    res = lua.lua_tolstring(L, -1, None)
    return r, res.decode("utf-8", "replace") if res else "(empty)"


r1, t1 = run("trTR", tests_tr, "=phrasetest")
r2, t2 = run("enUS", tests_en, "=phrasetest-en")
sys.stdout.reconfigure(encoding="utf-8")
print("\n".join(static_msgs))
print(("ERROR: " if r1 else "") + t1)
print("-- English interface")
print(("ERROR: " if r2 else "") + t2)
sys.exit(1 if r1 or r2 or "FAILED" in t1 or "FAILED" in t2 or not static_ok else 0)
