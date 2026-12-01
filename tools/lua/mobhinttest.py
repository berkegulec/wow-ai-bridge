"""ClaudeChat.lua mob hint (Feat.MobHint): kill objectives from the quest log ("X slain: a/b",
"killed", Turkish "öldürüldü") become one tooltip line "Görev: <title> (a/b)" on that creature
(case ignored), through TooltipDataProcessor.AddTooltipPostCall or, without it, the
GameTooltip OnTooltipSetUnit hook; finished objectives, item objectives on other names,
players, other tooltips, secret values and the setting give nothing; the index follows
QUEST_LOG_UPDATE; English.

Usage: python tools/lua/mobhinttest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

pre_post = r'''
postCalls = {}
Enum = { TooltipDataType = { Unit = 2 } }
TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) postCalls[kind] = fn end }
'''
pre_hook = r'''
TooltipDataProcessor = false
'''
common = r'''
quests = {
  { title = "Kobold Camp Cleanup", id = 7, obj = { { text = "Kobold Vermin slain: 3/10" }, { text = "Kobold Worker slain: 10/10", finished = true } } },
  { title = "Wolves Across the Border", id = 8, obj = { { text = "Diseased Timber Wolf killed: 0/8" }, { text = "Wolf Meat: 2/8" } } },
  { title = "Kurtlar", id = 9, obj = { { text = "Kobold Vermin öldürüldü: 1/5" } } },
}
C_QuestLog = setmetatable({
  GetNumQuestLogEntries = function() return #quests end,
  GetInfo = function(i) local q = quests[i] return q and { title = q.title, questID = q.id, level = 5 } end,
  GetQuestObjectives = function(id) for _, q in ipairs(quests) do if q.id == id then return q.obj end end end,
  IsComplete = function() return false end,
}, { __index = function() return nil end })
tipLines = {}
tipUnit = "mouseover"
GameTooltip = { GetUnit = function() return "x", tipUnit end, AddLine = function(_, t) tipLines[#tipLines + 1] = t end }
unitName, unitIsPlayer = "Kobold Vermin", false
function UnitName(u) if u == "player" then return "Berk" end return unitName end
function UnitIsPlayer(u) return unitIsPlayer end
'''

def tests(trigger):
    return r'''
local function hover(name, tt)
  unitName = name
  tipLines = {}
  ''' + trigger + r'''(tt or GameTooltip)
  return table.concat(tipLines, " | ")
end
check("kill objective: one line per quest, case ignored", hover("kobold vermin") == "Görev: Kobold Camp Cleanup (3/10) | Görev: Kurtlar (1/5)", hover("kobold vermin"))
check("killed objective", hover("Diseased Timber Wolf") == "Görev: Wolves Across the Border (0/8)", hover("Diseased Timber Wolf"))
check("finished objective: nothing", hover("Kobold Worker") == "")
check("unrelated creature: nothing", hover("Hogger") == "")
unitIsPlayer = true
check("players: nothing", hover("Kobold Vermin") == "")
unitIsPlayer = false
check("another tooltip: nothing", hover("Kobold Vermin", { GetUnit = GameTooltip.GetUnit, AddLine = function() error("touched") end }) == "")
issecretvalue = function(v) return v == "Kobold Vermin" end
check("secret name (combat): nothing", hover("Kobold Vermin") == "")
issecretvalue = function() return false end
DB.mobHints = false
check("setting off: nothing", hover("Kobold Vermin") == "")
DB.mobHints = nil
quests[1].obj[1].text = "Kobold Vermin slain: 4/10"
fireAll("QUEST_LOG_UPDATE")
runTimers()
check("quest log update rebuilds", hover("Kobold Vermin"):find("(4/10)", 1, true), hover("Kobold Vermin"))
return finish()
'''

tests_post = r'''
check("hooked through TooltipDataProcessor (Unit)", type(postCalls[2]) == "function")
''' + tests("postCalls[2]")
pre_hook_full = pre_hook + r'''
hookFn = nil
'''
common_hook = common.replace('GameTooltip = { GetUnit', 'GameTooltip = { HookScript = function(self, e, fn) if e == "OnTooltipSetUnit" then hookFn = fn end end, GetUnit')

tests_en = r'''
unitName = "Kobold Vermin"
tipLines = {}
postCalls[2](GameTooltip)
check("EN: Quest: line", tipLines[1] == "Quest: Kobold Camp Cleanup (3/10)", tipLines[1])
return finish()
'''

# 1) TooltipDataProcessor path (Turkish and English), 2) the GameTooltip hook fallback (Turkish).
r1 = H.run(sys.argv[1], "trTR", pre_post + common, tests_post, "=mobhinttest")
r2 = H.run(sys.argv[1], "enUS", pre_post + common, tests_en, "=mobhinttest-en")
r3 = H.run(sys.argv[1], "trTR", pre_hook_full + common_hook, "check('hooked through GameTooltip OnTooltipSetUnit', type(hookFn) == 'function')\n" + tests("hookFn"), "=mobhinttest-hook")
sys.stdout.reconfigure(encoding="utf-8")
bad = False
for tag, (r, t) in (("", r1), ("-- English interface", r2), ("-- GameTooltip hook fallback", r3)):
    if tag:
        print(tag)
    print(("ERROR: " if r else "") + t)
    bad = bad or r != 0 or "FAILED" in t
sys.exit(1 if bad else 0)
