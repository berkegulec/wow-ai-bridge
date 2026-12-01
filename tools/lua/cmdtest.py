"""ClaudeChat.lua command tolerance (Feat.fold, Feat.nearCommand, Feat.helpTopic): one-word commands
with Turkish letters or capitals work like their plain spelling (/ai ÖZET, /ai Öneriler,
/ai sözlük); an unknown single word close to a command gives "did you mean ...?" and asks nothing;
other single words and sentences still go to Claude; /ai yardim <konu> writes that help section
to the chat (title matched without case or Turkish letters), an unknown topic lists the topics;
English.

Usage: python tools/lua/cmdtest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

tests_tr = r'''
local function run(cmd)
  for i in pairs(DB.pending) do DB.pending[i] = nil end
  local n = #lines()
  SlashCmdList.CLAUDECHAT(cmd)
  runTimers()
  local asked
  for _, p in pairs(DB.pending) do if not p.kind then asked = true end end
  return since(n), asked
end
local t, asked = run("ÖZET")
check("/ai ÖZET = /ai ozet", t:find("Bu oturum: ", 1, true) and not asked, t)
t, asked = run("Öneriler")
check("/ai Öneriler = /ai oneriler", t:find("Kapatılmış öneri türü yok", 1, true) and not asked, t)
t, asked = run("hatirla")
check("typo: did you mean /ai hatirlat?", t:find("Bilinmeyen komut: /ai hatirla. Bunu mu demek istedin: /ai hatirlat?", 1, true) and not asked, t)
t, asked = run("noktlar")
check("typo: /ai noktalar", t:find("/ai noktalar?", 1, true) and not asked, t)
t, asked = run("merhaba")
check("a far word goes to Claude", asked and not t:find("Bilinmeyen komut", 1, true), t)
t, asked = run("ne yapayım")
check("a sentence goes to Claude", asked)
t = run("yardım komutlar")
check("/ai yardım komutlar: the Commands section", t:find("Komutlar", 1, true) and t:find("/ai sozluk [terim]", 1, true), t)
t = run("yardim BAŞLARKEN")
check("topic matched without case or Turkish letters", t:find("Başlarken", 1, true) and t:find("Sorunu alttaki kutuya yaz", 1, true), t)
t = run("yardim xyz")
check("unknown topic lists the topics", t:find("Böyle bir yardım konusu yok: xyz. Konular: Başlarken, Sohbetler", 1, true), t)
return finish()
'''

tests_en = r'''
local n = #lines()
SlashCmdList.CLAUDECHAT("summery")
runTimers()
check("EN: did you mean /ai summary?", since(n):find("Unknown command: /ai summery. Did you mean /ai summary?", 1, true), since(n))
n = #lines()
SlashCmdList.CLAUDECHAT("help commands")
check("EN: help topic", since(n):find("Commands", 1, true), since(n))
return finish()
'''

H.main(sys.argv[1], tests_tr=tests_tr, tests_en=tests_en)
