"""ClaudeChat.lua /ai plan <time> (Feat.planMinutes, Feat.planFor): hours, decimals with a dot or
comma, minutes (dk / m), the 15 minutes - 8 hours range, a usage line for anything else; the
question goes in guide mode (g = true) with the time spelled out; English.

Usage: python tools/lua/plantest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

tests_tr = r'''
local function plan(arg)
  for id, p in pairs(DB.pending) do if not p.kind then DB.pending[id] = nil end end
  local n = #lines()
  SlashCmdList.CLAUDECHAT("plan " .. arg)
  runTimers()
  local id
  for i, p in pairs(DB.pending) do if not p.kind then id = i end end
  return id, since(n)
end
local id = plan("2")
check("/ai plan 2: guide question for 2 hours", id and body().g == true and body().q:find("Rehber: bugün 2 saat vaktim var.", 1, true), body().q)
plan("1,5")
check("1,5 -> 1 saat 30 dakika", body().q:find("bugün 1 saat 30 dakika vaktim", 1, true), body().q)
plan("1.25")
check("1.25 -> 1 saat 15 dakika", body().q:find("bugün 1 saat 15 dakika vaktim", 1, true), body().q)
plan("45dk")
check("45dk -> 45 dakika", body().q:find("bugün 45 dakika vaktim", 1, true), body().q)
for _, bad in ipairs({ "", "abc", "10", "5dk", "0" }) do
  local i, t = plan(bad)
  check("usage for '" .. bad .. "', nothing asked", not i and t:find("Kullanım: /ai plan <süre>", 1, true), t)
end
check("/ai planla bir şey is a question, not the command", (function()
  for i in pairs(DB.pending) do DB.pending[i] = nil end
  SlashCmdList.CLAUDECHAT("planla bunu")
  runTimers()
  return body().q == "planla bunu"
end)())
return finish()
'''

tests_en = r'''
SlashCmdList.CLAUDECHAT("plan 90m")
runTimers()
check("EN: 90m -> 1 h 30 min, Guide:", body().g == true and body().q:find("Guide: today I have 1 h 30 min to play.", 1, true), body().q)
return finish()
'''

H.main(sys.argv[1], tests_tr=tests_tr, tests_en=tests_en)
