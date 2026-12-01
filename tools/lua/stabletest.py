"""ClaudeChat.lua pet taming guide and stable (Feat.Stable): hunters get the taming question in the
quick menu (others do not); PET_STABLE_SHOW saves the stabled pets per character, from
C_StableInfo.GetStablePetInfo (table) or the old GetStablePetInfo; the rich context gets the
"Ahır" line (hunters only, nothing before a visit); English.

Usage: python tools/lua/stabletest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

pre = r'''
class = "HUNTER"
function UnitClass() return "Avcı", class end
C_StableInfo = { GetStablePetInfo = function(i) if i == 1 then return { name = "Wolfie", level = 12, familyName = "Wolf" } end end }
'''

tests_tr = r'''
local quick = button("Hazır sorular")
quick:Click()
local r = row("Avcı: hangi hayvanı ehlileştireyim?")
check("hunter: taming question in the quick menu", r ~= nil)
r:Click("LeftButton")
runTimers()
check("the question asked", body().q:find("hangi hayvanı ehlileştireyim", 1, true), body().q)
ask("x")
check("no stable visit yet: no line", not ctx():find("Ahır", 1, true))
fireAll("PET_STABLE_SHOW")
runTimers()
ask("y")
check("stable line from C_StableInfo", ctx():find("Ahır (" .. date("%d.%m", clock) .. " tarihinde görüldü): Wolfie (Wolf, 12)", 1, true), ctx():match("Ahır[^\n]*"))
C_StableInfo = nil
GetStablePetInfo = function(i) if i == 2 then return "icon", "Cat", 10, "Cat" end end
fireAll("PET_STABLE_UPDATE")
runTimers()
ask("z")
check("old API", ctx():find("): Cat (Cat, 10)", 1, true), ctx():match("Ahır[^\n]*"))
class = "WARRIOR"
ask("w")
check("not a hunter: no stable line", not ctx():find("Ahır", 1, true))
ClaudeChatMenu:Hide()
quick:Click()
check("not a hunter: no taming question", row("ehlileştireyim") == nil)
return finish()
'''

tests_en = r'''
fireAll("PET_STABLE_SHOW")
runTimers()
ask("x")
check("EN: stable line", ctx():find("Stable (seen on ", 1, true) and ctx():find("Wolfie (Wolf, 12)", 1, true), ctx():match("Stable[^\n]*"))
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en)
