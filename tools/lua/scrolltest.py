"""Mesaj alanı kaydırma yardımcıları (Feat.atBottom/updateDown/stick/follow) sahte bir
ScrollingMessageFrame ile."""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
body = src[src.index("function Feat.atBottom()"):src.index("-- Posta kutuları azalınca")]
prelude = r'''
local out = {}
local function log(s) out[#out + 1] = s end
local timers = {}
C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
local function runTimers() local t = timers timers = {} for _, fn in ipairs(t) do fn() end end
local Feat = {}
local function L(text) return text end -- Türkçe arayüz: çevirisiz
local messages = { offset = 0, scrolls = 0 }
function messages:AtBottom() return self.offset == 0 end
function messages:ScrollToBottom() self.offset = 0 self.scrolls = self.scrolls + 1 end
function messages:ScrollUp() self.offset = self.offset + 1 end
local button = { shown = false, text = "" }
function button:Show() self.shown = true end
function button:Hide() self.shown = false end
function button:SetText(t) self.text = t end
Feat.downButton = button
local function state(label) log(string.format("%s: offset=%d düğme=%s %s", label, messages.offset, tostring(button.shown), button.shown and button.text or "")) end
'''
tests = r'''
-- en alttayken satır eklendi: en altta kalır, bir kare sonra yeniden en alta iner
Feat.follow(Feat.atBottom())
state("altta, satır geldi")
runTimers()
log("kaydırma çağrısı: " .. messages.scrolls)
-- yukarı kaydırıldı
messages:ScrollUp() messages:ScrollUp()
Feat.updateDown()
state("yukarı kaydırdı")
-- yukarıdayken yeni satır: yer değişmez, düğme "Yeni mesaj"
Feat.follow(Feat.atBottom())
state("yukarıdayken satır geldi")
-- düğmeye basıldı
Feat.stick()
runTimers()
state("düğmeye bastı")
-- aynı karede çok sayıda stick tek zamanlayıcı kurar
for i = 1, 50 do Feat.stick() end
log("kurulu zamanlayıcı: " .. #timers)
runTimers()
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
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=scrolltest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
res = lua.lua_tolstring(L, -1, None)
sys.stdout.reconfigure(encoding="utf-8")
print(("HATA: " if r else "") + (res.decode("utf-8", "replace") if res else "(boş)"))
sys.exit(1 if r else 0)
