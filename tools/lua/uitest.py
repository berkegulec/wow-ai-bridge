"""Bütün ClaudeChat.lua'yı sahte bir WoW arayüzüyle yükler (ADDON_LOADED, PLAYER_LOGIN)
ve pencereyi dener: ayarlar penceresi (bir/iki sütun, satırlara tık), küçült ve
şeritten geri açma, kapatınca kısa yol, dar pencerede sohbet listesi, küçükken gelen
cevap. Bilinmeyen oyun işlevleri boş döner; burada aranan yalnız Lua hataları ve
pencerenin durum değişimleri.

--en: oyun İngilizce (enUS, WoWTR yok), Locale_en.lua yüklenir; pencere, ayarlar, yardım,
yıldızlılar ve menüler açılınca ekranda Türkçe harf kalmamalı, soruyla lang=en gitmeli,
dil ayarı değişince arayüz yeniden yüklenmeli."""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
EN = "--en" in sys.argv
locale_src = open(os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), "Locale_en.lua"), encoding="utf-8").read()

prelude = r'''
local out = {}
local function log(...) local t = {} for i = 1, select("#", ...) do t[#t+1] = tostring((select(i, ...))) end out[#out+1] = table.concat(t, " ") end
local function noop() end

-- Bilinmeyen global: alanları da çağrısı da boş dönen nesne (C_Map.X(), GetLocale()...).
local loose
loose = setmetatable({}, { __index = function() return loose end, __call = function() return nil end })
local G = _G
setmetatable(G, { __index = function(_, k)
  if type(k) == "string" and k:match("^[A-Z]") and not k:match("^ClaudeChat") then return loose end
end })
NUM_BAG_SLOTS, NUM_BANKBAGSLOTS, MAX_ACCOUNT_MACROS, MAX_CHARACTER_MACROS = 4, 7, 120, 18
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 4
function strtrim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
tinsert = table.insert
date = os.date
function time() return 1800000000 end
function GetTime() return 1000 end
function hooksecurefunc() end
function issecretvalue() return false end
function InCombatLockdown() return false end
function GetBuildInfo() return "11.0", "1", "x", 110000 end
function GetLocale() return LOCALE end
local reloaded
function ReloadUI() reloaded = true end
function UnitName() return "Berk" end
function GetRealmName() return "Forever" end
function UnitLevel() return 17 end
function UnitClass() return "Savaşçı", "WARRIOR" end
function GetMoney() return 0 end
function PlaySound() end
UISpecialFrames = {}
SlashCmdList = {}
-- Başka bir addon da /ai tanımlamış (çakışma uyarısı sınanır)
SlashCmdList.OTHERADDON = function() end
SLASH_OTHERADDON1 = "/AI"
local printed = {}
function print(...) local t = {} for i = 1, select("#", ...) do t[#t+1] = tostring((select(i, ...))) end printed[#printed+1] = table.concat(t, " ") end
BackdropTemplateMixin = {}
SOUNDKIT = { TELL_MESSAGE = 1 }
local timers = {}
C_Timer = {
  After = function(_, fn) timers[#timers + 1] = fn end,
  NewTicker = function() return { Cancel = noop } end,
  NewTimer = function() return { Cancel = noop } end,
}
local function runTimers() local t = timers timers = {} for _, fn in ipairs(t) do fn() end end

-- Çerçeveler ------------------------------------------------------------
local M = {}
local W = { __index = function(t, k) local m = M[k] if m then return m end if type(k) == "string" and k:match("^[A-Z]") then return noop end end }
local frames = {}
local function widget(kind, name, parent)
  local w = setmetatable({ _kind = kind, _name = name, _shown = true, _w = 0, _h = 0, _scripts = {}, _text = "", _children = {}, _parent = parent }, W)
  if parent and type(parent) == "table" and parent._children then
    parent._children[#parent._children + 1] = w
  end
  frames[#frames + 1] = w
  if name then G[name] = w end
  return w
end
function M:SetScript(e, fn) self._scripts[e] = fn end
function M:GetScript(e) return self._scripts[e] end
function M:HookScript(e, fn)
  local old = self._scripts[e]
  self._scripts[e] = old and function(...) old(...) fn(...) end or fn
end
local function fire(w, e, ...) local fn = w._scripts[e] if fn then fn(w, ...) end end
function M:Show() if not self._shown then self._shown = true fire(self, "OnShow") end end
function M:Hide() if self._shown then self._shown = false fire(self, "OnHide") end end
function M:SetShown(v) if v then self:Show() else self:Hide() end end
function M:IsShown() return self._shown end
function M:IsVisible() return self._shown end
local function sized(self, w, h)
  if w ~= self._w or h ~= self._h then self._w, self._h = w, h fire(self, "OnSizeChanged", w, h) end
end
function M:SetSize(w, h) sized(self, w, h) end
function M:SetWidth(w) sized(self, w, self._h) end
function M:SetHeight(h) sized(self, self._w, h) end
function M:GetWidth() return self._w end
function M:GetHeight() return self._h end
function M:GetSize() return self._w, self._h end
function M:SetText(t) self._text = t or "" end
function M:GetText() return self._text end
function M:GetStringWidth() return #tostring(self._text) * 6 end
function M:GetStringHeight() return 14 end
function M:SetPoint(p, a, b, c, d) self._point = { p, a, b, c, d } end
function M:ClearAllPoints() self._point = nil end
function M:GetPoint() local p = self._point or { "CENTER" } return p[1], UIParent, "CENTER", 0, 0 end
function M:GetLeft() return 100 end
function M:GetTop() return 700 end
function M:GetCenter() return 500, 400 end
function M:GetEffectiveScale() return 1 end
function M:GetFrameLevel() return 1 end
function M:IsMouseOver() return false end
function M:HasFocus() return false end
function M:GetFont() return "font.ttf", 13, "" end
function M:SetFont() return true end
function M:GetVerticalScrollRange() return 0 end
function M:GetVerticalScroll() return 0 end
function M:SetAlpha(a) self._alpha = a end
function M:SetMinMaxValues(lo, hi) self._max = hi end
function M:SetVerticalScroll(v) self._vscroll = v end
function M:AtBottom() return true end
function M:GetNumMessages() return 0 end
function M:CreateFontString(name) return widget("FontString", name, self) end
function M:CreateTexture(name) return widget("Texture", name, self) end
function M:RegisterEvent(e) self._events = self._events or {} self._events[e] = true end
function M:Click(button) fire(self, "OnClick", button or "LeftButton") end
function M:AddMessage(t) self._lines = self._lines or {} self._lines[#self._lines + 1] = t end
function M:Clear() self._lines = {} end

function CreateFrame(kind, name, parent) return widget(kind, name, parent) end
function CreateFont(name) return widget("Font", name) end
UIParent = widget("Frame", "UIParent")
Minimap = widget("Frame", "Minimap")
Minimap._w = 140
ChatFontNormal = widget("Font", "ChatFontNormal")
-- Oyunun Ayarlar paneli (Esc > Ayarlar > AddOns) ve oyun menüsü
SettingsPanel = widget("Frame", "SettingsPanel")
GameMenuFrame = widget("Frame", "GameMenuFrame")
function HideUIPanel(f) f:Hide() end
addonCategories = {}
Settings = {
  RegisterCanvasLayoutCategory = function(frame, name) return { frame = frame, name = name, GetID = function() return 1 end } end,
  RegisterAddOnCategory = function(c) addonCategories[#addonCategories + 1] = c end,
}

-- Köprü (Bridge.lua) ------------------------------------------------------
local K = setmetatable({ SLOTS = 300, SIGNALS = 500 }, { __index = function() return noop end })
function K:AppState() return "ready" end
function K:CheckApp(cb) cb("ready") end
function K:FindVoice() return "ClaudeChat" end
function K:Init(db, hasPending, onInbox, onTrouble) K.onInbox = onInbox end
local ns = { Bridge = K }
-- Gönderilen istek: küçük bir "anahtar=değer;" dökümü (gerçek JSON burada gerekmez)
function K.Json(t) local parts = {} for k, v in pairs(t) do parts[#parts + 1] = tostring(k) .. "=" .. tostring(v) end return table.concat(parts, ";") end
function K:ClipText(id, payload) K.lastPayload = payload return "clip" end
'''

tests = r'''
local function find(parent, test)
  for _, c in ipairs(parent._children) do
    if test(c) then return c end
  end
end
local function check(label, ok) log((ok and "TAMAM " or "HATA  ") .. label) end

local loader
for _, f in ipairs(frames) do
  if f._events and f._events.ADDON_LOADED then loader = f end
end
fire(loader, "OnEvent", "ADDON_LOADED", "ClaudeChat")
fire(loader, "OnEvent", "PLAYER_LOGIN")
runTimers()
local DB = ClaudeChatDB
local frame = ClaudeChatFrame
check("pencere kuruldu ve açık", frame and frame:IsShown())

-- Oyunun Ayarlar > AddOns sayfası: düğme oyunun menülerini kapatıp kendi penceremizi açar
local cat = addonCategories[1]
check("Ayarlar > AddOns: AI Sohbet sayfası kayıtlı", #addonCategories == 1 and cat.name == "AI Sohbet" and cat.frame ~= nil)
local openSettings = cat and find(cat.frame, function(c) return c._kind == "Button" and c._text == "Ayarları aç" end)
SettingsPanel:Show() GameMenuFrame:Show()
if openSettings then openSettings:Click() end
check("Ayarlar > AddOns: Ayarları aç ayarlar penceresini açar, oyunun menüleri kapanır",
  ClaudeChatSettings and ClaudeChatSettings:IsShown() and not SettingsPanel:IsShown() and not GameMenuFrame:IsShown())
if ClaudeChatSettings then ClaudeChatSettings:Hide() end

-- Ayarlar penceresi
SlashCmdList.CLAUDECHAT("ayarlar")
local S = ClaudeChatSettings
check("ayarlar penceresi açıldı", S and S:IsShown())
local credit
for _, f in ipairs(frames) do if type(f._text) == "string" and f._text:find("Geliştiren: ", 1, true) and f._parent and f._parent._parent == S then credit = f end end
check("ayarlarda künye: geliştiren ve GitHub", credit and credit._text:find("berkegulec", 1, true) and credit._text:find("GitHub", 1, true))
log("ayar satırı: " .. #S.rows .. ", bölüm: " .. #S.sections)
S.scroll:SetSize(570, 240)
check("ayarlarda kaydırma çubuğu: sığınca gizli", S.scroll.bar and S.scroll.bar._alpha == 0)
S.scroll.GetVerticalScrollRange = function() return 200 end
S.scroll.bar.update()
check("ayarlarda kaydırma çubuğu: taşınca görünür, sürükleyince kayar", S.scroll.bar._alpha == 1 and S.scroll.bar._max == 200)
S.scroll.bar._scripts.OnValueChanged(S.scroll.bar, 80)
check("çubuk sürüklendi: ayarlar 80 px kaydı", S.scroll._vscroll == 80)
S.scroll.GetVerticalScrollRange = nil
local cols = {}
for _, sec in ipairs(S.sections) do
  local x = sec.rows[1]._point[4]
  cols[x] = true
end
local n = 0 for _ in pairs(cols) do n = n + 1 end
check("geniş pencerede iki sütun", n == 2)
S.scroll:SetSize(320, 240)
cols, n = {}, 0
for _, sec in ipairs(S.sections) do cols[sec.rows[1]._point[4]] = true end
for _ in pairs(cols) do n = n + 1 end
check("dar pencerede tek sütun", n == 1)
log("içerik yüksekliği (tek sütun): " .. S.content._h)

-- Satırlara tık: her ayar değişir, yazılar yenilenir
local before = {}
for k, v in pairs(DB) do if type(v) ~= "table" then before[k] = v end end
for _, row in ipairs(S.rows) do
  row:Click("LeftButton")
end
local changed = {}
for _, k in ipairs({ "fontSize", "autoSidebar", "closeToMini", "hideButton", "answerLinks", "soundAlert", "autoOpen", "richContext", "offers", "memDefault", "translate" }) do
  if DB[k] ~= before[k] then changed[#changed + 1] = k .. "=" .. tostring(DB[k]) end
end
log("değişen: " .. table.concat(changed, ", "))
check("bütün ayarlar değişti", #changed == 11)
for _, row in ipairs(S.rows) do
  if row.def.kind == "cycle" then log("seçenek: " .. row.def.label .. " -> " .. row.control:GetText()) end
  if row.def.kind == "step" then log("yazı boyutu: " .. row.value:GetText()) end
end
-- geri al (ikinci tık), pencere modu üç adımda başa döner
for _, row in ipairs(S.rows) do
  if row.def.kind == "check" then row:Click("LeftButton") end
  if row.def.kind == "step" then row:Click("RightButton") end
end
for _, row in ipairs(S.rows) do
  if row.def.label == "Pencere" then
    row:Click("LeftButton")
    check("pencere modu ikinci adım: bildirim yok", row.control:GetText() == "Açılmaz, bildirim yok" and DB.autoOpen == false and DB.toast == false)
    row:Click("LeftButton")
    row:Click("RightButton")
    check("sağ tık geri: bildirim yok", row.control:GetText() == "Açılmaz, bildirim yok")
    row:Click("LeftButton")
  end
end
check("ayarlar eski haline döndü", DB.closeToMini == nil and DB.autoOpen == nil and DB.toast == nil and DB.fontSize == 13 and DB.autoSidebar == true)
SlashCmdList.CLAUDECHAT("ayarlar")
check("/claude ayarlar açık pencereyi kapatmaz", S:IsShown())

-- Küçült
local closeB = find(frame, function(c) return c._kind == "Button" and c._text == "x" end)
local miniB = find(frame, function(c) return c._kind == "Button" and c._text == "" and c._w == 22 end)
local chatsB = find(frame, function(c) return c._kind == "Button" and c._text == "Sohbetler" end)
check("üst çubukta kapat, küçült, Sohbetler", closeB and miniB and chatsB)
miniB:Click()
check("küçült: pencere kapandı, şerit çıktı", not frame:IsShown() and DB.minimized and ClaudeChatMini and ClaudeChatMini:IsShown())
log("şerit: " .. ClaudeChatMini.text:GetText())
-- küçükken cevap gelir: pencere açılmaz, şeritte yeni cevap
DB.pending[77] = { session = DB.sessions[DB.current].id, at = time() }
K.onInbox({ answers = { { id = 77, text = "Hogger Elwynn'in güneyinde." } } })
runTimers()
check("küçükken cevap: pencere kapalı kaldı", not frame:IsShown())
log("şerit: " .. ClaudeChatMini.text:GetText())
ClaudeChatMini._scripts.OnClick(ClaudeChatMini, "LeftButton")
check("şeride tık: pencere açıldı, şerit kalktı", frame:IsShown() and not ClaudeChatMini:IsShown() and DB.minimized == nil)

-- Kapat: kısa yol ayarı kapalıyken şerit kalmaz, açıkken kalır
closeB:Click()
check("kapat (ayar kapalı): şerit yok", not frame:IsShown() and not ClaudeChatMini:IsShown())
frame:Show()
DB.closeToMini = true
frame:Hide() -- Esc de böyle kapatır
check("kapat (ayar açık): şerit kaldı", ClaudeChatMini:IsShown() and DB.minimized)
SlashCmdList.CLAUDECHAT("")
check("/claude: pencere geri geldi", frame:IsShown() and not ClaudeChatMini:IsShown())
DB.closeToMini = nil

-- Dar pencere: sohbet listesi kendiliğinden kapanır, Sohbetler ile açılır
local side = find(frame, function(c) return c._w == 180 end)
frame:SetSize(660, 420)
check("geniş: sohbet listesi açık", side:IsShown())
frame:SetSize(480, 420)
check("dar: sohbet listesi kapandı", not side:IsShown())
-- Durum satırı (ipuçları) yazıya göre büyüyüp küçülmez: dar pencerede iki, genişte bir satır
local tb
for _, f in ipairs(frames) do if f._kind == "Button" and f._text == "Hazır sorular" then tb = f._parent end end
local st = tb._point[2]
tb._scripts.OnSizeChanged(tb, 300)
local narrowH = st._h
st:SetText(string.rep("uzun bir ipucu ", 30))
check("dar: durum satırı iki satır, uzun yazıda da aynı", narrowH > 0 and st._h == narrowH)
tb._scripts.OnSizeChanged(tb, 700)
check("geniş: durum satırı tek satır", st._h > 0 and st._h * 2 == narrowH)
chatsB:Click()
check("dar + Sohbetler: liste açıldı", side:IsShown())
frame:SetSize(700, 420)
frame:SetSize(480, 420)
check("genişleyip yeniden daralınca liste yine kapandı", not side:IsShown())
frame:SetSize(700, 420)
chatsB:Click()
check("geniş + Sohbetler: liste kapandı (tercih)", not side:IsShown() and DB.sidebar == false)
chatsB:Click()
check("geniş + Sohbetler: liste açıldı", side:IsShown() and DB.sidebar == true)

-- Cevapta yetenek dizilimi: "Çubuğa diz" bağlantısı çıkar, tıklanınca hata vermez
local chat
for _, f in ipairs(frames) do if f._kind == "ScrollingMessageFrame" then chat = f end end
DB.pending[78] = { session = DB.sessions[DB.current].id, at = time() }
K.onInbox({ answers = { { id = 78, text = "1 Charge, 2 Heroic Strike.", bar = { { slot = 1, name = "Charge" }, { slot = 2, name = "Heroic Strike" }, { slot = 13, name = "Yanlış" } } } } })
local link
for _, l in ipairs(chat._lines or {}) do
  if l:find("Çubuğa diz", 1, true) then link = l end
end
log("bağlantı: " .. tostring(link and link:gsub("|", "!")))
check("Çubuğa diz bağlantısı (13. tuş atıldı)", link and link:find("1 Charge, 2 Heroic Strike]", 1, true))
local data = link and link:match("|H(addon:claudechat:bar:%d+:%d+)|h")
chat._scripts.OnHyperlinkClick(chat, data, "", "LeftButton")
local said
for _, l in ipairs(chat._lines or {}) do
  if l:find("Eylem çubuğu", 1, true) then said = l end
end
log("tık: " .. tostring(said))
check("bağlantıya tık çubuk koduna ulaştı", said ~= nil)

-- Alt alta link satırları arasında boş satır (oyunda ortadaki linkin üstüne gelinemiyordu)
DB.pending[79] = { session = DB.sessions[DB.current].id, at = time() }
K.onInbox({ answers = { { id = 79, text = "Iki yer.", points = {
  { map = "Elwynn Forest", x = 42, y = 65, label = "Birinci" }, { map = "Elwynn Forest", x = 40, y = 60, label = "Ikinci" },
  { map = "Elwynn Forest", x = 30, y = 50, label = "Ucuncu" } } } } })
local at = {}
for i, l in ipairs(chat._lines or {}) do
  for _, name in ipairs({ "Birinci", "Ikinci", "Ucuncu", "Yıldızla" }) do
    if l:find(name, 1, true) then at[name] = i end
  end
end
check("link satırları arasında boş satır", at.Birinci and at.Ikinci == at.Birinci + 2 and at.Ucuncu == at.Ikinci + 2
  and chat._lines[at.Birinci + 1] == " " and chat._lines[at.Ikinci + 1] == " " and at["Yıldızla"] == at.Ucuncu + 2)

-- Yardım: ayrı pencerede, sohbete yazılmaz
local before = #(chat._lines or {})
SlashCmdList.CLAUDECHAT("yardim")
check("yardım penceresi açıldı", ClaudeChatHelp and ClaudeChatHelp:IsShown())
check("yardım sohbete yazılmadı", #(chat._lines or {}) == before)
ClaudeChatHelp.scroll:SetSize(500, 380)
local helpText = ClaudeChatHelp.text:GetText()
check("yardım metni bölümlü", helpText:find("Başlarken", 1, true) and helpText:find("Çubuğa diz", 1, true) and helpText:find("Komutlar", 1, true))
check("Hakkında: geliştirici ve GitHub adresi", helpText:find("Geliştiren: berkegulec", 1, true) and helpText:find("github.com/berkegulec/wow-ai-bridge", 1, true) and not helpText:find("Forever", 1, true) and not helpText:find("WoWTR", 1, true))
local gh = find(ClaudeChatHelp, function(c) return c._kind == "Button" and c._text == "GitHub'ı kopyala" end)
gh:Click()
check("GitHub'ı kopyala: adres kopyalama kutusunda", ClaudeChatCopy and ClaudeChatCopy:IsShown() and ClaudeChatCopy.text == "https://github.com/berkegulec/wow-ai-bridge")
ClaudeChatCopy:Hide()

-- /ai test: the report goes into the help window, the chat gets one summary line
local beforeTest = #(chat._lines or {})
rawset(K, "usedSlots", 3)
local okTest, errTest = pcall(SlashCmdList.CLAUDECHAT, "test")
if not okTest then log("HATA  /ai test: " .. tostring(errTest)) end
ClaudeChatHelp.scroll:SetSize(500, 380)
local reportText = ClaudeChatHelp.text:GetText() or ""
local summary
for i = beforeTest + 1, #(chat._lines or {}) do
  if chat._lines[i]:find("sınaması ayrı pencerede", 1, true) then summary = true end
end
check("/ai test: rapor kendi penceresinde, sohbete özet", okTest and ClaudeChatHelp:IsShown() and reportText:find("tamam", 1, true)
  and not reportText:find("Başlarken", 1, true) and summary and (#chat._lines - beforeTest) <= 8)
SlashCmdList.CLAUDECHAT("yardim")
check("yardım yeniden yardımı gösterir", (ClaudeChatHelp.text:GetText() or ""):find("Başlarken", 1, true) ~= nil)
SlashCmdList.CLAUDECHAT("yardim")
SlashCmdList.CLAUDECHAT("yeni")
local hintLine
for _, l in ipairs(chat._lines or {}) do if l:find("addon:claudechat:help", 1, true) then hintLine = l end end
check("boş sohbette tek satır ve Yardım bağlantısı", hintLine ~= nil)
ClaudeChatHelp:Hide()
chat._scripts.OnHyperlinkClick(chat, "addon:claudechat:help:0:0", "", "LeftButton")
check("Yardım bağlantısı pencereyi açtı", ClaudeChatHelp:IsShown())
local helpB = find(frame, function(c) return c._kind == "Button" and c._text == "?" end)
helpB:Click()
check("? düğmesi yardımı kapattı", not ClaudeChatHelp:IsShown())

-- Komut: /ai ana komut, /claude ve /sor da çalışır
check("/ai komutu, /claude, /sor ve yedek /aisohbet", SLASH_CLAUDECHAT1 == "/ai" and SLASH_CLAUDECHAT2 == "/claude" and SLASH_CLAUDECHAT3 == "/sor" and SLASH_CLAUDECHAT4 == "/aisohbet")
local warned
for _, line in ipairs(printed) do if line:find("/ai komutunu başka bir addon da kullanıyor (OTHERADDON)", 1, true) then warned = true end end
check("/ai çakışması girişte bildirildi", warned)

-- Yıldız ve etiket: soru sorulur, cevap gelir, yıldızlanır, etiketlenir
SlashCmdList.CLAUDECHAT("Hogger nerede?")
runTimers()
local qid
for id, p in pairs(DB.pending) do if not p.kind then qid = id end end
check("soru bekleyenlere girdi", qid ~= nil)
K.onInbox({ answers = { { id = qid, text = "Hogger Elwynn Forest'ta, Westbrook Garrison'un güneyinde." } } })
local starData
for _, l in ipairs(chat._lines or {}) do
  local d = l:match("|H(addon:claudechat:star:%d+:0)|h")
  if d then starData = d end
end
check("cevabın altında Yıldızla bağlantısı", starData ~= nil)
chat._scripts.OnHyperlinkClick(chat, starData, "", "LeftButton")
check("yıldızlandı, sorusuyla", DB.starred and #DB.starred == 1 and DB.starred[1].q == "Hogger nerede?")
chat._scripts.OnHyperlinkClick(chat, (starData:gsub(":star:", ":tag:")), "", "LeftButton")
check("etiket kutusu açıldı", ClaudeChatTags and ClaudeChatTags:IsShown())
ClaudeChatTagEdit:SetText("farm, makro; Farm")
ClaudeChatTagEdit._scripts.OnEnterPressed(ClaudeChatTagEdit)
local tags = DB.starred[1].tags
check("etiketler kaydedildi, tekrar yok", #tags == 2 and tags[1] == "farm" and tags[2] == "makro" and not ClaudeChatTags:IsShown())
SlashCmdList.CLAUDECHAT("yildiz")
local W = ClaudeChatStarred
W:SetSize(600, 480)
W.listScroll:SetSize(560, 150)
W.detailScroll:SetSize(560, 180)
check("Yıldızlılar penceresi: 1 kayıt", W:IsShown() and W.count:GetText() == "1 / 1")
local detail = W.detail:GetText()
check("ayrıntıda soru, cevap, etiket", detail:find("Soru:", 1, true) and detail:find("Westbrook", 1, true) and detail:find("farm, makro", 1, true))
W.search:SetText("yokboylebirsey")
W.search._scripts.OnTextChanged(W.search)
check("arama süzdü", W.count:GetText() == "0 / 1")
W.search:SetText("MAKRO")
W.search._scripts.OnTextChanged(W.search)
check("etikette büyük/küçük harfsiz arama", W.count:GetText() == "1 / 1")
local goB = find(W, function(c) return c._kind == "Button" and c._text == "Sohbete git" end)
goB:Click()
check("Sohbete git: pencere açık", frame:IsShown())
chat._scripts.OnHyperlinkClick(chat, starData, "", "LeftButton")
check("ikinci tık yıldızı kaldırdı, pencere boş", #DB.starred == 0 and W.count:GetText() == "0 / 0")

-- Link üstünde basıp fare biraz kayınca (WoW sürükleme sayar): tık sayılır, pencere taşınmaz,
-- aynı basışın asıl tıkı ikinci kez çalışmaz; boş yerde sürükleme pencereyi taşır.
local moved = 0
frame.StartMoving = function() moved = moved + 1 end
chat._scripts.OnHyperlinkEnter(chat, starData)
chat._scripts.OnDragStart(chat)
check("link üstünde sürükleme: tık sayıldı, pencere taşınmadı", #DB.starred == 1 and moved == 0)
chat._scripts.OnHyperlinkClick(chat, starData, "", "LeftButton")
check("aynı basışın asıl tıkı ikinci kez çalışmadı", #DB.starred == 1)
chat._scripts.OnDragStop(chat)
chat._scripts.OnHyperlinkLeave(chat)
chat._scripts.OnDragStart(chat)
chat._scripts.OnDragStop(chat)
check("boş yerde sürükleme pencereyi taşır", moved == 1)
chat._scripts.OnHyperlinkClick(chat, starData, "", "LeftButton")
check("sonraki tık yine çalışır", #DB.starred == 0)
frame.StartMoving = nil
local questHint
chat._scripts.OnHyperlinkEnter(chat, "addon:claudechat:quest:1:1")
for _, f in ipairs(frames) do
  if type(f._text) == "string" and f._text:find("Görevi seçer", 1, true) then questHint = true end
end
chat._scripts.OnHyperlinkLeave(chat)
check("görev linkinin üstüne gelince açıklama", questHint)

-- Yeniden yükleme: küçültülmüş durum kalır
miniB:Click()
log("kayıt: shown=" .. tostring(DB.shown) .. " minimized=" .. tostring(DB.minimized))
return table.concat(out, "\n")
'''

tests_en = r'''
local function find(parent, test)
  for _, c in ipairs(parent._children) do
    if test(c) then return c end
  end
end
local function check(label, ok) log((ok and "TAMAM " or "HATA  ") .. label) end
local TR_LETTERS = { "ç", "ğ", "ı", "ö", "ş", "ü", "Ç", "Ğ", "İ", "Ö", "Ş", "Ü" }
local function hasTR(t)
  for _, c in ipairs(TR_LETTERS) do
    if t:find(c, 1, true) then return true end
  end
end
-- Görünen bütün yazılar (düğmeler, başlıklar, sohbet satırları): Türkçe harf kalmamalı.
local function turkishLeft()
  local bad = {}
  for _, f in ipairs(frames) do
    for _, t in ipairs({ f._text, unpack(f._lines or {}) }) do
      if type(t) == "string" and hasTR(t) then bad[#bad + 1] = t end
    end
  end
  return bad
end

local loader
for _, f in ipairs(frames) do
  if f._events and f._events.ADDON_LOADED then loader = f end
end
fire(loader, "OnEvent", "ADDON_LOADED", "ClaudeChat")
fire(loader, "OnEvent", "PLAYER_LOGIN")
runTimers()
local DB = ClaudeChatDB
local frame = ClaudeChatFrame
check("EN: pencere kuruldu ve açık", frame and frame:IsShown())
local cat = addonCategories[1]
check("EN: Ayarlar > AddOns sayfası AI Chat adıyla, düğme Open settings", cat and cat.name == "AI Chat"
  and find(cat.frame, function(c) return c._kind == "Button" and c._text == "Open settings" end))
local title
for _, f in ipairs(frames) do if f._text == "AI Chat" then title = f end end
check("EN: başlık AI Chat", title ~= nil)
check("EN: tuş ataması adı İngilizce", BINDING_NAME_CLAUDECHAT_TOGGLE == "Open / close the window")

SlashCmdList.CLAUDECHAT("settings")
local S = ClaudeChatSettings
check("EN: /ai settings ayarları açtı", S and S:IsShown())
local headers = {}
for _, sec in ipairs(S.sections) do headers[#headers + 1] = sec.header:GetText() end
check("EN: ayar bölümleri İngilizce (" .. table.concat(headers, ", ") .. ")", headers[1] == "Appearance")
SlashCmdList.CLAUDECHAT("help")
check("EN: /ai help yardımı açtı", ClaudeChatHelp and ClaudeChatHelp:IsShown())
SlashCmdList.CLAUDECHAT("star")
check("EN: /ai star yıldızlıları açtı", ClaudeChatStarred and ClaudeChatStarred:IsShown())

-- Cevap gelir: altındaki bağlantılar İngilizce
DB.pending[77] = { session = DB.sessions[DB.current].id, at = time() }
K.onInbox({ answers = { { id = 77, text = "Hogger is south of Goldshire." } } })
runTimers()
local lines = {}
for _, f in ipairs(frames) do for _, t in ipairs(f._lines or {}) do lines[#lines + 1] = t end end
local all = table.concat(lines, "\n")
check("EN: cevap altında Star / Copy / More", all:find("[Star]", 1, true) and all:find("[More ›]", 1, true) and all:find("[Copy]", 1, true))

-- Menüler: hazır sorular ve ekle
for _, f in ipairs(frames) do
  if f._kind == "Button" and (f._text == "Quick questions" or f._text == "Attach") then f:Click() end
end
local bad = turkishLeft()
check("EN: ekranda Türkçe harf yok (" .. #bad .. ")", #bad == 0)
for i = 1, math.min(#bad, 15) do log("  türkçe kaldı: " .. bad[i]) end

-- Soru: istekle lang=en gider
SlashCmdList.CLAUDECHAT("where is hogger")
runTimers()
check("EN: soruyla lang=en gitti", K.lastPayload and K.lastPayload:find("lang=en", 1, true))
-- Oyun bağlamı da İngilizce: başlıklar İngilizce, Türkçe harf kalmadı (oyunun verdiği sınıf adı hariç)
local ctx = (K.lastPayload or ""):match("ctx=(.-);[%a]+=") or (K.lastPayload or ""):match("ctx=(.*)$") or ""
ctx = ctx:gsub(UnitClass("player") or "", "")
local TR_BYTES = "[" .. string.char(195, 196, 197) .. "]" -- ç ö ü / ğ ı İ / ş: UTF-8 ilk baytları
check("EN: oyun bağlamı İngilizce", ctx:find("Location:", 1, true) and ctx:find("Character: level", 1, true)
  and not ctx:find("Konum", 1, true) and not ctx:find(TR_BYTES))
if not ctx:find("Location:", 1, true) or ctx:find(TR_BYTES) then log("  bağlam: " .. ctx) end

-- Dil ayarı: Otomatik -> Türkçe; arayüz yeniden yüklenir
local langRow
for _, row in ipairs(S.rows) do if row.def.label == "Dil / Language" then langRow = row end end
check("EN: dil satırı Auto (English) yazıyor", langRow and langRow.control:GetText() == "Auto (English)")
langRow:Click("LeftButton")
check("EN: dil Türkçe oldu ve arayüz yeniden yüklendi", DB.lang == "tr" and reloaded)
return table.concat(out, "\n")
'''

if EN:
    prelude = prelude.replace("local reloaded", 'LOCALE = "enUS"\nlocal reloaded')
    prelude += "\n(function(...)\n" + locale_src + "\nend)(\"ClaudeChat\", ns)\n"
    tests = tests_en
else:
    prelude = prelude.replace("local reloaded", 'LOCALE = "trTR"\nlocal reloaded')
chunk_src = prelude + "\nlocal chunk = function(...)\n" + src + "\nend\nchunk(\"ClaudeChat\", ns)\n" + tests
chunk = chunk_src.encode("utf-8")
lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
L = lua.luaL_newstate()
lua.luaL_openlibs(L)
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=uitest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
text = (lua.lua_tolstring(L, -1, None) or b"").decode("utf-8", "replace")
sys.stdout.reconfigure(encoding="utf-8")
print(text if r == 0 else "LUA HATASI: " + text)
sys.exit(0 if r == 0 and "HATA  " not in text else 1)
