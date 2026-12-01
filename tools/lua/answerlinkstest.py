"""ClaudeChat.lua answer links row and "Daha fazla" (Feat.moreMenu): an answer's bottom row has
Yıldızla, Kopyala and "Daha fazla ›" (the tags too once tagged, see uitest.py; no inline Gruba yaz / Sesli oku);
"Daha fazla" opens a menu with tagging, posting to the group or the guild and reading aloud;
posting keeps its two picks (the first only arms, the second posts), and nothing is posted by
the first pick; hovering the link explains it; English.

Usage: python tools/lua/answerlinkstest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

pre = r'''
posted = {}
C_ChatInfo = { SendChatMessage = function(msg, channel) posted[#posted + 1] = channel .. ":" .. msg end }
function IsInGroup(cat) return cat == nil end
function IsInRaid() return false end
'''

tests_tr = r'''
local id = ask("Hogger nerede?")
K.onInbox({ answers = { { id = id, ok = true, text = "Elwynn'in güneybatısında." } } })
runTimers()
local bottom
for _, l in ipairs(lines()) do if l:find("Daha fazla ›", 1, true) then bottom = l end end
check("bottom row: Yıldızla, Kopyala, Daha fazla", bottom and bottom:find("[Yıldızla]", 1, true) and bottom:find("[Kopyala]", 1, true) and bottom:find("[Daha fazla ›]", 1, true), bottom)
check("no inline Gruba yaz / Sesli oku / Etiketle", not bottom:find("Gruba yaz", 1, true) and not bottom:find("Sesli oku", 1, true) and not bottom:find("[Etiketle]", 1, true), bottom)
local more = bottom:match("|H(addon:claudechat:more:%d+:0)|h")
local chat
for _, f in ipairs(frames) do if f._kind == "ScrollingMessageFrame" then chat = f end end
chat._scripts.OnHyperlinkEnter(chat, more)
local hover
for _, f in ipairs(frames) do if tostring(f._text):find("Etiketle, gruba ya da guild'e yaz, sesli oku.", 1, true) then hover = true end end
check("hover explains it", hover)
chat._scripts.OnHyperlinkClick(chat, more, "", "LeftButton")
check("menu: tag, group, guild, read aloud", menuRows()[1] and row("Etiketle") and row("Gruba / raide yaz") and row("Guild'e yaz") and row("Sesli oku"))
row("Gruba / raide yaz"):Click("LeftButton")
check("first pick: nothing posted", #posted == 0) -- (no runTimers here: the mock would fire the 4 s disarm at once)
chat._scripts.OnHyperlinkClick(chat, more, "", "LeftButton")
row("Gruba / raide yaz"):Click("LeftButton")
runTimers()
check("second pick: posted to the party", posted[1] and posted[1]:find("PARTY:Claude: Elwynn'in güneybatısında.", 1, true), posted[1])
return finish()
'''

tests_en = r'''
local id = ask("Where?")
K.onInbox({ answers = { { id = id, ok = true, text = "There." } } })
runTimers()
local bottom
for _, l in ipairs(lines()) do if l:find("More ›", 1, true) then bottom = l end end
check("EN: row", bottom and bottom:find("[Star]", 1, true) and bottom:find("[Copy]", 1, true), bottom)
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en)
