"""ClaudeChat.lua dungeon "what now?" (Feat.Dungeon, /ai simdi): the saved card's "Boss: <name> -
<tactic>" lines in order; /ai simdi shows the next one; a kill (ENCOUNTER_END with success,
BOSS_KILL, combat log UNIT_DIED; partial names match) gives a quiet "X öldü. Sıradaki: Y"
suggestion whose click shows the tactic without asking Claude; the context's progress line; the
last boss; failed encounters and other deaths do nothing; leaving drops it, another instance
starts over; no card: one line; English.

Usage: python tools/lua/dungeontest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

pre = r'''
inside, instance = true, "The Deadmines"
function IsInInstance() return inside, "party" end
function GetInstanceInfo() return instance end
cleu = {}
function CombatLogGetCurrentEventInfo() return unpack(cleu) end
'''

tests_tr = r'''
local function show() local n = #lines() SlashCmdList.CLAUDECHAT("simdi") return since(n) end
check("no card: one line", show():find("Bu zindanın kaydedilmiş kartı yok", 1, true))
DB.cards = { ["The Deadmines"] = { lang = "tr", at = clock, t = "Özet: Defias.\nBoss: Rhahk'Zor - Önce adds.\nDikkat: Goblinler.\nBoss: Sneed - Shredder'dan in.\nBoss: Edwin VanCleef - Son boss, yardımcıları çağırır." } }
fireAll("PLAYER_ENTERING_WORLD")
check("/ai simdi: first boss with tactic", show():find("Sıradaki boss (1/3): Rhahk'Zor - Önce adds.", 1, true), show())
fireAll("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 0)
check("failed encounter: nothing", show():find("(1/3)", 1, true))
fireAll("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
check("kill: quiet suggestion with the next boss", (offerShown() or ""):find("Rhahk'Zor öldü. Sıradaki: Sneed (taktik?)", 1, true), offerShown())
for i in pairs(DB.pending) do DB.pending[i] = nil end
local n = #lines()
button("Sor"):Click()
runTimers()
check("click shows the tactic, asks nothing", since(n):find("Sıradaki boss (2/3): Sneed - Shredder'dan in.", 1, true) and next(DB.pending) == nil, since(n))
ask("Şimdi ne yapayım?")
check("context progress line", ctx():find("Zindan ilerlemesi (kartın boss sırasıyla): öldürülen: Rhahk'Zor; sıradaki: Sneed", 1, true), ctx():match("Zindan ilerlemesi[^\n]*"))
cleu = { 0, "UNIT_DIED", false, "", "", 0, 0, "Creature-1", "Defias Pirate" }
fireAll("COMBAT_LOG_EVENT_UNFILTERED")
check("other deaths: nothing", show():find("(2/3)", 1, true))
cleu = { 0, "UNIT_DIED", false, "", "", 0, 0, "Creature-2", "Sneed" }
fireAll("COMBAT_LOG_EVENT_UNFILTERED")
check("combat log kill", show():find("(3/3): Edwin VanCleef", 1, true), show())
fireAll("BOSS_KILL", 639, "VanCleef")
check("partial name kill: last boss", (offerShown() or ""):find("Edwin VanCleef öldü: karttaki son boss.", 1, true), offerShown())
check("all dead", show():find("Karttaki bütün bosslar öldü.", 1, true))
inside = false
fireAll("ZONE_CHANGED_NEW_AREA")
check("leaving drops the suggestion", not (offerShown() or ""):find("öldü", 1, true))
inside, instance = true, "Wailing Caverns"
DB.cards["Wailing Caverns"] = { lang = "tr", at = clock, t = "Boss: Lady Anacondra - Uyutur." }
fireAll("PLAYER_ENTERING_WORLD")
check("another instance starts over", show():find("Sıradaki boss (1/1): Lady Anacondra", 1, true), show())
return finish()
'''

tests_en = r'''
DB.cards = { ["The Deadmines"] = { lang = "en", at = clock, t = "Boss: Rhahk'Zor - Adds first.\nBoss: Sneed - Get out of the Shredder." } }
fireAll("PLAYER_ENTERING_WORLD")
local n = #lines()
SlashCmdList.CLAUDECHAT("now")
check("EN: next boss", since(n):find("Next boss (1 of 2): Rhahk'Zor - Adds first.", 1, true), since(n))
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en)
