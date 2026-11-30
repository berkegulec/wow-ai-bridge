"""ClaudeChat.lua money goals and the money ledger (Remind, "@hatirlat para"): the app's
reminder `{ when = "money", v = <copper>, t = <goal> }` becomes a per-character goal with its
progress ("Binek: 12a 40g / 90a, %14"; English "Mount: 12g 40s / 90g, 14%"), listed by
`/ai hatirlat`, fired on PLAYER_MONEY as soon as the money reaches it (not before; another
character's goal never), a new goal with the same name replaces the old one, bad amounts are
ignored; PLAYER_MONEY keeps a per-character, per-day net ledger (7 days at most, spending
subtracts, a new day starts a new entry), which goes into the rich context with the goals
("Para defteri ..."; nothing without data; nothing with rich context off).

Loads the whole addon with the mocked WoW UI of uitest.py (its prelude is reused as is) in
the Lua 5.1 DLL.

Usage: python tools/lua/moneytest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
ui = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "uitest.py"), encoding="utf-8").read()
start = ui.index("prelude = r'''") + len("prelude = r'''")
base_prelude = ui[start:ui.index("'''", start)]
locale_src = open(os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), "Locale_en.lua"), encoding="utf-8").read()

common = r'''
local failed = 0
local function check(label, ok, got)
  if not ok then failed = failed + 1 end
  log((ok and "OK    " or "FAIL  ") .. label .. (ok and "" or ("\n      got: " .. tostring(got))))
end
local money = 124000 -- 12a 40g
function GetMoney() return money end
local day = "2026-12-01"
local realDate = date
date = function(fmt, t) if fmt == "%Y-%m-%d" then return day end return realDate(fmt, t) end
local chatLines = {}
SELECTED_CHAT_FRAME = { AddMessage = function(_, text) chatLines[#chatLines + 1] = text end }
UIErrorsFrame = { AddMessage = function() end }

local loader
for _, f in ipairs(frames) do
  if f._events and f._events.ADDON_LOADED then loader = f end
end
fire(loader, "OnEvent", "ADDON_LOADED", "ClaudeChat")
fire(loader, "OnEvent", "PLAYER_LOGIN")
runTimers()
local DB = ClaudeChatDB
local moneyFrames = {}
for _, f in ipairs(frames) do if f._events and f._events.PLAYER_MONEY then moneyFrames[#moneyFrames + 1] = f end end
check("PLAYER_MONEY registered", #moneyFrames > 0)
-- every frame that listens (the money goals' one and the session summary's)
local function setMoney(c) money = c for _, f in ipairs(moneyFrames) do fire(f, "OnEvent", "PLAYER_MONEY") end end
local function pendingQuestion()
  for id, p in pairs(DB.pending) do if not p.kind then return id, p end end
end
local function ask(q)
  for id, p in pairs(DB.pending) do if not p.kind then DB.pending[id] = nil end end
  SlashCmdList.CLAUDECHAT(q)
  runTimers()
  return pendingQuestion()
end
local function answer(id, reminders)
  K.onInbox({ answers = { { id = id, ok = true, text = "Tamam.", reminders = reminders } } })
  runTimers()
end
local function ctx() return tostring(rawget(K, "lastPayload") or ""):match("ctx=([^;]*)") or "" end
'''

tests_tr = r'''
-- Nothing yet: no ledger line in the context
ask("Ne yapayım?")
check("no data: no money ledger line", not ctx():find("Para defteri", 1, true) and not ctx():find("Para hedefi", 1, true), ctx())

-- The goal arrives from the app
local qid = ask("90 altınım olunca binek almayı hatırlat")
answer(qid, { { when = "money", v = "900000", t = "Binek" } })
local mine = DB.reminders and DB.reminders[1]
check("money goal saved for this character", mine and mine.when == "money" and mine.v == "900000" and mine.c ~= nil, mine and mine.v)
printed = printed or {}
local before = #printed
SlashCmdList.CLAUDECHAT("hatirlat")
local listing = table.concat(printed, "\n", before + 1)
check("/ai hatirlat: progress 12a 40g / 90a, %14", listing:find("Binek: 12a 40g / 90a, %14", 1, true), listing)

-- Bad amounts are ignored; the same goal name replaces the old one
local n = #DB.reminders
answer(ask("x"), { { when = "money", v = "0", t = "Boş" }, { when = "money", v = "abc", t = "Bozuk" }, { when = "level", v = "20", t = "Sonraki" } })
check("zero / unreadable amount ignored, a valid reminder after them still set", #DB.reminders == n + 1 and DB.reminders[n + 1].t == "Sonraki", #DB.reminders)
table.remove(DB.reminders, n + 1)
answer(ask("y"), { { when = "money", v = "1000000", t = "Binek" } })
local count = 0
for _, r in ipairs(DB.reminders) do if r.when == "money" and r.t == "Binek" then count = count + 1 mine = r end end
check("same goal name: replaced, not doubled", count == 1 and mine.v == "1000000", count)
-- Another character's goal
table.insert(DB.reminders, { when = "money", v = "10000", t = "Başkası", c = "Other - Realm", at = 0 })

-- The ledger
setMoney(200000) -- +7a 60g
setMoney(150000) -- -5a
local today = DB.ledger and select(2, next(DB.ledger))
check("ledger: one entry for today, net +2a 60g", today and #today == 1 and today[1].d == "2026-12-01" and today[1].n == 26000, today and today[1] and today[1].n)
day = "2026-12-02"
setMoney(160000)
check("new day: new entry", #today == 2 and today[2].d == "2026-12-02" and today[2].n == 10000, #today)
ask("Binek için ne kadar kaldı?")
local c = ctx()
check("context: ledger newest first, goal with progress", c:find("Para defteri (günlük net kazanç, en yenisi başta): bugün +1a, 01.12 +2a 60g", 1, true)
  and c:find("Para hedefi: Binek: 16a / 100a, %16", 1, true), c)
check("context: another character's goal not shown", not c:find("Başkası", 1, true))
for i = 3, 10 do
  day = string.format("2026-12-%02d", i)
  setMoney(160000 + i)
end
check("ledger keeps 7 days", #today == 7 and today[1].d == "2026-12-04" and today[7].d == "2026-12-10", #today)

-- Reaching the goal: fired on PLAYER_MONEY at once, removed; never before
local lines = #chatLines
setMoney(999999)
check("not fired below the goal", #chatLines == lines, #chatLines - lines)
setMoney(1000000)
local fired = table.concat(chatLines, "\n", lines + 1)
check("fired when reached: Para hedefi tamam (100a): Binek", fired:find("Para hedefi tamam (100a): Binek", 1, true), fired)
local left = 0
for _, r in ipairs(DB.reminders) do if r.t == "Binek" then left = left + 1 end end
check("fired goal removed", left == 0)
check("another character's goal not fired", not fired:find("Başkası", 1, true))

-- Rich context off: no ledger line
DB.richContext = false
ask("z")
check("rich context off: no money ledger line", not ctx():find("Para defteri", 1, true), ctx())
DB.richContext = nil

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

tests_en = r'''
local qid = ask("Remind me to buy a mount at 90 gold")
answer(qid, { { when = "money", v = "900000", t = "Mount" } })
local before = #printed
SlashCmdList.CLAUDECHAT("remind")
local listing = table.concat(printed, "\n", before + 1)
check("EN: progress Mount: 12g 40s / 90g, 14%", listing:find("Mount: 12g 40s / 90g, 14%", 1, true), listing)
setMoney(130000)
ask("x")
check("EN: ledger line", ctx():find("Money ledger (net per day, newest first): today +60s", 1, true)
  and ctx():find("Money goal: Mount: 13g / 90g, 14%", 1, true), ctx())
local lines = #chatLines
setMoney(950000)
check("EN: fired", table.concat(chatLines, "\n", lines + 1):find("Money goal reached (90g): Mount", 1, true))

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


r1, t1 = run("trTR", tests_tr, "=moneytest")
r2, t2 = run("enUS", tests_en, "=moneytest-en")
sys.stdout.reconfigure(encoding="utf-8")
print(("ERROR: " if r1 else "") + t1)
print("-- English interface")
print(("ERROR: " if r2 else "") + t2)
sys.exit(1 if r1 or r2 or "FAILED" in t1 or "FAILED" in t2 else 0)
