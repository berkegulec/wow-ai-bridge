"""ClaudeChat.lua group role note (Feat.Group): joining a party gives one quiet "Gruba katıldın (N
kişi): bu grupta rolüm ne?" suggestion (not at login, not twice for the same group, not for a
raid), the click asks the role question with the group in the context; leaving the group drops
it; the offers setting; English.

Usage: python tools/lua/grouptest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

pre = r'''
inGroup, inRaid, members = true, false, 3
function IsInGroup() return inGroup end
function IsInRaid() return inRaid end
function GetNumGroupMembers() return members end
'''

tests_tr = r'''
local function roster() fireAll("GROUP_ROSTER_UPDATE") end
roster()
check("in a group at login: nothing", not (offerShown() or ""):find("Gruba katıldın", 1, true), offerShown())
inGroup = false roster()
inGroup = true roster()
check("joining a party: quiet suggestion", (offerShown() or ""):find("Gruba katıldın (3 kişi): bu grupta rolüm ne?", 1, true), offerShown())
members = 4 roster()
check("same group, new member: not again (still the first one)", (offerShown() or ""):find("(3 kişi)", 1, true), offerShown())
button("Sor"):Click()
runTimers()
check("click asks the role question", body().q:find("benim rolüm ne olmalı", 1, true), body().q)
inGroup = false roster()
inGroup = true roster()
inGroup = false roster()
check("leaving drops it", not (offerShown() or ""):find("Gruba katıldın", 1, true), offerShown())
inGroup, inRaid = true, true roster()
check("raid: nothing", not (offerShown() or ""):find("Gruba katıldın", 1, true))
inGroup, inRaid = false, false roster()
DB.offers = false
inGroup = true roster()
check("offers off: nothing", not (offerShown() or ""):find("Gruba katıldın", 1, true))
return finish()
'''

tests_en = r'''
inGroup = false fireAll("GROUP_ROSTER_UPDATE")
inGroup = true fireAll("GROUP_ROSTER_UPDATE")
check("EN: suggestion", (offerShown() or ""):find("You joined a group (members: 3): what is my role here?", 1, true), offerShown())
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en)
