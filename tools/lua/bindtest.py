"""ClaudeChat key bindings: every <Binding> in Bindings.xml calls a global ClaudeChat_* function the
addon defines and has a BINDING_NAME_ text (no ğ, ş, ı: the game's default font lacks them, an
English text in Locale_en.lua); the quick questions and phrase menu bindings open the addon's
window and its menus, and do nothing in combat.

Usage: python tools/lua/bindtest.py ClaudeChat/ClaudeChat.lua
"""
import os
import re
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

src = open(sys.argv[1], encoding="utf-8").read()
xml = open(os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), "Bindings.xml"), encoding="utf-8").read()
bindings = re.findall(r'<Binding name="(\w+)"[^>]*>\s*(\w+)\(\)', xml)
statics = [("Bindings.xml has 6 bindings", len(bindings) == 6)]
for name, fn in bindings:
    m = re.search(r'BINDING_NAME_' + name + r' = "([^"]*)"', src)
    statics.append((name + ": function " + fn + " defined", ("function " + fn + "()") in src))
    statics.append((name + ": name without ğ ş ı", bool(m) and not re.search("[ğşıĞŞ]", m.group(1))))

pre = r'''
combat = false
function InCombatLockdown() return combat end
'''

tests_tr = r'''
ClaudeChat_Quick()
check("quick binding opens the quick questions menu", row("İfadeler: hazır İngilizce cümleler") ~= nil)
ClaudeChatMenu:Hide()
ClaudeChat_Phrases()
check("phrase binding opens the phrase categories", row("Grup isteme ›") ~= nil)
ClaudeChatMenu:Hide()
combat = true
ClaudeChat_Quick()
check("in combat: nothing", not ClaudeChatMenu._shown)
check("binding names translated in English? (Turkish here)", BINDING_NAME_CLAUDECHAT_QUICK == "Soru menüsünü aç")
return finish()
'''

tests_en = r'''
check("EN: binding names", BINDING_NAME_CLAUDECHAT_QUICK == "Open the quick questions menu" and BINDING_NAME_CLAUDECHAT_PHRASES == "Open the English phrases menu", BINDING_NAME_CLAUDECHAT_QUICK)
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en, statics=statics)
