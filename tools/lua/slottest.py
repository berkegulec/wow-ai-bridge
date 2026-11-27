"""Bridge.lua: K:LoadNextSlot (azaldı uyarısı, eksik kutu) ve web aranırken emniyet açılışının
atlanması, sahte oyun API'leriyle."""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
prelude = r'''
local out = {}
local function log(s) out[#out + 1] = s end
local now = 0
function GetTime() return now end
function PlaySoundFile() return false end
local installed = 300
local loadedSet = {}
C_AddOns = {
  LoadAddOn = function(name)
    local i = tonumber(name:match("S(%d+)$"))
    if i > installed then return false, "MISSING" end
    loadedSet[name] = true
    ClaudeChat_Inbox = { answers = {} }
    return true
  end,
  IsAddOnLoaded = function(name) return loadedSet[name] or false end,
}
local ns = {}
local chunk = loadstring(SRC)
chunk("ClaudeChat", ns)
local K = ns.Bridge
K.failed = {}
K.onInbox = function() end
K.onTrouble = function(kind, n) log("trouble " .. kind .. " " .. tostring(n)) end
'''
tests = r'''
for i = 1, 291 do K:LoadNextSlot() end
log("used " .. K.usedSlots)
K:LoadNextSlot()
log("used " .. K.usedSlots)
for i = 1, 8 do K:LoadNextSlot() end
K:LoadNextSlot()
-- 150 kurulu, 300 bekleniyor (oyun yeniden başlatılmadı)
installed = 150
wipe = function(t) for k in pairs(t) do t[k] = nil end end
wipe(loadedSet) K.failed = {} K.lowWarned = nil K.usedSlots = 0
for i = 1, 151 do K:LoadNextSlot() end
-- Emniyet açılışı: web aranırken atlanır
local loads = 0
local real = K.LoadNextSlot
K.LoadNextSlot = function() loads = loads + 1 end
K.db = { nextSig = 1, lastSig = 1 }
K.hasPending = function() return true end
K.soundOK = true
PlaySoundFile = function(path) return path:find("ok.wav") ~= nil end
K.deferred = false
K.sentAt, K.scheduleIndex = 0, 1
K.app = { web = true, lastCheck = 0 }
now = 200
K.app.lastCheck = 195
K:Tick()
log("web aranırken açılan: " .. loads)
K.app.web = false
K:Tick()
log("web bitince açılan: " .. loads)
now = 100 K.sentAt = 0 K.scheduleIndex = 1
K:Tick()
log("100. saniyede açılan (önceki 90'dı): " .. loads)
return table.concat(out, "\n")
'''
code = src
chunk = (prelude.replace("SRC", "[==[" + code + "]==]") + tests).encode("utf-8")
lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
L = lua.luaL_newstate()
lua.luaL_openlibs(L)
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=slottest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
res = lua.lua_tolstring(L, -1, None)
sys.stdout.reconfigure(encoding="utf-8")
print(("HATA: " if r else "") + (res.decode("utf-8", "replace") if res else "(boş)"))
sys.exit(1 if r else 0)
