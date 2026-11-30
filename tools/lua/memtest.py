"""ClaudeChat.lua memory context in game (Feat.kilo, Feat.memInfo, Feat.memHint and the
Memory button): what the app sends with an answer of a chat with memory on (tok, lim, cmp,
sums, sumFrom, sumTo) turns into the button's percentage, its hint and one chat line when a
summary starts and one when it is done. Runs the real code with fakes in the Lua 5.1 DLL
(same runner as trtest.py).

Usage: python tools/lua/memtest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
btn_start = src.index("local function updateMemButton()")
button_body = src[btn_start:src.index("\nend\n", btn_start) + 5]
mem_body = src[src.index("-- Hafıza bağlamı:"):src.index("local function findEntry")]

prelude = r'''
local out, failed = {}, 0
local function log(s) out[#out + 1] = s end
local function check(label, ok, got)
  if not ok then failed = failed + 1 end
  log((ok and "OK    " or "FAIL  ") .. label .. (ok and "" or ("\n      got: " .. tostring(got))))
end
local function L(text) return text end
local lang = "tr"
local Feat = {}
function Feat.lang() return lang end
function time() return 1800000000 end
local cur = { mem = true, history = {} }
local function currentSession() return cur end
local lines = {}
local function record(session, kind, text) lines[#lines + 1] = kind .. ": " .. text end
local memButton = { text = "", lit = false }
function memButton:SetText(t) self.text = t end
function memButton:LockHighlight() self.lit = true end
function memButton:UnlockHighlight() self.lit = false end
'''

tests = r'''
-- Sizes
check("kilo 820", Feat.kilo(820) == "820", Feat.kilo(820))
check("kilo 1234 tr", Feat.kilo(1234) == "1,2 bin", Feat.kilo(1234))
check("kilo 1000 tr", Feat.kilo(1000) == "1 bin", Feat.kilo(1000))
check("kilo 82400 tr", Feat.kilo(82400) == "82 bin", Feat.kilo(82400))
lang = "en"
check("kilo 1234 en", Feat.kilo(1234) == "1.2k", Feat.kilo(1234))
check("kilo 150000 en", Feat.kilo(150000) == "150k", Feat.kilo(150000))
lang = "tr"

-- Before any answer: plain on / off.
updateMemButton()
check("no context yet: Hafıza: açık", memButton.text == "Hafıza: açık", memButton.text)
check("hint before the first answer", Feat.memHint():find("ilk cevaptan sonra", 1, true), Feat.memHint())

local function answer(a)
  Feat.memInfo(cur, a, true)
  lines[#lines + 1] = "claude: ..."
  Feat.memInfo(cur, a)
end

-- First answer: percentage, no chat line.
answer({ ok = true, tok = 40000, lim = 150000, cmp = false, sums = 0, sumFrom = 0, sumTo = 0 })
check("percentage on the button", memButton.text == "Hafıza: %27", memButton.text)
check("no chat line for a normal answer", #lines == 1, table.concat(lines, " | "))
check("hint shows context / limit", Feat.memHint():find("Bağlam: 40 bin / 150 bin token", 1, true), Feat.memHint())

-- Over the limit: a summary starts after this answer.
answer({ ok = true, tok = 152000, lim = 150000, cmp = true, sums = 0, sumFrom = 0, sumTo = 0 })
check("summary started: line after the answer", lines[#lines] == "sys: Sohbet uzadı (152 bin token): uygulama onu arka planda özetliyor, sıradaki soru özet bitince sorulur.", lines[#lines])
check("summary started: button over 100", memButton.text == "Hafıza: %101", memButton.text)
check("hint says it is being summarized", Feat.memHint():find("Şu an özetleniyor.", 1, true), Feat.memHint())

-- Next answer: the summary is done, the line comes before the answer.
lines = {}
cur.gear = { cid = "c1", sig = "123" } -- gear stats sent earlier in this chat (Feat.gearContext)
answer({ ok = true, tok = 6000, lim = 150000, cmp = false, sums = 0, sumFrom = 0, sumTo = 0 })
check("no new summary: the sent-gear mark stays", cur.gear ~= nil, tostring(cur.gear))
lines = {}
answer({ ok = true, tok = 6000, lim = 150000, cmp = false, sums = 1, sumFrom = 152000, sumTo = 1200 })
check("summary done: the sent-gear mark is dropped (stats go again)", cur.gear == nil, tostring(cur.gear))
check("summary done: line before the answer", lines[1] == "sys: Sohbet özetlendi: 152 bin → 1,2 bin token. Claude eski konuşmayı özetten hatırlıyor." and lines[2] == "claude: ...", table.concat(lines, " | "))
check("summary done: small percentage", memButton.text == "Hafıza: %4", memButton.text)
check("hint counts summaries", Feat.memHint():find("1 kez özetlendi", 1, true) and not Feat.memHint():find("Şu an", 1, true), Feat.memHint())

-- Errors and answers without context change nothing.
lines = {}
answer({ ok = false, tok = 9000, lim = 150000 })
answer({ ok = true })
check("error / no context: nothing", #lines == 2 and memButton.text == "Hafıza: %4" and cur.memInfo.tok == 6000, memButton.text)

-- Summary off in the app: no percentage, the hint says so.
answer({ ok = true, tok = 7000, lim = 0, cmp = false, sums = 1, sumFrom = 152000, sumTo = 1200 })
check("summary off: Hafıza: açık", memButton.text == "Hafıza: açık", memButton.text)
check("summary off: hint", Feat.memHint():find("Bağlam: 7 bin token (özet kapalı)", 1, true), Feat.memHint())

-- Memory turned on again (new session, no memInfo): an old summary count is not announced.
cur.memInfo = nil
lines = {}
answer({ ok = true, tok = 5000, lim = 150000, cmp = false, sums = 3, sumFrom = 90000, sumTo = 1000 })
check("first info of a session: no summary line", #lines == 1, table.concat(lines, " | "))

-- Memory off.
cur.mem = false
updateMemButton()
check("memory off: button", memButton.text == "Hafıza: kapalı" and not memButton.lit, memButton.text)
check("memory off: hint", Feat.memHint():find("Hafıza kapalı", 1, true), Feat.memHint())

-- English
cur.mem = true
lang = "en"
answer({ ok = true, tok = 82000, lim = 150000, cmp = false, sums = 0 })
check("en: hint sizes", Feat.memHint():find("82k / 150k", 1, true), Feat.memHint())

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

chunk = (prelude + button_body + mem_body + tests).encode("utf-8")
lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
L = lua.luaL_newstate()
lua.luaL_openlibs(L)
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=memtest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
res = lua.lua_tolstring(L, -1, None)
text = res.decode("utf-8", "replace") if res else "(empty)"
sys.stdout.reconfigure(encoding="utf-8")
print(("ERROR: " if r else "") + text)
sys.exit(1 if r or "FAILED" in text else 0)
