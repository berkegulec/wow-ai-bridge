"""ClaudeChat.lua blocked actions (Feat.onBlocked): when the game blocks an action
("Interface action failed because of an AddOn"), the addon and function it blames go into
DB.blocked (last 10) and one chat line per addon and function. Runs the real code with fakes
in the Lua 5.1 DLL (same runner as memtest.py).

Usage: python tools/lua/blockedtest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
body = src[src.index("-- Engellenen eylem:"):src.index("function Feat.watchBlocked()")]

prelude = r'''
local out, failed = {}, 0
local function log(s) out[#out + 1] = s end
local function check(label, ok, got)
  if not ok then failed = failed + 1 end
  log((ok and "OK    " or "FAIL  ") .. label .. (ok and "" or ("\n      got: " .. tostring(got))))
end
local function L(text) return text end
local ADDON_NAME, TITLE = "ClaudeChat", "AI Sohbet"
local Feat = {}
local DB = {}
local combat = false
function InCombatLockdown() return combat end
function time() return 1800000000 end
local lines = {}
local function display(kind, text) lines[#lines + 1] = kind .. ": " .. text end
'''

tests = r'''
Feat.onBlocked("ADDON_ACTION_BLOCKED", "WoWTR", "PetActionBarFrame:Show")
check("line names the addon and function", lines[1] == 'sys: Oyun bir eylemi engelledi ("Interface action failed"): sorumlu addon WoWTR, işlev PetActionBarFrame:Show().', lines[1])
check("recorded", DB.blocked[1].addon == "WoWTR" and DB.blocked[1].fn == "PetActionBarFrame:Show" and not DB.blocked[1].forbidden, #DB.blocked)

Feat.onBlocked("ADDON_ACTION_BLOCKED", "WoWTR", "PetActionBarFrame:Show")
check("same addon and function: no second line", #lines == 1 and #DB.blocked == 2, #lines)

combat = true
Feat.onBlocked("ADDON_ACTION_FORBIDDEN", "ClaudeChat", "PetAbandon")
check("own addon shown by title, in combat", lines[2] == 'sys: Oyun bir eylemi engelledi ("Interface action failed"): sorumlu addon AI Sohbet, işlev PetAbandon(), dövüşte.', lines[2])
check("forbidden and combat recorded", DB.blocked[3].forbidden == true and DB.blocked[3].combat == true, DB.blocked[3].forbidden)

Feat.onBlocked("ADDON_ACTION_BLOCKED", nil, nil)
check("missing arguments", lines[3]:find("sorumlu addon ?, işlev ?()", 1, true), lines[3])

for i = 1, 12 do Feat.onBlocked("ADDON_ACTION_BLOCKED", "X", "f" .. i) end
check("keeps the last 10", #DB.blocked == 10 and DB.blocked[10].fn == "f12", #DB.blocked)

log(failed == 0 and "all passed" or (failed .. " FAILED"))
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
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=blockedtest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
res = lua.lua_tolstring(L, -1, None)
text = res.decode("utf-8", "replace") if res else "(empty)"
sys.stdout.reconfigure(encoding="utf-8")
print(("ERROR: " if r else "") + text)
sys.exit(1 if r or "FAILED" in text else 0)
