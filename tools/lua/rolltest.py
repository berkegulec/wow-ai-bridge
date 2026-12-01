"""ClaudeChat.lua loot roll advisor (Feat.Roll): START_LOOT_ROLL for a green or better item gives one
"Zar: <item>. Need mi Greed mi?" suggestion; clicking asks with the item link (so the worn item
comes into the context) and the Need / Greed / BoP extra; CANCEL_LOOT_ROLL and the roll time
drop it (roll 1 does not drop roll 12); white items, a missing API and the offers setting give
nothing; the addon never rolls (no RollOnLoot / ConfirmLootRoll anywhere).

Usage: python tools/lua/rolltest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

src = open(sys.argv[1], encoding="utf-8").read()
statics = [("the addon never rolls (no RollOnLoot / ConfirmLootRoll)", "RollOnLoot" not in src and "ConfirmLootRoll" not in src)]

pre = r'''
rolls = {
  [1] = { "Thick Bark Bow", 2, true, true, true, "|cff1eff00|Hitem:2507::::::::|h[Thick Bark Bow]|h|r" },
  [12] = { "Linen Belt", 2, false, false, true, "|cff1eff00|Hitem:2580::::::::|h[Linen Belt]|h|r" },
  [5] = { "Rough Arrow", 1, false, true, true, "|cffffffff|Hitem:2512::::::::|h[Rough Arrow]|h|r" },
}
function GetLootRollItemInfo(id) local r = rolls[id] if r then return "tex", r[1], 1, r[2], r[3], r[4], r[5] end end
function GetLootRollItemLink(id) return rolls[id] and rolls[id][6] end
'''

tests_tr = r'''
local f = frameFor("START_LOOT_ROLL")
check("roll events registered", f and f._events.CANCEL_LOOT_ROLL)
fire(f, "OnEvent", "START_LOOT_ROLL", 5, 60000)
check("white item: nothing", offerShown() == nil, offerShown())
fire(f, "OnEvent", "START_LOOT_ROLL", 12, 60000)
fire(f, "OnEvent", "START_LOOT_ROLL", 1, 60000)
check("suggestion for the newest roll", (offerShown() or ""):find("Zar: Thick Bark Bow. Need mi Greed mi?", 1, true), offerShown())
fire(f, "OnEvent", "CANCEL_LOOT_ROLL", 1)
check("cancel drops roll 1 only, roll 12 stays", (offerShown() or ""):find("Zar: Linen Belt", 1, true), offerShown())
fire(f, "OnEvent", "START_LOOT_ROLL", 1, 60000)
button("Sor"):Click()
runTimers()
check("click: question with the item link", body().q:find("Need mi Greed mi atayım", 1, true) and body().q:find("[Thick Bark Bow]", 1, true), body().q)
check("context: Need / Greed / BoP extra", ctx():find("ZAR PENCERESİ: Thick Bark Bow; Need var, Greed var; alınca bağlanır (BoP). Zarı oyuncu kendisi atar.", 1, true), ctx())
check("context: the item and the worn one", ctx():find("EKLENEN EŞYA", 1, true) ~= nil, ctx():sub(1, 200))
-- roll 12: no Need; timer drops it
runTimers()
check("roll time ran out: dropped", not (offerShown() or ""):find("Linen Belt", 1, true), offerShown())
DB.offers = false
fire(f, "OnEvent", "START_LOOT_ROLL", 1, 60000)
check("offers off: nothing", not (offerShown() or ""):find("Zar:", 1, true))
DB.offers = nil
GetLootRollItemInfo = nil
fire(f, "OnEvent", "START_LOOT_ROLL", 1, 60000)
check("missing API: nothing, no error", not (offerShown() or ""):find("Zar:", 1, true))
return finish()
'''

tests_en = r'''
fire(frameFor("START_LOOT_ROLL"), "OnEvent", "START_LOOT_ROLL", 12, 60000)
check("EN: Roll: ... Need or Greed?", (offerShown() or ""):find("Roll: Linen Belt. Need or Greed?", 1, true), offerShown())
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en, statics=statics)
