"""ClaudeChat.lua "do not show this kind again" (Feat.offerKind, offerDismiss, /ai oneriler): a left
click on the suggestion's x only closes it; a right click also mutes its kind (roll12- -> roll,
reward123 -> reward, watch-talent, inn<place> -> inn), drops the other shown ones of that kind
and keeps other kinds; muted kinds are not offered again until /ai oneriler sifirla; /ai oneriler
lists them; English.

Usage: python tools/lua/mutetest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

pre = r'''
function GetLootRollItemInfo(id) return "tex", "Item " .. id, 1, 2, false, true, true end
function GetLootRollItemLink(id) return nil end
inGroup = true
function IsInGroup() return inGroup end
function IsInRaid() return false end
function GetNumGroupMembers() return 3 end
'''

tests_tr = r'''
local function roll(id) fireAll("START_LOOT_ROLL", id, 0) end
local bar = button("Sor")._parent
local x
for _, c in ipairs(bar._children) do if c._kind == "Button" and c._text == "x" then x = c end end
check("the suggestion bar's x", x ~= nil)
roll(1)
x:Click("LeftButton")
check("left click: closed", offerShown() == nil, offerShown())
roll(2)
check("left click does not mute", (offerShown() or ""):find("Zar: Item 2", 1, true), offerShown())
inGroup = false fireAll("GROUP_ROSTER_UPDATE") inGroup = true fireAll("GROUP_ROSTER_UPDATE")
roll(3)
check("newest roll in front", (offerShown() or ""):find("Zar: Item 3", 1, true), offerShown())
bar._scripts.OnEnter(bar)
local statusText
for _, f in ipairs(frames) do if tostring(f._text):find("Sırada ", 1, true) then statusText = f._text end end
check("hover lists the waiting ones in order and the x hint", statusText and statusText:find("Sorulacak: Zar penceresindeki", 1, true) == 1 and statusText:find("Sırada 2 öneri daha: Gruba katıldın (3 kişi): bu grupta rolüm ne? · Zar: Item 2. Need mi Greed mi?. ", 1, true)
  and statusText:find("x'e sağ tık: bu türü bir daha gösterme.", 1, true), statusText)
x:Click("RightButton")
check("right click mutes the kind 'roll' (roll3- and roll2-)", DB.mutedOffers and DB.mutedOffers.roll ~= nil, DB.mutedOffers and next(DB.mutedOffers))
check("the other roll of that kind dropped, another kind stays", (offerShown() or ""):find("Gruba katıldın", 1, true), offerShown())
x:Click("LeftButton")
roll(4)
check("muted kind not offered again", offerShown() == nil, offerShown())
local n = #lines()
SlashCmdList.CLAUDECHAT("oneriler")
check("/ai oneriler lists it", since(n):find("Bir daha gösterilmeyen öneri türleri: Zar: Item 3. Need mi Greed mi?", 1, true), since(n))
SlashCmdList.CLAUDECHAT("oneriler sifirla")
roll(5)
check("after reset: offered again", DB.mutedOffers == nil and (offerShown() or ""):find("Zar: Item 5", 1, true), offerShown())
for _ = 1, 10 do if offerShown() then x:Click("LeftButton") end end
DB.newsSeen = nil
fire(frameFor("ADDON_LOADED"), "OnEvent", "PLAYER_LOGIN")
runTimers()
check("a suggestion with its own action (no question) in front", (offerShown() or ""):find("Bu sürümde yeni", 1, true), offerShown())
local ok = pcall(bar._scripts.OnEnter, bar)
check("hover over it: no error", ok)
return finish()
'''

tests_en = r'''
local n = #lines()
SlashCmdList.CLAUDECHAT("suggestions")
check("EN: none muted", since(n):find("No muted kinds of suggestions.", 1, true), since(n))
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en)
