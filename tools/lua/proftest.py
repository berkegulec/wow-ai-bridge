"""ClaudeChat.lua profession plan (Feat.Prof): TRADE_SKILL_SHOW gives a quiet "Meslek: Tailoring
74/150. Nasıl yükselteyim?"; the extra lists the recipes that give skill (orange, yellow, green;
sorted), how many can be made and the reagents (in bags / needed), and counts the gray ones; a
question typed while the window is open sees the list (not twice from the offer); the
C_TradeSkillUI fallback (names and difficulty only); closing drops it; nothing is crafted;
English.

Usage: python tools/lua/proftest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

src = open(sys.argv[1], encoding="utf-8").read()
statics = [("nothing is crafted (no DoTradeSkill / CraftRecipe)", "DoTradeSkill" not in src and "CraftRecipe" not in src)]

pre = r'''
skills = {
  { "Cloth", "header" },
  { "Bolt of Linen Cloth", "trivial", 7, { { "Linen Cloth", 14, 2 } } },
  { "Linen Bag", "medium", 1, { { "Bolt of Linen Cloth", 3, 3 }, { "Coarse Thread", 1, 1 } } },
  { "Brown Linen Pants", "optimal", 0, { { "Bolt of Linen Cloth", 2, 3 }, { "Coarse Thread", 1, 1 } } },
  { "White Linen Shirt", "easy", 2, {} },
}
function GetTradeSkillLine() return "Tailoring", 74, 150 end
function GetNumTradeSkills() return #skills end
function GetTradeSkillInfo(i) local s = skills[i] return s[1], s[2], s[3] end
function GetTradeSkillNumReagents(i) return #(skills[i][4] or {}) end
function GetTradeSkillReagentInfo(i, r) local x = skills[i][4][r] return x[1], "tex", x[3], x[2] end
'''

tests_tr = r'''
fireAll("TRADE_SKILL_SHOW")
runTimers()
check("quiet suggestion", (offerShown() or ""):find("Meslek: Tailoring 74/150. Nasıl yükselteyim?", 1, true), offerShown())
button("Sor"):Click()
runTimers()
local c = ctx()
check("recipes sorted by difficulty with reagents, gray counted",
  c:find("Meslek penceresi: Tailoring 74/150 (açık). Beceri kazandıranlar (turuncu kesin, sarı çoğunlukla, yeşil bazen): Brown Linen Pants (turuncu; yapılabilir 0; malzeme: Bolt of Linen Cloth 2/3, Coarse Thread 1/1); Linen Bag (sarı; yapılabilir 1; malzeme: Bolt of Linen Cloth 3/3, Coarse Thread 1/1); White Linen Shirt (yeşil; yapılabilir 2). Beceri vermeyen (gri) tarif: 1.", 1, true), c:match("Meslek penceresi[^\n]*"))
local _, n = c:gsub("Meslek penceresi", "")
check("not twice (offer extra and open window)", n == 1, n)
ask("Ne yapayım?")
check("typed question sees the list", ctx():find("Meslek penceresi: Tailoring", 1, true))
fireAll("TRADE_SKILL_CLOSE")
check("closing drops it", not (offerShown() or ""):find("Meslek:", 1, true))
ask("x")
check("closed: no list", not ctx():find("Meslek penceresi", 1, true))
GetTradeSkillLine, GetNumTradeSkills = nil, nil
C_TradeSkillUI = {
  GetAllRecipeIDs = function() return { 1, 2 } end,
  GetRecipeInfo = function(id) return ({ { name = "Copper Bar", relativeDifficulty = 0, numAvailable = 5, learned = true }, { name = "Tin Bar", relativeDifficulty = 3, numAvailable = 0, learned = true } })[id] end,
  GetTradeSkillLine = function() return 186 end,
  GetProfessionInfoBySkillLineID = function() return { professionName = "Mining", skillLevel = 30, maxSkillLevel = 75 } end,
}
fireAll("TRADE_SKILL_SHOW")
runTimers()
check("C_TradeSkillUI fallback", (offerShown() or ""):find("Meslek: Mining 30/75.", 1, true), offerShown())
return finish()
'''

tests_en = r'''
fireAll("TRADE_SKILL_SHOW")
runTimers()
check("EN: suggestion", (offerShown() or ""):find("Profession: Tailoring 74/150. How do I level it?", 1, true), offerShown())
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en, statics=statics)
