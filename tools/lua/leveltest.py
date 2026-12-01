"""ClaudeChat.lua level-up card (Feat.levelCard): a second after PLAYER_LEVEL_UP the level suggestion
gets an extra with what the level brings: unspent talent points (and the talent plan's next step),
the trainer note on even levels, dungeons opening at this level and the ones in range; a
suggestion dismissed within that second does not come back; English.

Usage: python tools/lua/leveltest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

pre = r'''
level, points = 17, 1
function UnitLevel() return level end
function UnitCharacterPoints() return points end
'''

tests_tr = r'''
fireAll("PLAYER_LEVEL_UP", 17)
runTimers()
check("level suggestion", (offerShown() or ""):find("Seviye 17 oldun", 1, true), offerShown())
button("Sor"):Click()
runTimers()
local c = ctx()
check("card: talent point, dungeons opening and in range", c:find("YENİ SEVİYE 17; harcanmamış yetenek puanı: 1; bu seviyede açılan zindan: Wailing Caverns (17-24), The Deadmines (17-26); seviyene uygun zindanlar: Ragefire Chasm (13-18)", 1, true), c:match("YENİ SEVİYE[^\n]*"))
level, points = 18, 0
fireAll("PLAYER_LEVEL_UP", 18)
runTimers()
button("Sor"):Click()
runTimers()
c = ctx()
check("even level: trainer note, no talent part", c:find("YENİ SEVİYE 18; çift seviye: sınıf eğitmeninde yeni büyü ya da rütbe olur; seviyene uygun zindanlar: Ragefire Chasm (13-18), Wailing Caverns (17-24), The Deadmines (17-26)", 1, true), c:match("YENİ SEVİYE[^\n]*"))
level = 19
fireAll("PLAYER_LEVEL_UP", 19)
local bar = button("Sor")._parent
for _, ch in ipairs(bar._children) do if ch._kind == "Button" and ch._text == "x" then ch:Click("LeftButton") end end
runTimers()
check("dismissed within the second: not back", not (offerShown() or ""):find("Seviye 19", 1, true), offerShown())
return finish()
'''

tests_en = r'''
fireAll("PLAYER_LEVEL_UP", 17)
runTimers()
button("Ask"):Click()
runTimers()
check("EN: card", ctx():find("NEW LEVEL 17; unspent talent points: 1; dungeon opening at this level: Wailing Caverns (17-24)", 1, true), ctx():match("NEW LEVEL[^\n]*"))
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en)
