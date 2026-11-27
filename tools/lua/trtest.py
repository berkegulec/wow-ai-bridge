"""ClaudeChat.lua chat translation (Tr): the [Translate] link on incoming lines, the request
sent to the app and the answer. Runs the real Tr block with a fake game API in the Lua 5.1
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
local LINK_COLOR = "|cff4fc3f7"
local function L(text) return text end
local DB = {}
local Feat = {}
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
check("answer printed to the chat with the short name", printed[#printed] == "|cffd97757Claude|r |cff8a8a8aThrall:|r Neredesin?")

-- Battle.net whisper: the name is a |K...|k code.
_, msg = Tr.filter(nil, "CHAT_MSG_BN_WHISPER", "geliyomuuuu", "|Kq5|k", "", "", "", "", 0, 0, "", 0, 513, "", 77)
check("Battle.net whisper gets a [Çevir] link", msg and msg:find("addon:claudechat:tr:513:0", 1, true))
Tr.translate(513)
s = sent[#sent]
check("Battle.net: the |K code is not sent to the app", s and s.fields.from == "")
Side.handlers.tr(s.data, { ok = true }, "Geliyor musun?")
e = events[#events]
check("Battle.net: answer announced with the line ID", e and e[2] == 513 and e[4] == "Geliyor musun?")
check("Battle.net: the code is printed as is (the game shows the friend's name)", printed[#printed] == "|cffd97757Claude|r |cff8a8a8a|Kq5|k:|r Geliyor musun?")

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
