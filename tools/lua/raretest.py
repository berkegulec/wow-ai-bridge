"""ClaudeChat.lua dangerous target warning (Feat.Rare): a hostile elite / rare elite / world boss at
or above your level - 1 (or "??"), or a rare two levels above, gives one quiet suggestion
"Hedef: elit <name>, seviye <n>: kesebilir miyim?"; normal mobs, low elites, players, dead or
friendly units, secret values give nothing; not in combat; once per name in 10 minutes; a new
target / no target drops it; the click asks the question; English.

Usage: python tools/lua/raretest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

pre = r'''
target = nil
function UnitExists(u) if u == "target" then return target ~= nil end return u == "player" end
function UnitName(u) if u == "target" then return target and target.name end return "Berk" end
function UnitLevel(u) if u == "target" then return target and target.level end return 12 end
function UnitClassification(u) return target and target.kind end
function UnitIsPlayer(u) return u == "target" and target and target.player or false end
function UnitIsDead(u) return target and target.dead or false end
function UnitCanAttack(a, b) return not (target and target.friend) end
combat = false
function InCombatLockdown() return combat end
'''

tests_tr = r'''
local function aim(t) target = t fireAll("PLAYER_TARGET_CHANGED") return offerShown() or "" end
check("normal mob: nothing", not aim({ name = "Kobold", level = 14, kind = "normal" }):find("Hedef:", 1, true))
check("low elite (level 8): nothing", not aim({ name = "Low Elite", level = 8, kind = "elite" }):find("Hedef:", 1, true))
check("elite at 13: suggestion", aim({ name = "Mor'Ladim", level = 13, kind = "elite" }):find("Hedef: elit Mor'Ladim, seviye 13: kesebilir miyim?", 1, true), offerShown())
check("new normal target drops it", not aim({ name = "Kobold", level = 12, kind = "normal" }):find("Hedef:", 1, true))
check("same elite within 10 minutes: not again", not aim({ name = "Mor'Ladim", level = 13, kind = "elite" }):find("Hedef:", 1, true))
check("?? world boss", aim({ name = "Big One", level = -1, kind = "worldboss" }):find("Hedef: dünya boss'u Big One, seviye ??", 1, true), offerShown())
check("no target drops it", aim(nil) == "" or not offerShown():find("Hedef:", 1, true))
check("rare one level above: nothing", not aim({ name = "Rare1", level = 13, kind = "rare" }):find("Hedef:", 1, true))
check("rare two above: suggestion", aim({ name = "Rare2", level = 14, kind = "rare" }):find("Hedef: nadir Rare2", 1, true))
check("player: nothing", not aim({ name = "Elite Player", level = 20, kind = "elite", player = true }):find("Hedef:", 1, true))
check("dead: nothing", not aim({ name = "Dead Elite", level = 20, kind = "elite", dead = true }):find("Hedef:", 1, true))
check("friendly: nothing", not aim({ name = "Guard", level = 55, kind = "elite", friend = true }):find("Hedef:", 1, true))
combat = true
check("in combat: nothing", not aim({ name = "Combat Elite", level = 20, kind = "rareelite" }):find("Hedef:", 1, true))
combat = false
issecretvalue = function(v) return v == "Secret" end
check("secret name: nothing", not aim({ name = "Secret", level = 20, kind = "elite" }):find("Hedef:", 1, true))
issecretvalue = function() return false end
aim({ name = "Gnarlpine", level = 15, kind = "rareelite" })
button("Sor"):Click()
runTimers()
check("click asks", body().q:find("Hedefimdeki Gnarlpine (nadir elit, seviye 15): tek başıma kesebilir miyim", 1, true), body().q)
return finish()
'''

tests_en = r'''
target = { name = "Mor'Ladim", level = 13, kind = "elite" }
fireAll("PLAYER_TARGET_CHANGED")
check("EN: suggestion", (offerShown() or ""):find("Target: elite Mor'Ladim, level 13: can I kill it?", 1, true), offerShown())
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en)
