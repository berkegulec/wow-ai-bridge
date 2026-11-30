"""ClaudeChat.lua chat translation (Tr): the [Translate] link on incoming lines, the request
sent to the app and the answer, and [Cevapla] (Reply): the "cevap" side request with the
author, the chat and a short character line, the suggested replies as links that open the
game's chat box with the chat's prefix, EventRegistry "ClaudeChat.Reply". Runs the real Tr block with a fake game API in the Lua 5.1
DLL (same runner as feattest.py). Checks that the answer is announced with the chat line
ID (EventRegistry "ClaudeChat.Translation", used by the Whispers addon) and that a
Battle.net friend's name (a |K...|k code) is printed as the code, which the game shows as
the name, and is not sent to the app.

Usage: python tools/lua/trtest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
clean_start = src.index("local function clean(text)")
clean_body = src[clean_start:src.index("\nend\n", clean_start) + 5]
tr_body = src[src.index("Tr.GROUP = {"):src.index("function Tr.install()")]

prelude = r'''
local out, failed = {}, 0
local function log(s) out[#out + 1] = s end
local function check(label, ok)
  if not ok then failed = failed + 1 end
  log((ok and "OK    " or "FAIL  ") .. label)
end
function strtrim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
function GetTime() return 1000 end
function UnitName() return "Berk" end
local function safe(fn, ...) local ok, a = pcall(fn, ...) if ok then return a end end
local function characterText() return "Karakter: seviye 12 Gece Elfi Avcı, Alliance" end
local grouped = false
local function groupText() if grouped then return "Grup: 3 kişi (seviye 12 Druid)" end end
function GetRealZoneText() return "Darkshore" end
local opened = {}
ChatFrame_OpenChat = function(text) opened[#opened + 1] = text end
local LINK_COLOR = "|cff4fc3f7"
local function L(text) return text end
local DB = {}
local Feat = { lang = function() return "tr" end }
local Tr = { lines = {}, order = {}, results = {}, counter = 0 }
local Side = { handlers = {} }
local sent = {}
function Side.ask(kind, text, fields, data) sent[#sent + 1] = { kind = kind, text = text, fields = fields, data = data } end
local printed = {}
SELECTED_CHAT_FRAME = { AddMessage = function(_, text) printed[#printed + 1] = text end }
local events = {}
EventRegistry = {}
function EventRegistry:TriggerEvent(event, ...) events[#events + 1] = { event, ... } end
'''

tests = r'''
-- Character whisper: the link is added, the name goes to the app, the answer is announced.
local _, msg = Tr.filter(nil, "CHAT_MSG_WHISPER", "Where are you?", "Thrall-Forever", "", "", "", "", 0, 0, "", 0, 501)
check("character whisper gets a [Çevir] link with its line ID", msg and msg:find("addon:claudechat:tr:501:0", 1, true))
Tr.translate(501)
local s = sent[#sent]
check("request: kind tr, sender's name for the app", s and s.kind == "tr" and s.fields.from == "Thrall-Forever" and s.data.id == 501)
Side.handlers.tr(s.data, { ok = true }, "Neredesin?")
local e = events[#events]
check("answer announced with the line ID", e and e[1] == "ClaudeChat.Translation" and e[2] == 501 and e[3] == true and e[4] == "Neredesin?")
check("answer printed to the chat with the short name and [Cevapla]",
  printed[#printed]:find("|cffd97757Claude|r |cff8a8a8aThrall:|r Neredesin?  ", 1, true) == 1
  and printed[#printed]:find("addon:claudechat:rp:501:0|h[Cevapla]", 1, true), printed[#printed])

-- Battle.net whisper: the name is a |K...|k code.
_, msg = Tr.filter(nil, "CHAT_MSG_BN_WHISPER", "geliyomuuuu", "|Kq5|k", "", "", "", "", 0, 0, "", 0, 513, "", 77)
check("Battle.net whisper gets a [Çevir] link", msg and msg:find("addon:claudechat:tr:513:0", 1, true))
Tr.translate(513)
s = sent[#sent]
check("Battle.net: the |K code is not sent to the app", s and s.fields.from == "")
Side.handlers.tr(s.data, { ok = true }, "Geliyor musun?")
e = events[#events]
check("Battle.net: answer announced with the line ID", e and e[2] == 513 and e[4] == "Geliyor musun?")
check("Battle.net: the code is printed as is (the game shows the friend's name)", printed[#printed]:find("|cffd97757Claude|r |cff8a8a8a|Kq5|k:|r Geliyor musun?", 1, true) == 1)

-- Failed translation: announced as failed, the reason goes to the chat.
Tr.translate(501)
Side.handlers.tr(sent[#sent].data, { ok = false }, "uygulama kapalı")
e = events[#events]
check("failure announced as not ok", e and e[2] == 501 and e[3] == false)
check("failure printed to the chat", printed[#printed]:find("çeviri olmadı", 1, true))

-- Without EventRegistry (older clients) the answer still reaches the chat.
EventRegistry = nil
Tr.translate(501)
local before = #events
Side.handlers.tr(sent[#sent].data, { ok = true }, "Tamam")
check("no EventRegistry: no error, answer still printed", #events == before and printed[#printed]:find("Tamam", 1, true))

-- [Cevapla] on a character whisper: kind cevap with the author, the chat and a short character line.
EventRegistry = {}
function EventRegistry:TriggerEvent(event, ...) events[#events + 1] = { event, ... } end
Tr.click("addon:claudechat:rp:501:0")
s = sent[#sent]
check("[Cevapla]: kind cevap, author, whisper, short context", s and s.kind == "cevap" and s.text == "Where are you?" and s.fields.from == "Thrall-Forever"
  and s.fields.ch == "whisper" and s.fields.ctx == "Karakter: seviye 12 Gece Elfi Avcı, Alliance; bölge: Darkshore; grupta değil", s and s.fields.ctx)
local n = #sent
Tr.click("addon:claudechat:rp:501:0")
check("[Cevapla] twice while waiting: one request", #sent == n)
Side.handlers.cevap(s.data, { ok = true, rp = { { t = "In Darkshore, omw", m = "Darkshore'dayım, geliyorum" }, "Busy rn, sorry", { t = "Why?" }, { t = "fourth" }, { t = "  " } } },
  "Neredesin?\n")
check("[Cevapla]: the translation printed", printed[#printed - 4] == "|cffd97757Claude|r |cff8a8a8aThrall:|r Neredesin?", printed[#printed - 4])
local r1 = printed[#printed - 3]
check("[Cevapla]: reply link with its Turkish meaning", r1:find("» |cff", 1, true) and r1:find("|h[In Darkshore, omw]|h", 1, true)
  and r1:find("(Darkshore'dayım, geliyorum)", 1, true), r1)
check("[Cevapla]: plain string reply accepted, three at most", printed[#printed - 2]:find("[Busy rn, sorry]", 1, true) and printed[#printed - 1]:find("[Why?]", 1, true)
  and printed[#printed]:find("Enter", 1, true), printed[#printed])
e = events[#events]
check("ClaudeChat.Reply event: line ID, ok, translation, replies", e and e[1] == "ClaudeChat.Reply" and e[2] == 501 and e[3] == true and e[4] == "Neredesin?"
  and #e[5] == 3 and e[5][1] == "In Darkshore, omw")
local link = r1:match("|H(addon:claudechat:ry:%d+:0)|h")
Tr.click(link)
check("whisper reply: /w author into the chat box", opened[#opened] == "/w Thrall-Forever In Darkshore, omw", opened[#opened])
-- Battle.net whisper: no name sent; the BN tell box gets the text
local tells, inserted = {}, {}
ChatFrame_SendBNetTell = function(name) tells[#tells + 1] = name end
ChatEdit_GetActiveWindow = function() return { Insert = function(_, t) inserted[#inserted + 1] = t end } end
Tr.click("addon:claudechat:rp:513:0")
s = sent[#sent]
check("Battle.net [Cevapla]: the |K code is not sent", s.kind == "cevap" and s.fields.from == "" and s.data.author == "|Kq5|k")
Side.handlers.cevap(s.data, { ok = true, rp = { { t = "Yes, coming" } } }, "Geliyor musun?")
link = printed[#printed - 1]:match("|H(addon:claudechat:ry:%d+:0)|h")
local before = #opened
Tr.click(link)
check("Battle.net reply: BN tell box with the code, text inserted, no /w", tells[1] == "|Kq5|k" and inserted[1] == "Yes, coming" and #opened == before)
ChatFrame_SendBNetTell = nil
Tr.click(link .. "x") -- a different link string, same reply
check("Battle.net reply without the BN tell function: /r", opened[#opened] == "/r Yes, coming", opened[#opened])
-- Party line: /p; public channel: whisper back
local _, pmsg = Tr.filter(nil, "CHAT_MSG_PARTY", "need a sec", "Ana", "", "", "", "", 0, 0, "", 0, 520)
Tr.click("addon:claudechat:tr:520:0")
grouped = true
Tr.click("addon:claudechat:rp:520:0")
s = sent[#sent]
check("party: ch party, group in the context", s.fields.ch == "party" and s.fields.ctx:find("Grup: 3 kişi", 1, true))
Side.handlers.cevap(s.data, { ok = true, rp = { { t = "np, take your time" } } }, "bir saniye lazım")
Tr.click(printed[#printed - 1]:match("|H(addon:claudechat:ry:%d+:0)|h"))
check("party reply: /p", opened[#opened] == "/p np, take your time", opened[#opened])
DB.translate = "all"
Tr.filter(nil, "CHAT_MSG_CHANNEL", "WTS Linen Cloth 5s", "Trader", "", "", "", "", 0, 0, "", 0, 530)
Tr.click("addon:claudechat:rp:530:0")
s = sent[#sent]
Side.handlers.cevap(s.data, { ok = true, rp = { { t = "I'll take 10" } } }, "Linen Cloth satıyor")
Tr.click(printed[#printed - 1]:match("|H(addon:claudechat:ry:%d+:0)|h"))
check("public channel: ch channel, reply as a whisper", s.fields.ch == "channel" and opened[#opened] == "/w Trader I'll take 10", opened[#opened])
-- No replies, failure
Side.handlers.cevap(s.data, { ok = true }, "Reklam")
check("no replies: says so", printed[#printed]:find("cevap önermedi", 1, true))
Side.handlers.cevap(s.data, { ok = false }, "uygulama kapalı")
e = events[#events]
check("failure: event not ok, printed", e[1] == "ClaudeChat.Reply" and e[3] == false and printed[#printed]:find("cevap önerisi olmadı", 1, true))
-- The translation event is unchanged for Whispers
Tr.translate(501)
Side.handlers.tr(sent[#sent].data, { ok = true }, "Tamam2")
e = events[#events]
check("ClaudeChat.Translation unchanged (4 values)", e[1] == "ClaudeChat.Translation" and e[2] == 501 and e[4] == "Tamam2" and e[5] == nil)

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

chunk = (prelude + clean_body + tr_body + tests).encode("utf-8")
lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
L = lua.luaL_newstate()
lua.luaL_openlibs(L)
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=trtest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
res = lua.lua_tolstring(L, -1, None)
text = res.decode("utf-8", "replace") if res else "(empty)"
sys.stdout.reconfigure(encoding="utf-8")
print(("ERROR: " if r else "") + text)
sys.exit(1 if r or "FAILED" in text else 0)
