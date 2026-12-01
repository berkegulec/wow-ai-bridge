"""ClaudeChat.lua quest chain suggestion (Feat.chainOffer): QUEST_TURNED_IN gives a quiet "Teslim
edildi: <title>. Devamı var mı?" (title from C_QuestLog.GetTitleForQuestID), not again within 3
minutes, again after; QUEST_ACCEPTED drops it; no title or the setting off: nothing; the click asks
about the chain; English.

Usage: python tools/lua/chaintest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

pre = r'''
titles = { [10] = "The Balance of Nature", [11] = "Webwood Venom", [12] = "Crown of the Earth" }
C_QuestLog = setmetatable({ GetTitleForQuestID = function(id) return titles[id] end }, { __index = function() return nil end })
'''

tests_tr = r'''
fireAll("QUEST_TURNED_IN", 10, 100, 0)
check("turn-in: quiet suggestion", (offerShown() or ""):find("Teslim edildi: The Balance of Nature. Devamı var mı?", 1, true), offerShown())
fireAll("QUEST_TURNED_IN", 11, 100, 0)
check("within 3 minutes: not again", (offerShown() or ""):find("The Balance of Nature", 1, true), offerShown())
button("Sor"):Click()
runTimers()
check("click asks about the chain", body().q:find("\"The Balance of Nature\" görevini teslim ettim. Bu zincirin devamı var mı", 1, true), body().q)
clock = clock + 4 * 60
fireAll("QUEST_TURNED_IN", 12, 100, 0)
check("after 3 minutes: again", (offerShown() or ""):find("Crown of the Earth", 1, true), offerShown())
fireAll("QUEST_ACCEPTED", 13)
runTimers()
check("new quest taken: dropped", not (offerShown() or ""):find("Teslim edildi", 1, true), offerShown())
clock = clock + 4 * 60
fireAll("QUEST_TURNED_IN", 99, 0, 0)
check("no title: nothing", not (offerShown() or ""):find("Teslim edildi", 1, true))
DB.chainOffer = false
clock = clock + 4 * 60
fireAll("QUEST_TURNED_IN", 10, 0, 0)
check("setting off: nothing", not (offerShown() or ""):find("Teslim edildi", 1, true))
return finish()
'''

tests_en = r'''
fireAll("QUEST_TURNED_IN", 11, 100, 0)
check("EN: suggestion", (offerShown() or ""):find("Turned in: Webwood Venom. Is there a follow-up?", 1, true), offerShown())
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en)
