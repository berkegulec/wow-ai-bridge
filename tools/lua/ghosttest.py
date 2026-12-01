"""ClaudeChat.lua ghost (Feat.Ghost): while dead every question carries a "Durum:" line (ghost or not
released yet, the corpse's position from C_DeathInfo.GetCorpseMapPosition and yours, the spirit
healer's cost by level: free up to 10, sickness and durability loss above); PLAYER_ALIVE as a
ghost offers "corpse run or spirit healer?", PLAYER_UNGHOST drops it; alive: no line; missing
corpse API: still the state line; English.

Usage: python tools/lua/ghosttest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

pre = r'''
dead, ghost, level = false, false, 14
function UnitIsDeadOrGhost() return dead end
function UnitIsGhost() return ghost end
function UnitLevel() return level end
local function vec(x, y) return { GetXY = function() return x, y end } end
C_Map = setmetatable({ GetBestMapForUnit = function() return 1438 end, GetPlayerMapPosition = function() return vec(0.40, 0.55) end },
  { __index = function() return nil end })
C_DeathInfo = { GetCorpseMapPosition = function() return vec(0.452, 0.618) end }
'''

tests_tr = r'''
ask("x")
check("alive: no state line", not ctx():find("Durum: ölü", 1, true))
dead = true
ask("y")
check("dead, not released", ctx():find("Durum: ölü (ruh henüz bırakılmadı); ceset bu haritada 45, 62 (sen 40, 55); ruh şifacısıyla dirilmek: diriliş hastalığı ve ekipmana %25 dayanıklılık kaybı", 1, true), ctx():match("Durum:[^\n]*"))
ghost = true
fireAll("PLAYER_ALIVE")
check("ghost: suggestion", (offerShown() or ""):find("Ruh hâlindesin: cesede mi koşayım, ruh şifacısına mı?", 1, true), offerShown())
level = 8
C_DeathInfo = nil
ask("z")
check("ghost, level 8, no corpse API", ctx():find("Durum: ölü, ruh hâlinde; ceset bu haritada değil ya da okunamadı; ruh şifacısıyla dirilmek: bu seviyede bedava (hastalık yok)", 1, true), ctx():match("Durum:[^\n]*"))
dead, ghost = false, false
fireAll("PLAYER_UNGHOST")
check("revived: suggestion gone", not (offerShown() or ""):find("Ruh hâlindesin", 1, true))
fireAll("PLAYER_ALIVE")
check("PLAYER_ALIVE alive (normal resurrection): nothing", not (offerShown() or ""):find("Ruh hâlindesin", 1, true))
return finish()
'''

tests_en = r'''
dead, ghost = true, true
ask("x")
check("EN: state line", ctx():find("State: dead, a ghost; corpse on this map at 45, 62 (you at 40, 55); spirit healer: resurrection sickness", 1, true), ctx())
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en)
