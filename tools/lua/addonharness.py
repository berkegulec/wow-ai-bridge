"""Shared runner for the whole-addon tests: loads ClaudeChat.lua (and Locale_en.lua) on the mocked
WoW UI of uitest.py in the Lua 5.1 DLL, logs in, and gives the tests a few helpers.

    import addonharness as H
    H.main(sys.argv[1], pre=..., tests_tr=..., tests_en=..., statics=[(label, ok)])

`pre` runs before the addon loads (for functions the addon keeps, e.g. C_Item); the tests run
after PLAYER_LOGIN with: check(label, ok, got), DB, frames, fire, runTimers, chatLines (the
game's chat frame), lines() / since(n) (the addon's chat window), ask(q) (a fresh question,
returns its id), body() (the last request table sent), ctx(), button(text), menuRows(),
row(pattern), frameFor(event), fireAll(event, ...), offerShown(), clock (time()), money (GetMoney()). End the tests with
`return finish()`.
"""
import ctypes
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))

COMMON_BEFORE = r'''
clock = 1800000000
function time() return clock end
money = 0
function GetMoney() return money end
chatLines = {}
SELECTED_CHAT_FRAME = { AddMessage = function(_, text) chatLines[#chatLines + 1] = text end }
DEFAULT_CHAT_FRAME = SELECTED_CHAT_FRAME
UIErrorsFrame = { AddMessage = function() end }
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 4
'''

COMMON_AFTER = r'''
local failed = 0
function check(label, ok, got)
  if not ok then failed = failed + 1 end
  log((ok and "OK    " or "FAIL  ") .. label .. (ok and "" or ("\n      got: " .. tostring(got))))
end
function finish()
  log(failed == 0 and "all passed" or (failed .. " FAILED"))
  return table.concat(out, "\n")
end
local loader
for _, f in ipairs(frames) do
  if f._events and f._events.ADDON_LOADED then loader = f end
end
fire(loader, "OnEvent", "ADDON_LOADED", "ClaudeChat")
fire(loader, "OnEvent", "PLAYER_LOGIN")
runTimers()
DB = ClaudeChatDB
local lastBody = {}
local json = K.Json
K.Json = function(t) lastBody = t return json(t) end
function body() return lastBody end
function ctx() return tostring(lastBody.ctx or "") end
local chat
for _, f in ipairs(frames) do if f._kind == "ScrollingMessageFrame" then chat = f end end
function lines() return chat._lines or {} end
function since(n) return table.concat(lines(), "\n", n + 1) end
function ask(q)
  for id, p in pairs(DB.pending) do if not p.kind then DB.pending[id] = nil end end
  SlashCmdList.CLAUDECHAT(q)
  runTimers()
  for id, p in pairs(DB.pending) do if not p.kind then return id end end
end
function button(text)
  for _, f in ipairs(frames) do if f._kind == "Button" and f._text == text then return f end end
end
function menuRows()
  local rows = {}
  for _, b in ipairs(ClaudeChatMenu and ClaudeChatMenu.buttons or {}) do
    if b._shown then rows[#rows + 1] = b end
  end
  return rows
end
function row(pattern)
  for _, b in ipairs(menuRows()) do
    if b.text._text:find(pattern, 1, true) then return b end
  end
end
function frameFor(event)
  for _, f in ipairs(frames) do if f._events and f._events[event] and f._scripts.OnEvent then return f end end
end
-- Fires an event on every frame that registered it (several modules listen to the same events).
function fireAll(event, ...)
  for _, f in ipairs(frames) do
    if f._events and f._events[event] and f._scripts.OnEvent then f._scripts.OnEvent(f, event, ...) end
  end
end
-- The text on the suggestion bar (nil when it is hidden).
function offerShown()
  local ask = button("Sor") or button("Ask")
  local bar = ask and ask._parent
  if not (bar and bar._shown) then return nil end
  for _, c in ipairs(bar._children) do
    if c._kind == "FontString" and c._text ~= "" and c._text ~= "Sor" and c._text ~= "Ask" and c._text ~= "x" then return c._text end
  end
end
'''


def _lua():
    lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
    lua.luaL_newstate.restype = ctypes.c_void_p
    lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
    lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
    lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
    lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
    lua.lua_tolstring.restype = ctypes.c_char_p
    return lua


def run(src_path, locale, pre, tests, name):
    src = open(src_path, encoding="utf-8").read()
    ui = open(os.path.join(HERE, "uitest.py"), encoding="utf-8").read()
    start = ui.index("prelude = r'''") + len("prelude = r'''")
    prelude = ui[start:ui.index("'''", start)].replace("local reloaded", 'LOCALE = "' + locale + '"\nlocal reloaded')
    # The tests read these as globals.
    prelude += "\n_G.frames, _G.fire, _G.runTimers, _G.K, _G.log, _G.out, _G.printed = frames, fire, runTimers, K, log, out, printed\n"
    locale_src = open(os.path.join(os.path.dirname(os.path.abspath(src_path)), "Locale_en.lua"), encoding="utf-8").read()
    loc = ";(function(...)\n" + locale_src + "\nend)(\"ClaudeChat\", ns)\n"
    # The one-time "new in this version" suggestion would sit in front of every test's suggestions:
    # marked as seen (newstest.py clears it in its pre).
    import re
    news = re.search(r'Feat.NEWS_ID = "([^"]*)"', src)
    seen = 'ClaudeChatDB = { newsSeen = "%s" }\n' % news.group(1) if news else ""
    chunk = (prelude + loc + COMMON_BEFORE + seen + (pre or "") + "\nlocal chunk = function(...)\n" + src
             + "\nend\nchunk(\"ClaudeChat\", ns)\n" + COMMON_AFTER + tests).encode("utf-8")
    lua = _lua()
    L = lua.luaL_newstate()
    lua.luaL_openlibs(L)
    r = lua.luaL_loadbuffer(L, chunk, len(chunk), name.encode())
    if r == 0:
        r = lua.lua_pcall(L, 0, 1, 0)
    res = lua.lua_tolstring(L, -1, None)
    return r, res.decode("utf-8", "replace") if res else "(empty)"


def main(src_path, pre="", tests_tr="", tests_en="", statics=()):
    sys.stdout.reconfigure(encoding="utf-8")
    bad = False
    for label, ok in statics:
        print(("OK    " if ok else "FAIL  ") + label)
        bad = bad or not ok
    for locale, tests, tag in (("trTR", tests_tr, ""), ("enUS", tests_en, "-en")):
        if not tests:
            continue
        if tag:
            print("-- English interface")
        r, text = run(src_path, locale, pre, tests, "=" + os.path.basename(sys.argv[0]) + tag)
        print(("ERROR: " if r else "") + text)
        bad = bad or r != 0 or "FAILED" in text
    sys.exit(1 if bad else 0)
