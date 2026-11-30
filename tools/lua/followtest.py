"""ClaudeChat.lua follow-up questions (Feat.followList, Feat.askNext, the "ask" link):
the app's `f = { ... }` list on an answer becomes up to three "» [question]" links under it,
each on its own link line (blank line between, like the other links), before the star row;
a click asks that question in the same chat (a new pending question, nothing asked by
itself); hovering explains it; the "Takip soruları" setting hides them and sends `nf` so the
app leaves out the rule; errors and answers without `f` show none; starred text has no
follow-up lines.

Loads the whole addon with the mocked WoW UI of uitest.py (its prelude is reused as is) in
the Lua 5.1 DLL.

Usage: python tools/lua/followtest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
ui = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "uitest.py"), encoding="utf-8").read()
start = ui.index("prelude = r'''") + len("prelude = r'''")
prelude = ui[start:ui.index("'''", start)]
prelude = prelude.replace("local reloaded", 'LOCALE = "trTR"\nlocal reloaded')

tests = r'''
local failed = 0
local function check(label, ok, got)
  if not ok then failed = failed + 1 end
  log((ok and "OK    " or "FAIL  ") .. label .. (ok and "" or ("\n      got: " .. tostring(got))))
end

local loader
for _, f in ipairs(frames) do
  if f._events and f._events.ADDON_LOADED then loader = f end
end
fire(loader, "OnEvent", "ADDON_LOADED", "ClaudeChat")
fire(loader, "OnEvent", "PLAYER_LOGIN")
runTimers()
local DB = ClaudeChatDB
local chat
for _, f in ipairs(frames) do if f._kind == "ScrollingMessageFrame" then chat = f end end
local function lines() return chat._lines or {} end
local function pendingQuestion()
  for id, p in pairs(DB.pending) do if not p.kind then return id, p end end
end

-- Ask, the setting is on: no nf in the request.
SlashCmdList.CLAUDECHAT("Petimi nasıl beslerim?")
runTimers()
local qid = pendingQuestion()
check("question pending", qid ~= nil)
check("setting on: no nf in the request", K.lastPayload and not K.lastPayload:find("nf=", 1, true), K.lastPayload)

-- The answer brings five candidates: three kept, junk dropped, | removed, long one cut.
local long = string.rep("ç", 100)
K.onInbox({ answers = { { id = qid, ok = true, text = "Feed Pet ile besle; çantadaki Tough Jerky olur.",
  f = { "Hangi yiyecekleri sever?", 42, "   ", "Mutluluğunu |cffff0000nasıl|r görürüm?", long, "Dördüncü soru" } } } })
runTimers()
local session = DB.sessions[DB.current]
local entry = session.history[#session.history]
check("entry keeps 3 follow-ups", entry.k == "claude" and type(entry.f) == "table" and #entry.f == 3, entry.f and #entry.f)
check("first follow-up as sent", entry.f[1] == "Hangi yiyecekleri sever?", entry.f[1])
check("| removed", entry.f[2] == "Mutluluğunu cffff0000nasılr görürüm?", entry.f[2])
check("long one cut to 80 letters (UTF-8 safe)", entry.f[3] == string.rep("ç", 80) .. "...", entry.f[3])
check("answer text has no follow-up lines", not entry.t:find("Hangi yiyecekleri", 1, true), entry.t)

-- Layout: one link line per follow-up, blank line between, before the star row.
local at, data = {}, {}
for i, l in ipairs(lines()) do
  local n = l:match("|Haddon:claudechat:ask:%d+:(%d)|h")
  if n then at[tonumber(n)] = i data[tonumber(n)] = l:match("|H(addon:claudechat:ask:%d+:%d)|h") end
  if l:find("Yıldızla", 1, true) then at.star = i end
end
log("link: " .. tostring(lines()[at[1] or 1]):gsub("|", "!"))
check("three ask links", at[1] and at[2] and at[3] and not at[4])
check("label and marker", lines()[at[1]]:find("»", 1, true) and lines()[at[1]]:find("[Hangi yiyecekleri sever?]", 1, true), lines()[at[1] or 1])
check("each on its own line, blank line between, star row after",
  at[2] == at[1] + 2 and at[3] == at[2] + 2 and lines()[at[1] + 1] == " " and lines()[at[2] + 1] == " " and at.star == at[3] + 2)

-- Hover explains it.
chat._scripts.OnHyperlinkEnter(chat, data[1])
local hint
for _, f in ipairs(frames) do
  if type(f._text) == "string" and f._text:find("Bu soruyu bu sohbette Claude'a sorar.", 1, true) then hint = true end
end
chat._scripts.OnHyperlinkLeave(chat, data[1])
check("hover: status hint", hint)

-- Nothing was asked by itself.
local count = 0
for _, p in pairs(DB.pending) do if not p.kind then count = count + 1 end end
check("nothing asked before a click", count == 0, count)

-- Click: the question is asked in the same chat.
local before = #session.history
chat._scripts.OnHyperlinkClick(chat, data[1], "", "LeftButton")
runTimers()
local qid2, p2 = pendingQuestion()
check("click asks: new pending question in the same chat", qid2 ~= nil and p2.session == session.id)
check("the question is the follow-up", session.history[before + 1] and session.history[before + 1].k == "you"
  and session.history[before + 1].t == "Hangi yiyecekleri sever?", session.history[before + 1] and session.history[before + 1].t)
check("request carries the question", K.lastPayload and K.lastPayload:find("q=Hangi yiyecekleri sever?", 1, true), K.lastPayload)
DB.pending[qid2] = nil

-- Asked once: a second click (double click, or while Claude is thinking) sends nothing,
-- and the follow-up is shown as dim text without a link; the others stay clickable.
local histBefore = #session.history
chat._scripts.OnHyperlinkClick(chat, data[1], "", "LeftButton")
runTimers()
check("second click asks nothing", pendingQuestion() == nil and #session.history == histBefore, #session.history - histBefore)
check("used follow-up marked", type(entry.fa) == "table" and entry.fa[1] == true and not entry.fa[2])
local usedLink, usedText, otherLink = false, false, false
for _, l in ipairs(lines()) do
  if l:find("|Haddon:claudechat:ask:" .. entry.n .. ":1|h", 1, true) then usedLink = true end
  if l:find("» Hangi yiyecekleri sever?", 1, true) then usedText = true end
  if l:find("|Haddon:claudechat:ask:" .. entry.n .. ":2|h", 1, true) then otherLink = true end
end
check("used follow-up: dim text, no link", usedText and not usedLink)
check("other follow-ups still links", otherLink)

-- Bad index: nothing happens.
local n = entry.n
chat._scripts.OnHyperlinkClick(chat, "addon:claudechat:ask:" .. n .. ":9", "", "LeftButton")
check("bad index asks nothing", pendingQuestion() == nil)

-- Error answer with f, and an answer without f: no ask links.
SlashCmdList.CLAUDECHAT("ikinci soru")
runTimers()
local q3 = pendingQuestion()
K.onInbox({ answers = { { id = q3, ok = false, text = "Claude cevap veremedi.", f = { "Bu çıkmamalı?" } } } })
runTimers()
local err = session.history[#session.history]
check("error answer: no follow-ups", err.k == "err" and err.f == nil)
SlashCmdList.CLAUDECHAT("üçüncü soru")
runTimers()
local q4 = pendingQuestion()
chat:Clear()
K.onInbox({ answers = { { id = q4, ok = true, text = "Düz cevap." } } })
runTimers()
local plainAsk
for _, l in ipairs(lines()) do if l:find(":ask:", 1, true) then plainAsk = true end end
check("answer without f: no ask link", not plainAsk and session.history[#session.history].f == nil)

-- Star: the starred text has no follow-up questions.
entry = nil
for _, e in ipairs(session.history) do if e.f then entry = e end end
chat._scripts.OnHyperlinkClick(chat, "addon:claudechat:star:" .. entry.n .. ":0", "", "LeftButton")
check("starred text without follow-ups", DB.starred and DB.starred[1] and DB.starred[1].t == entry.t
  and not DB.starred[1].t:find("Hangi yiyecekleri", 1, true))

-- Setting off: links hidden, nf sent; on again: links back.
SlashCmdList.CLAUDECHAT("ayarlar")
local row
for _, r in ipairs(ClaudeChatSettings.rows) do if r.def.label == "Takip soruları" then row = r end end
check("settings row Takip soruları", row ~= nil)
row:Click("LeftButton")
check("setting off", DB.followUps == false)
local shown
for _, l in ipairs(lines()) do if l:find(":ask:", 1, true) then shown = true end end
check("setting off: links hidden after re-render", not shown)
SlashCmdList.CLAUDECHAT("dördüncü soru")
runTimers()
check("setting off: nf=true in the request", K.lastPayload and K.lastPayload:find("nf=true", 1, true), K.lastPayload)
row:Click("LeftButton")
shown = false
for _, l in ipairs(lines()) do if l:find(":ask:", 1, true) then shown = true end end
check("setting on again: links back", DB.followUps == true and shown)

-- Links under answers off: the follow-ups could not be shown, so they are not asked for either.
local pid = pendingQuestion()
if pid then
  K.onInbox({ answers = { { id = pid, ok = true, text = "Tamam." } } })
  runTimers()
end
local linksRow
for _, r in ipairs(ClaudeChatSettings.rows) do if r.def.label == "Cevap altı bağlantılar" then linksRow = r end end
check("settings row Cevap altı bağlantılar", linksRow ~= nil)
linksRow:Click("LeftButton")
check("answer links off", DB.answerLinks == false)
K.lastPayload = nil
SlashCmdList.CLAUDECHAT("beşinci soru")
runTimers()
check("answer links off: nf=true in the request", K.lastPayload and K.lastPayload:find("nf=true", 1, true), K.lastPayload)
linksRow:Click("LeftButton")
check("answer links on again", DB.answerLinks == true)

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

chunk_src = prelude + "\nlocal chunk = function(...)\n" + src + "\nend\nchunk(\"ClaudeChat\", ns)\n" + tests
chunk = chunk_src.encode("utf-8")
lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
L = lua.luaL_newstate()
lua.luaL_openlibs(L)
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=followtest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
res = lua.lua_tolstring(L, -1, None)
text = res.decode("utf-8", "replace") if res else "(empty)"
sys.stdout.reconfigure(encoding="utf-8")
print(("ERROR: " if r else "") + text)
sys.exit(1 if r or "FAILED" in text else 0)
