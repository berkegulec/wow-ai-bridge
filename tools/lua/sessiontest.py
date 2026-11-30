"""ClaudeChat.lua session summary (Feat.Sess, /ai ozet): per character the play session's levels,
XP (also across a level-up), quests turned in, net money and deaths; a /reload within 5 minutes
goes on with the same session; a later login turns it into the last session and offers a quiet
"Last session: ... Want a comment?" suggestion once, with the numbers as the question's extra;
nothing is offered for an empty session; /ai ozet shows both.

Usage: python tools/lua/sessiontest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

pre = r'''
xp, xpMax, level = 100, 1000, 11
function UnitXP() return xp end
function UnitXPMax() return xpMax end
function UnitLevel() return level end
'''

tests_tr = r'''
local f = frameFor("PLAYER_XP_UPDATE")
check("session events registered", f and f._events.QUEST_TURNED_IN and f._events.PLAYER_DEAD and f._events.PLAYER_MONEY)
local function ev(e) fire(f, "OnEvent", e) end
local key
for k in pairs(DB.sess) do key = k end
local s = DB.sess[key]
check("session started at login", s and s.lv0 == 11 and s.quests == 0)
xp = 600 ev("PLAYER_XP_UPDATE")
xp, xpMax, level = 200, 1200, 12 ev("PLAYER_LEVEL_UP") ev("PLAYER_XP_UPDATE")
ev("QUEST_TURNED_IN") ev("QUEST_TURNED_IN")
ev("PLAYER_DEAD")
money = 12000 ev("PLAYER_MONEY")
check("XP across a level-up, level, quests, deaths, money", s.xp == 500 + 400 + 200 and s.lv == 12 and s.quests == 2 and s.deaths == 1 and s.money == 12000, s.xp)
clock = clock + 2 * 3600 + 15 * 60
ev("PLAYER_XP_UPDATE")
local n = #lines()
SlashCmdList.CLAUDECHAT("ozet")
local t = since(n)
check("/ai ozet: this session", t:find("Bu oturum: ", 1, true) and t:find(", 2 sa 15 dk: seviye 11 -> 12, 1100 XP, teslim edilen görev: 2, para +1a 20g, ölüm: 1", 1, true), t)
check("/ai ozet: no last session yet", t:find("Geçen oturumun kaydı yok.", 1, true))

-- leveling pace: 1100 XP in 2 h 15 min -> 489 XP/hour; 1000 XP left -> about 2 h 3 min
rested = 300
GetXPExhaustion = function() return rested end
ask("Seviye ne zaman?")
check("pace in the context", ctx():find("Seviye hızı: bu oturumda saatte yaklaşık 489 XP; sıradaki seviyeye 1000 XP, bu hızla yaklaşık 2 sa 3 dk (dinlenme bonusu bitene kadar daha hızlı)", 1, true), ctx():match("Seviye hızı[^\n]*"))
local pn = #printed
SlashCmdList.CLAUDECHAT("durum")
check("pace in /ai durum", table.concat(printed, "\n", pn + 1):find("Seviye hızı: bu oturumda saatte yaklaşık 489 XP", 1, true))
-- a /reload soon after: same session
clock = clock + 60
fire(frameFor("ADDON_LOADED"), "OnEvent", "PLAYER_LOGIN") -- the addon's own login handler again
runTimers()
check("reload within 5 minutes: same session", DB.sess[key] == s and not (DB.lastSess and DB.lastSess[key]))

-- login an hour later: last session + one quiet suggestion
clock = clock + 3600
fire(frameFor("ADDON_LOADED"), "OnEvent", "PLAYER_LOGIN")
runTimers()
check("new session, the old one is the last", DB.sess[key] ~= s and DB.lastSess[key] == s)
local shown = offerShown()
check("suggestion: last session", shown and shown:find("Geçen oturum: +1 seviye, görev 2, +1a 20g. Yorumlasın mı?", 1, true), shown)
button("Sor"):Click()
runTimers()
check("click asks with the numbers as extra", ctx():find("GEÇEN OTURUM: ", 1, true) and body().q:find("Geçen oturumumu kısaca yorumla", 1, true), ctx():sub(1, 120))

-- the same last session is not offered again; an empty session gives nothing
clock = clock + 3600
fire(frameFor("ADDON_LOADED"), "OnEvent", "PLAYER_LOGIN")
runTimers()
ask("x")
check("new session under 10 minutes: no pace line", not ctx():find("Seviye hızı", 1, true))
check("empty session: not kept as last, nothing offered", DB.lastSess[key] == s and not (offerShown() or ""):find("Geçen oturum", 1, true))
return finish()
'''

tests_en = r'''
local f = frameFor("PLAYER_XP_UPDATE")
xp = 500 fire(f, "OnEvent", "PLAYER_XP_UPDATE")
local pn = #printed
SlashCmdList.CLAUDECHAT("status")
check("EN: pace not measured yet", table.concat(printed, "\n", pn + 1):find("leveling pace: not measured yet", 1, true))
local n = #lines()
SlashCmdList.CLAUDECHAT("summary")
check("EN: /ai summary", since(n):find("This session: ", 1, true) and since(n):find("400 XP, quests turned in: 0, money 0, deaths: 0", 1, true), since(n))
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en)
