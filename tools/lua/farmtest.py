"""ClaudeChat.lua farm report (Feat.Farm, /ai farm): the game's loot texts as patterns (single and
"x N"), only the player's own loot counted while a run is on (other players' lines, links-less
lines and lines before the start ignored), the run survives in DB (per character); the stop
report: minutes, net money and per hour, kinds of items, vendor value (sell price x count) and
auction value from the price memory, top items sorted by value; the suggestion with the report as
extra; /ai farm bitir without a run; English.

Usage: python tools/lua/farmtest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

pre = r'''
LOOT_ITEM_SELF = "You receive loot: %s."
LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d."
LOOT_ITEM = "%s receives loot: %s."
local sells = { [2589] = 13, [2318] = 15, [4865] = 5 }
C_Item = { GetItemInfo = function(id) return "n", nil, 1, 1, 1, "t", "s", 20, "", "tex", sells[tonumber(id)] or 0 end }
function link(id, name) return "|cffffffff|Hitem:" .. id .. "::::::::|h[" .. name .. "]|h|r" end
'''

tests_tr = r'''
local function loot(msg) fireAll("CHAT_MSG_LOOT", msg) end
loot("You receive loot: " .. link(2589, "Linen Cloth") .. "x5.")
local n = #lines()
SlashCmdList.CLAUDECHAT("farm")
check("start", since(n):find("Farm başladı", 1, true))
money = 0
loot("You receive loot: " .. link(2589, "Linen Cloth") .. "x3.")
loot("You receive loot: " .. link(2589, "Linen Cloth") .. ".")
loot("You receive loot: " .. link(2318, "Light Leather") .. "x2.")
loot("Ana receives loot: " .. link(4865, "Ruined Pelt") .. ".")
loot("You receive loot: 5 Copper")
local key
for k in pairs(DB.farm) do key = k end
local r = DB.farm[key]
check("own loot counted, others ignored, before start ignored", r.items[2589].n == 4 and r.items[2318].n == 2 and not r.items[4865], r.items[2589] and r.items[2589].n)
DB.ahPrices = { [GetRealmName()] = { [2318] = { p = 40, q = 5, at = clock } } }
money = 12000
clock = clock + 45 * 60
n = #lines()
SlashCmdList.CLAUDECHAT("farm bitir")
local t = since(n)
check("report head", t:find("Farm raporu: 45 dk; para +1a 20g (saatte +1a 60g); eşya çeşidi 2, satıcı değeri 82b, müzayede fiyatıyla 80b.", 1, true), t)
check("items by value, vendor and auction", t:find("Light Leather x2: satıcı 30b, müzayede 80b", 1, true) and t:find("Linen Cloth x4: satıcı 52b", 1, true)
  and t:find("Light Leather", 1, true) < t:find("Linen Cloth x4", 1, true), t)
check("run ended", DB.farm[key] == nil)
check("suggestion", (offerShown() or ""):find("Farm bitti: Claude değerlendirsin mi?", 1, true), offerShown())
button("Sor"):Click()
runTimers()
check("click asks with the report", ctx():find("Farm raporu: 45 dk", 1, true) and body().q:find("Farm oturumumu değerlendir", 1, true))
n = #lines()
SlashCmdList.CLAUDECHAT("farm bitir")
check("stop without a run", since(n):find("Süren bir farm yok", 1, true))
loot("You receive loot: " .. link(2589, "Linen Cloth") .. ".")
check("no run: nothing counted", DB.farm[key] == nil)
return finish()
'''

tests_en = r'''
SlashCmdList.CLAUDECHAT("farm")
fireAll("CHAT_MSG_LOOT", "You receive loot: " .. link(2589, "Linen Cloth") .. "x2.")
clock = clock + 30 * 60
local n = #lines()
SlashCmdList.CLAUDECHAT("farm stop")
check("EN: report", since(n):find("Farm report: 30 min; money 0 (0 per hour); kinds of items: 1, vendor value 26c.", 1, true)
  and since(n):find("Linen Cloth x2: vendor 26c", 1, true), since(n))
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en)
