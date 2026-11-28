-- ClaudeChat (oyunda "AI Sohbet"): oyun içinden yapay zekâya (bugün Claude) soru sormak için sohbet penceresi.
--
-- WoW addon'ları internete çıkamaz ve program başlatamaz. Soruyu Claude'a
-- bilgisayardaki "WoW AI Bridge" uygulaması iletir; taşıma Bridge.lua'da.
-- Sohbetler ve pencere ayarları burada (ClaudeChatDB); Claude ayarları (model,
-- web araması, cevap uzunluğu) uygulamanın penceresinde.

local ADDON_NAME, ns = ...
local K = ns.Bridge

local GetMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
local VERSION = (GetMetadata and GetMetadata(ADDON_NAME, "Version")) or "?"
-- Oyunda görünen ad sağlayıcıdan bağımsız (bugün Claude, ileride Codex ve API'ler).
-- İç adlar (ClaudeChat, ClaudeChatDB, posta kutuları) eski uyumluluk için değişmez.
local TITLE = "AI Sohbet"

local MAX_HISTORY = 200 -- sohbet başına saklanan satır
local MAX_QUESTS = 25
local CONTEXT_LINES = 12 -- uygulamaya giden son soru/cevap satırı
local CONTEXT_ANSWER_CHARS = 700
local ANSWER_TIMEOUT = 6 * 60 -- saniye; bundan sonra "cevap gelmedi" yazılır
local PENDING_TIMEOUT = 30 * 60 -- saniye; bundan eski bekleyen sorular unutulur
local WOWTR_FONT = "Interface\\AddOns\\WoWTR\\Assets\\Fonts\\frizquadrata_tr.ttf"
local ICON = "Interface\\Icons\\INV_Misc_Note_01"
local DEFAULT_BUTTON_ANGLE = 200 -- derece; minimap'in sol altı
local FONT_SIZES = { 11, 12, 13, 14, 16, 18, 20, 22 }
local SIDEBAR_W = 180 -- sohbet listesi genişliği
local ROW_H = 40 -- listedeki bir sohbet satırı
local DEFAULT_W, DEFAULT_H, MIN_W, MIN_H = 660, 420, 400, 260

local TEXT_READY = "Hazır. Sorunu yaz, Enter'a bas."
local TEXT_SENT = "Gönderildi. Claude düşünüyor..."
local TEXT_COPY = "Görünmez gönderim kurulu değil: şimdi Ctrl+C'ye bas, cevap kendiliğinden gelir."

local APP_TEXT = {
  ready = { "Uygulama hazır", 0.45, 0.9, 0.45 },
  checking = { "Uygulama kontrol ediliyor...", 0.65, 0.65, 0.65 },
  closed = { "Uygulama kapalı: bilgisayarda WoW AI Bridge'i aç", 1, 0.4, 0.4 },
  stuck = { "Uygulama yanıt vermiyor", 1, 0.6, 0.2 },
  ["need-login"] = { "Uygulamada Claude girişi gerekli", 1, 0.6, 0.2 },
  problem = { "Uygulamada sorun var: penceresine bak", 1, 0.6, 0.2 },
  restart = { "Oyunu yeniden başlat (addon yeni kuruldu)", 1, 0.6, 0.2 },
  nosound = { "Oyun sesi kapalı: cevaplar geç gelir", 0.8, 0.8, 0.4 },
  unknown = { "", 0.65, 0.65, 0.65 },
}

local COLORS = {
  you = { 0.55, 0.80, 1.00 },
  claude = { 1.00, 0.72, 0.55 },
  err = { 1.00, 0.40, 0.40 },
  sys = { 0.65, 0.65, 0.65 },
}
local PREFIX = { you = "Sen: ", claude = "Claude: ", err = "Hata: ", sys = "" }
local LINK_COLOR = "|cff6fb6ff"

-- "Hazır sorular" menüsünün varsayılanları; oyuncu kendi sorularını ekleyebilir.
local QUICK_QUESTIONS = {
  { "Sıradaki işim ne?", "Görev defterime, seviyeme ve bulunduğum yere bakarak şimdi ne yapmamı önerirsin? Sırayla yaz." },
  { "Nerede kasılır?", "Bu seviyede ve bulunduğum yere yakın, deneyim kasmak için en iyi yer ve görevler hangileri?" },
  { "Görevlerimi sırala", "Görev defterimdeki görevleri en verimli bitirme sırasına koy: hangileri aynı bölgede, hangileri benim için zor ya da gruplu?" },
  { "Ekipmanım nasıl?", "Ekipmanıma bak: en zayıf parçalarım hangileri ve bu seviyede yakınlarda nereden daha iyisini bulurum?" },
  { "Yeteneklerim", "Sınıfıma ve seviyeme göre yetenek puanlarımı nasıl dağıtmalıyım, hangi büyüleri/yetenekleri öğrenmeliyim?" },
  -- "[Çanta]" yazan soruyla çantadaki bütün eşyalar gider.
  { "Çantamda ne satayım?", "[Çanta] Çantamdaki eşyalara bak: hangilerini satmalıyım ya da atmalıyım, hangilerini tutmalıyım (görev, meslek, işe yarar eşyalar)? Kısa liste ver." },
  { "Çantamda giyilecek var mı?", "[Çanta] Çantamda sınıfıma ve seviyeme göre şu an giydiğimden daha iyi bir eşya var mı? Varsa hangisini hangi yuvaya giymeliyim?" },
  -- "Rehber:" ile başlayan soru ekranın kenarında adım listesi açar.
  { "Rehber: 1 saatlik plan", "Rehber: önümüzdeki bir saat için görev defterime, seviyeme ve konumuma göre adım adım plan çıkar." },
}

local DB
local frame, messages, input, status, appLabel
local settingsButton, chatsButton
local side, main, list, titleButton, chatTitle, renameBox
local toolbar, questButton, quickButton, menu
local minimapButton, memButton
-- Sonradan eklenen özellikler kendi tablolarında: Lua 5.1'de dosya düzeyinde en fazla
-- 200 yerel olabilir, her özellik tek bir yerel harcar.
local Shot = {} -- ekran görüntüsü
local Side = { handlers = {} } -- sohbete yazılmayan istekler (çeviri, ölüm analizi...)
local Tr = { lines = {}, order = {}, results = {}, counter = 0 } -- sohbet çevirisi
local Guide = {} -- rehber modu: adım listesi
local Remind = {} -- hatırlatıcılar
local Death = {} -- ölüm analizi
-- Sonraki özellikler: sınama, kaldığın yer, makro, banka/karakterler, zindan kartı,
-- bildirim, kopyala (Feat.containers bağlam bloğunda tanımlanır).
local Feat = {}

-- Dil: arayüz ve cevaplar Türkçe ya da İngilizce (DB.lang: nil = otomatik, "tr", "en").
-- Yazıların anahtarı Türkçesi: L"..." İngilizcede Locale_en.lua'daki karşılığını verir
-- (yoksa Türkçesini). Dosya düzeyindeki tablolar ayarlar okunmadan kurulur; onları
-- Feat.localize oyun açılınca bir kez çevirir. Claude'a giden oyun bağlamı da seçili
-- dilde gider (görev, eşya, bölge adları oyunun kendi dilinde kalır).
local L
do
  local EN = ns.EN or {}
  local current
  local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  -- Otomatik: oyun Türkçeyse ya da WoWTR (Türkçe yama) yüklüyse Türkçe, değilse İngilizce.
  function Feat.autoLang()
    if (GetLocale and GetLocale() == "trTR") or (isLoaded and isLoaded("WoWTR")) then
      return "tr"
    end
    return "en"
  end
  function Feat.lang()
    if not current then
      local want = ClaudeChatDB and ClaudeChatDB.lang
      current = (want == "tr" or want == "en") and want or Feat.autoLang()
    end
    return current
  end
  function Feat.resetLang()
    current = nil
  end
  function L(text)
    if current ~= "tr" and Feat.lang() == "en" then
      return EN[text] or text
    end
    return text
  end
end -- dil

local rows = {}
local state = "idle" -- idle | copy | waiting

local chatFont = CreateFont("ClaudeChatFont")
local smallFont = CreateFont("ClaudeChatSmallFont")
local titleFont = CreateFont("ClaudeChatTitleFont")
local buttonFont = CreateFont("ClaudeChatButtonFont")
local buttonFontHighlight = CreateFont("ClaudeChatButtonFontHighlight")

-- Birbirini çağıran fonksiyonlar için ön bildirimler.
local toggle, showChat, renderSession, refreshList, placeMinimapButton, setStatus, readyStatus

---------------------------------------------------------------------------
-- Yardımcılar
---------------------------------------------------------------------------

local function safe(fn, ...)
  local ok, a, b, c = pcall(fn, ...)
  if ok then
    return a, b, c
  end
end

-- WoW kaçış kodlarını temizler, tek satıra indirir.
local function clean(text)
  text = tostring(text or "")
  text = text:gsub("|c%x%x%x%x%x%x%x%x", "")
  text = text:gsub("|r", "")
  text = text:gsub("|H.-|h(.-)|h", "%1")
  text = text:gsub("|T.-|t", "")
  text = text:gsub("|", "/")
  text = text:gsub("[\r\n]+", " ")
  return strtrim(text)
end

-- UTF-8 harfleri bölmeden en fazla maxChars harf bırakır.
local function utf8sub(text, maxChars)
  local count, i, len = 0, 1, #text
  while i <= len do
    count = count + 1
    if count > maxChars then
      return text:sub(1, i - 1) .. "..."
    end
    local c = text:byte(i)
    if c >= 240 then
      i = i + 4
    elseif c >= 224 then
      i = i + 3
    elseif c >= 192 then
      i = i + 2
    else
      i = i + 1
    end
  end
  return text
end

local function addonInstalled(name)
  local getInfo = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo
  if not getInfo then
    return false
  end
  local ok, found, _, _, _, reason = pcall(getInfo, name)
  return ok and found ~= nil and reason ~= "MISSING"
end

-- WoW'un varsayılan fontunda ğ, ş, ı gibi harfler yok. Sıra: uygulamanın kurulumda
-- WoWTR'den addon'umuza kopyaladığı Türkçe font (WoWTR kapatılsa da kalır; lisanslı
-- olduğu için addon'la dağıtılmaz), WoWTR'nin kendi kopyası, addon'la gelen Noto Sans
-- (açık lisans, OFL), en son oyunun sohbet fontu.
local function setupFont()
  local basePath, _, baseFlags = ChatFontNormal:GetFont()
  local paths = { "Interface\\AddOns\\ClaudeChat\\Fonts\\frizquadrata_tr.ttf" }
  if addonInstalled("WoWTR") then
    paths[#paths + 1] = WOWTR_FONT
  end
  paths[#paths + 1] = "Interface\\AddOns\\ClaudeChat\\Fonts\\NotoSans-Regular.ttf"
  paths[#paths + 1] = basePath
  local function apply(fontObject, size)
    for _, path in ipairs(paths) do
      if fontObject:SetFont(path, size, baseFlags or "") ~= false and fontObject:GetFont() then
        return
      end
    end
  end
  apply(chatFont, DB.fontSize)
  apply(smallFont, math.max(9, DB.fontSize - 2))
  smallFont:SetTextColor(0.6, 0.6, 0.6)
  apply(titleFont, DB.fontSize + 2)
  titleFont:SetTextColor(1, 0.82, 0)
  apply(buttonFont, 12)
  buttonFont:SetTextColor(1, 0.82, 0)
  apply(buttonFontHighlight, 12)
  buttonFontHighlight:SetTextColor(1, 1, 1)
end

-- Mesaj alanı (ScrollingMessageFrame) font nesnesi değişince yazılmış
-- satırları yeniden çizmiyor. Her boyut için ayrı bir font nesnesi verip
-- sohbeti baştan çizeriz; büyük yazıda başlık ve yazma kutusu da büyür.
local messageFonts = {}

local function messageFont(size)
  local f = messageFonts[size]
  if not f then
    f = CreateFont("ClaudeChatMessageFont" .. size)
    messageFonts[size] = f
  end
  local path, _, flags = chatFont:GetFont()
  f:SetFont(path, size, flags or "")
  return f
end

local function applyFontLayout()
  if not messages then
    return
  end
  local size = DB.fontSize
  titleButton:SetHeight(math.max(24, size + 10))
  renameBox:SetHeight(math.max(20, size + 8))
  input:SetHeight(math.max(20, size + 8))
  Feat.statusHeight()
  messages:SetFontObject(messageFont(size))
  messages:SetJustifyH("LEFT")
  renderSession()
end

-- Düz görünüm: tek renk zemin, 1 piksellik kenar. Oyunun hazır düğme ve çerçeve
-- şablonları sürümden sürüme değişiyor; düz doku (WHITE8X8) her sürümde aynı.
local WHITE = "Interface\\Buttons\\WHITE8X8"

-- Üstüne gelince turuncuya çalar; LockHighlight "açık" durumunu (Hafıza açık,
-- Sohbetler açık) aynı renkle sabit gösterir.
local function makeButton(parent, text, width, onClick)
  local b = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  b:SetSize(width, 20)
  if b.SetBackdrop then
    b:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    b:SetBackdropColor(0.14, 0.14, 0.16, 0.95)
    b:SetBackdropBorderColor(0.3, 0.3, 0.34, 1)
  end
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetPoint("TOPLEFT", 1, -1)
  hl:SetPoint("BOTTOMRIGHT", -1, 1)
  hl:SetColorTexture(0.85, 0.47, 0.34, 0.25)
  local pushed = b:CreateTexture(nil, "ARTWORK")
  pushed:SetPoint("TOPLEFT", 1, -1)
  pushed:SetPoint("BOTTOMRIGHT", -1, 1)
  pushed:SetColorTexture(0, 0, 0, 0.35)
  b:SetPushedTexture(pushed)
  local label = b:CreateFontString(nil, "OVERLAY")
  label:SetPoint("CENTER")
  b:SetFontString(label)
  b:SetNormalFontObject(buttonFont)
  b:SetHighlightFontObject(buttonFontHighlight)
  b:SetPushedTextOffset(0, -1)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

local function makeBackdrop(f, alpha)
  if f.SetBackdrop then
    f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    f:SetBackdropColor(0.06, 0.06, 0.07, alpha)
    f:SetBackdropBorderColor(0.85, 0.47, 0.34, 0.7)
  end
end

---------------------------------------------------------------------------
-- Oyun bağlamı: Claude'un "nerede, ne yapıyorum" sorularını cevaplayabilmesi için
--
-- Bölüm bir do...end bloğu: iç yardımcılar blok bitince kapsamdan çıkar. Lua 5.1
-- bir dosyada aynı anda en fazla 200 yerel ada izin veriyor. Dışarıda kullanılanlar:
---------------------------------------------------------------------------

local plain, questLog, charKey, journal, buildContext

do

local function mapPosition()
  local mapID = C_Map.GetBestMapForUnit("player")
  if not mapID then
    return
  end
  local info = C_Map.GetMapInfo(mapID)
  local pos = C_Map.GetPlayerMapPosition(mapID, "player")
  local x, y
  if pos then
    x, y = pos:GetXY()
  end
  return info and info.name, x, y
end

function questLog()
  local quests = {}
  if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
    local count = C_QuestLog.GetNumQuestLogEntries() or 0
    for i = 1, count do
      local info = C_QuestLog.GetInfo(i)
      if info and not info.isHeader and not info.isHidden then
        local objectives = {}
        local list = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(info.questID)
        for _, o in ipairs(list or {}) do
          if o.text and o.text ~= "" then
            objectives[#objectives + 1] = o.text .. (o.finished and " (tamam)" or "")
          end
        end
        quests[#quests + 1] = {
          title = info.title,
          level = info.level,
          id = info.questID,
          done = C_QuestLog.IsComplete and C_QuestLog.IsComplete(info.questID) or false,
          objectives = objectives,
        }
      end
    end
  elseif GetNumQuestLogEntries and GetQuestLogTitle then
    local count = GetNumQuestLogEntries() or 0
    for i = 1, count do
      local title, level, _, isHeader, _, isComplete, _, questID = GetQuestLogTitle(i)
      if title and not isHeader then
        local objectives = {}
        for j = 1, ((GetNumQuestLeaderBoards and GetNumQuestLeaderBoards(i)) or 0) do
          local text, _, finished = GetQuestLogLeaderBoard(j, i)
          if text and text ~= "" then
            objectives[#objectives + 1] = text .. (finished and L" (tamam)" or "")
          end
        end
        quests[#quests + 1] = {
          title = title,
          level = level,
          id = questID,
          done = isComplete == 1 or isComplete == true,
          objectives = objectives,
        }
      end
    end
  end
  return quests
end

local function locationText()
  local zone = GetRealZoneText() or ""
  local subZone = GetSubZoneText() or ""
  local where = zone
  if subZone ~= "" and subZone ~= zone then
    where = where .. " > " .. subZone
  end
  local mapName, x, y = safe(mapPosition)
  if mapName and mapName ~= zone then
    where = where .. L" (harita: " .. mapName .. ")"
  end
  if x and y and (x > 0 or y > 0) then
    where = where .. string.format(L", koordinat %.1f %.1f", x * 100, y * 100)
  end
  local inInstance, instanceType = IsInInstance()
  if inInstance then
    where = where .. " [instance: " .. tostring(instanceType) .. "]"
  end
  return L"Konum: " .. where
end

local function characterText()
  return string.format(
    L"Karakter: seviye %s %s %s, %s",
    UnitLevel("player") or "?",
    UnitRace("player") or "?",
    UnitClass("player") or "?",
    UnitFactionGroup("player") or "?"
  )
end

local function targetText()
  if not UnitExists("target") then
    return nil
  end
  local level = UnitLevel("target")
  local kind
  if UnitIsPlayer("target") then
    kind = L"oyuncu"
  elseif UnitIsFriend("player", "target") then
    kind = L"dost NPC"
  else
    kind = L"düşman/nötr NPC"
  end
  return string.format(
    L"Hedef: %s (seviye %s, %s)",
    UnitName("target") or "?",
    (level and level > 0) and level or "??",
    kind
  )
end

local function questText()
  local quests = questLog()
  if #quests == 0 then
    return L"Görev defteri: boş"
  end
  local list = {}
  for i = 1, math.min(#quests, MAX_QUESTS) do
    local q = quests[i]
    local line = string.format("[%s] %s", q.level or "?", q.title)
    if q.id then
      line = line .. " (id " .. q.id .. ")"
    end
    if q.done then
      line = line .. L" - teslime hazır"
    end
    if #q.objectives > 0 then
      line = line .. ": " .. table.concat(q.objectives, ", ")
    end
    list[#list + 1] = line
  end
  return L"Görev defteri: " .. table.concat(list, " ; ")
end

-- Gizli değer (Midnight) ya da boşsa nil.
function plain(v)
  if v == nil or (issecretvalue and issecretvalue(v)) then
    return nil
  end
  return v
end

local GetItemInfoAny = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local SLOT_NAMES = {
  [1] = "Kafa", [2] = "Boyun", [3] = "Omuz", [5] = "Göğüs", [6] = "Bel", [7] = "Bacak",
  [8] = "Ayak", [9] = "Bilek", [10] = "Eldiven", [11] = "Yüzük 1", [12] = "Yüzük 2",
  [13] = "Tılsım 1", [14] = "Tılsım 2", [15] = "Pelerin", [16] = "Ana el", [17] = "Yan el",
  [18] = "Uzak", [19] = "Tabard",
}

-- Eşyanın giyildiği yer(ler): kıyaslama için oyuncunun o yuvadaki eşyası da gider.
local INV_SLOTS = {
  INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CHEST = { 5 },
  INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 },
  INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 },
  INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16, 17 }, INVTYPE_2HWEAPON = { 16 },
  INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 },
  INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 },
  INVTYPE_THROWN = { 18 }, INVTYPE_RELIC = { 18 },
}

local function xpText()
  local max = UnitXPMax("player")
  if not max or max == 0 then
    return nil
  end
  local cur = UnitXP("player") or 0
  local text = string.format(L"Deneyim: %d/%d (yüzde %d)", cur, max, math.floor(cur * 100 / max))
  local rested = GetXPExhaustion and GetXPExhaustion()
  if rested and rested > 0 then
    text = text .. L", dinlenmiş bonus " .. rested
  end
  return text
end

local function moneyText()
  local c = GetMoney and GetMoney()
  if not c then
    return nil
  end
  return string.format(L"Para: %d altın %d gümüş %d bakır", math.floor(c / 10000), math.floor(c / 100) % 100, c % 100)
end

local function bagText()
  local getFree = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
  local getSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  if not getFree or not getSlots then
    return nil
  end
  local free, total = 0, 0
  for bag = 0, 4 do
    free = free + (getFree(bag) or 0)
    total = total + (getSlots(bag) or 0)
  end
  return string.format(L"Çanta: %d/%d yer boş", free, total)
end

local function talentText()
  local parts = {}
  if GetSpecialization and GetSpecializationInfo then
    local spec = GetSpecialization()
    local _, name = spec and GetSpecializationInfo(spec)
    if name then
      parts[#parts + 1] = L"uzmanlık " .. name
    end
  end
  if GetNumTalentTabs and GetTalentTabInfo then
    local trees = {}
    for t = 1, GetNumTalentTabs() or 0 do
      -- Classic: ad, simge, puan. Sonraki sürümler: id, ad, açıklama, simge, puan.
      local r = { GetTalentTabInfo(t) }
      local name, points
      if type(r[1]) == "string" then
        name, points = r[1], r[3]
      else
        name, points = r[2], r[5]
      end
      if type(name) == "string" then
        trees[#trees + 1] = name .. " " .. tostring(points or 0)
      end
    end
    if #trees > 0 then
      parts[#parts + 1] = L"ağaçlar " .. table.concat(trees, " / ")
    end
  end
  if UnitCharacterPoints then
    local unspent = UnitCharacterPoints("player")
    if type(unspent) == "number" and unspent > 0 then
      parts[#parts + 1] = unspent .. L" harcanmamış puan"
    end
  end
  if #parts == 0 then
    return nil
  end
  return L"Yetenekler: " .. table.concat(parts, ", ")
end

local function skillText()
  local list = {}
  if GetProfessions and GetProfessionInfo then
    local profs = { GetProfessions() }
    for i = 1, select("#", GetProfessions()) do
      if profs[i] then
        local name, _, rank, max = GetProfessionInfo(profs[i])
        if name then
          list[#list + 1] = string.format("%s %s/%s", name, rank or "?", max or "?")
        end
      end
    end
  elseif GetNumSkillLines and GetSkillLineInfo then
    for i = 1, GetNumSkillLines() or 0 do
      local name, isHeader, _, rank, _, _, max = GetSkillLineInfo(i)
      if name and not isHeader and #list < 30 then
        list[#list + 1] = string.format("%s %s/%s", name, rank or "?", max or "?")
      end
    end
  end
  if #list == 0 then
    return nil
  end
  return L"Beceriler: " .. table.concat(list, ", ")
end

-- Yetenek kitabı: öğrenilmiş, kullanılan (pasif olmayan) büyüler sekme sekme, her birinin en
-- yüksek rütbesiyle (Classic'te her rütbe ayrı girdidir, sonuncusu en yükseği). Öğrenilmemiş ve
-- açılır menü (flyout) girdileri, lonca ve öbür uzmanlık sekmeleri atlanır; pet'in yetenekleri
-- ayrı grup. Claude rehberde ve tuş diziliminde oyuncunun bildiği büyülere bakar.
-- Dönüş: bağlam satırı (yoksa nil), büyü sayısı.
function Feat.spellbook()
  local groups, order, count, max = {}, {}, 0, 120
  local function add(group, name, sub)
    if type(name) ~= "string" or name == "" then
      return
    end
    sub = type(sub) == "string" and strtrim(sub) or ""
    local low = sub:lower()
    if low:find("passive", 1, true) or low:find("pasif", 1, true) then
      return
    end
    group = (type(group) == "string" and group ~= "") and group or "?"
    local g = groups[group]
    if not g then
      g = { names = {}, sub = {} }
      groups[group] = g
      order[#order + 1] = group
    end
    if g.sub[name] == nil then
      if count >= max then
        return
      end
      count = count + 1
      g.names[#g.names + 1] = name
    end
    g.sub[name] = sub
  end
  local petName = type(PET) == "string" and PET or "Pet"
  if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines then
    local banks = Enum and Enum.SpellBookSpellBank or {}
    local spellType = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
    local function take(group, i, bank)
      local info = C_SpellBook.GetSpellBookItemInfo(i, bank)
      if info and not info.isPassive and (not spellType or info.itemType == spellType) then
        add(group, info.name, info.subName)
      end
    end
    for t = 1, C_SpellBook.GetNumSpellBookSkillLines() or 0 do
      local line = C_SpellBook.GetSpellBookSkillLineInfo(t)
      if line and not line.shouldHide and not line.isGuild and not (line.offSpecID and line.offSpecID ~= 0) then
        local first = line.itemIndexOffset or 0
        for i = first + 1, first + (line.numSpellBookItems or 0) do
          take(line.name, i, banks.Player or 0)
        end
      end
    end
    local pets = banks.Pet and C_SpellBook.HasPetSpells and C_SpellBook.HasPetSpells()
    for i = 1, tonumber(pets) or 0 do
      take(petName, i, banks.Pet)
    end
  elseif GetNumSpellTabs and GetSpellTabInfo then
    local nameOf = GetSpellBookItemName or GetSpellName
    local function take(group, i, book)
      local kind = GetSpellBookItemInfo and GetSpellBookItemInfo(i, book)
      if nameOf and kind ~= "FUTURESPELL" and kind ~= "FLYOUT" and not (IsPassiveSpell and safe(IsPassiveSpell, i, book)) then
        add(group, nameOf(i, book))
      end
    end
    for t = 1, GetNumSpellTabs() or 0 do
      local name, _, offset, slots, isGuild, offSpec = GetSpellTabInfo(t)
      if not isGuild and not (offSpec and offSpec ~= 0) then
        for i = (offset or 0) + 1, (offset or 0) + (slots or 0) do
          take(name, i, "spell")
        end
      end
    end
    local pets = HasPetSpells and HasPetSpells()
    for i = 1, tonumber(pets) or 0 do
      take(petName, i, "pet")
    end
  end
  local parts = {}
  for _, group in ipairs(order) do
    local g, list = groups[group], {}
    for _, name in ipairs(g.names) do
      local sub = g.sub[name]
      list[#list + 1] = sub ~= "" and (name .. " (" .. sub .. ")") or name
    end
    parts[#parts + 1] = group .. ": " .. table.concat(list, ", ")
  end
  if #parts == 0 then
    return nil, 0
  end
  return L"Yetenek kitabı (bildiği büyüler, en yüksek rütbe): " .. table.concat(parts, "; "), count
end

local function gearText()
  local list = {}
  for slot = 1, 18 do
    local label = SLOT_NAMES[slot] and L(SLOT_NAMES[slot])
    if label then
      local link = GetInventoryItemLink("player", slot)
      if link then
        local name, _, _, ilvl = GetItemInfoAny(link)
        name = name or link:match("%[(.-)%]")
        if name then
          list[#list + 1] = label .. ": " .. name .. (ilvl and (" (ilvl " .. ilvl .. ")") or "")
        end
      else
        list[#list + 1] = label .. L": boş"
      end
    end
  end
  return L"Ekipman: " .. table.concat(list, "; ")
end

local function groupText()
  if not (IsInGroup and IsInGroup()) then
    return nil
  end
  local count = GetNumGroupMembers and GetNumGroupMembers() or 0
  if IsInRaid and IsInRaid() then
    return string.format(L"Grup: raid, %d kişi", count)
  end
  local members = {}
  for i = 1, 4 do
    local unit = "party" .. i
    if UnitExists(unit) then
      members[#members + 1] = string.format(L"seviye %s %s", UnitLevel(unit) or "?", UnitClass(unit) or "?")
    end
  end
  return string.format(L"Grup: %d kişi (%s)", count, table.concat(members, ", "))
end

-- NPC'nin sunduğu görev penceresi açıksa ("bu görevi alayım mı?").
local function questDialogText()
  if not (QuestFrame and QuestFrame:IsShown()) then
    return nil
  end
  local title = plain(GetTitleText and GetTitleText())
  if not title or title == "" then
    return nil
  end
  local text = L"Açık görev penceresi (NPC'nin sunduğu görev): " .. title
  local body = plain(GetQuestText and GetQuestText())
  if body and body ~= "" then
    text = text .. " - " .. utf8sub(clean(body), 600)
  end
  local objective = plain(GetObjectiveText and GetObjectiveText())
  if objective and objective ~= "" then
    text = text .. L" Hedef: " .. clean(objective)
  end
  return text
end

-- Görev defterindeki bir görevin uzun metni.
local function questDescription(questID)
  local desc, obj
  if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then
    local index = C_QuestLog.GetLogIndexForQuestID(questID)
    if index and GetQuestLogQuestText then
      desc, obj = GetQuestLogQuestText(index)
      if (not desc or desc == "") and C_QuestLog.SetSelectedQuest then
        local before = C_QuestLog.GetSelectedQuest and C_QuestLog.GetSelectedQuest()
        C_QuestLog.SetSelectedQuest(questID)
        desc, obj = GetQuestLogQuestText()
        if before and before ~= 0 then
          C_QuestLog.SetSelectedQuest(before)
        end
      end
    end
  elseif GetQuestLogIndexByID and SelectQuestLogEntry and GetQuestLogQuestText then
    local index = GetQuestLogIndexByID(questID)
    if index and index > 0 then
      local before = GetQuestLogSelection and GetQuestLogSelection()
      SelectQuestLogEntry(index)
      desc, obj = GetQuestLogQuestText()
      if before and before > 0 then
        SelectQuestLogEntry(before)
      end
    end
  end
  return plain(desc), plain(obj)
end

-- Eşya ipucunun satırları. kind "link": a = eşya linki; kind "inv": a = birim, b = yuva.
local scanTip
local function tooltipLines(kind, a, b)
  local lines = {}
  local function add(l, r)
    l, r = plain(l), plain(r)
    if type(l) == "string" and l ~= "" and #lines < 14 then
      lines[#lines + 1] = clean(l .. ((type(r) == "string" and r ~= "") and ("  " .. r) or ""))
    end
  end
  local data
  if C_TooltipInfo then
    if kind == "link" and C_TooltipInfo.GetHyperlink then
      data = C_TooltipInfo.GetHyperlink(a)
    elseif kind == "inv" and C_TooltipInfo.GetInventoryItem then
      data = C_TooltipInfo.GetInventoryItem(a, b)
    end
  end
  if data and data.lines then
    for _, line in ipairs(data.lines) do
      add(line.leftText, line.rightText)
    end
    return lines
  end
  if not scanTip then
    scanTip = CreateFrame("GameTooltip", "ClaudeChatScanTip", nil, "GameTooltipTemplate")
  end
  scanTip:SetOwner(UIParent, "ANCHOR_NONE")
  scanTip:ClearLines()
  if kind == "link" then
    scanTip:SetHyperlink(a)
  else
    scanTip:SetInventoryItem(a, b)
  end
  for i = 1, scanTip:NumLines() do
    local left, right = _G["ClaudeChatScanTipTextLeft" .. i], _G["ClaudeChatScanTipTextRight" .. i]
    add(left and left:GetText(), right and right:IsShown() and right:GetText())
  end
  scanTip:Hide()
  return lines
end

local function itemText(itemString)
  local name, _, _, _, _, _, _, _, equipLoc = GetItemInfoAny(itemString)
  local lines = safe(tooltipLines, "link", itemString) or {}
  local text = L"EKLENEN EŞYA: " .. (name or itemString)
  if #lines > 0 then
    text = text .. " | " .. table.concat(lines, " / ")
  end
  for _, slot in ipairs((equipLoc and INV_SLOTS[equipLoc]) or {}) do
    local label = SLOT_NAMES[slot] and L(SLOT_NAMES[slot]) or tostring(slot)
    if GetInventoryItemLink("player", slot) then
      local current = safe(tooltipLines, "inv", "player", slot) or {}
      text = text .. string.format(L" >> ŞU AN GİYİLİ (%s): ", label) .. table.concat(current, " / ")
    else
      text = text .. string.format(L" >> ŞU AN GİYİLİ (%s): boş", label)
    end
  end
  return text
end

-- Çantanın tamamı ("[Çanta]" yazan soruda): aynı eşyalar birleşir, her biri için
-- kalite, yuva/tür, eşya seviyesi, gereken seviye, görev eşyası mı, satış fiyatı.
local QUALITY_NAMES = { [0] = "gri/çöp", "beyaz", "yeşil", "mavi", "mor", "turuncu (efsanevi)", "artefakt", "yadigâr" }
local MAX_BAG_LINES = 120

local function coins(c)
  c = tonumber(c) or 0
  if c <= 0 then
    return nil
  end
  local parts = {}
  local g, s, b = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local en = Feat.lang() == "en" -- altın/gümüş/bakır: a g b; İngilizcede gold/silver/copper: g s c
  if g > 0 then
    parts[#parts + 1] = g .. (en and "g" or "a")
  end
  if s > 0 then
    parts[#parts + 1] = s .. (en and "s" or "g")
  end
  if b > 0 then
    parts[#parts + 1] = b .. (en and "c" or "b")
  end
  return table.concat(parts, " ")
end

-- Bir çanta yuvası: link, adet, kalite, eşya id (yeni ve eski API).
local function bagSlot(bag, slot)
  if C_Container and C_Container.GetContainerItemInfo then
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if info then
      return info.hyperlink, info.stackCount, info.quality, info.itemID
    end
    return nil
  end
  if GetContainerItemInfo then
    local _, count, _, quality, _, _, link, _, _, itemID = GetContainerItemInfo(bag, slot)
    return link, count, quality, itemID
  end
end

-- Verilen çanta kimliklerindeki eşyalar (aynıları birleşik). compact: yalnız "ad xN".
-- Dönüş: satırlar, eşya çeşidi sayısı.
function Feat.containers(bagIDs, compact)
  local getSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  if not getSlots then
    return {}, 0
  end
  local items, order = {}, {}
  for _, bag in ipairs(bagIDs) do
    for slot = 1, (getSlots(bag) or 0) do
      local link, count, quality, itemID = bagSlot(bag, slot)
      if link then
        local key = itemID or link
        if items[key] then
          items[key].count = items[key].count + (count or 1)
        else
          items[key] = { link = link, count = count or 1, quality = quality }
          order[#order + 1] = items[key]
        end
      end
    end
  end
  local lines = {}
  for i = 1, math.min(#order, MAX_BAG_LINES) do
    local it = order[i]
    local name, _, quality, ilvl, reqLevel, _, subType, _, equipLoc, _, sellPrice, classID = GetItemInfoAny(it.link)
    if compact then
      lines[#lines + 1] = (name or it.link:match("%[(.-)%]") or "?") .. (it.count > 1 and (" x" .. it.count) or "")
    else
      local bits = {}
      local q = quality or it.quality
      if q and QUALITY_NAMES[q] then
        bits[#bits + 1] = L(QUALITY_NAMES[q])
      end
      if equipLoc and equipLoc ~= "" and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE" then
        local slots = INV_SLOTS[equipLoc]
        local where = (slots and SLOT_NAMES[slots[1]] and L(SLOT_NAMES[slots[1]])) or plain(_G[equipLoc]) or equipLoc
        bits[#bits + 1] = where .. ((subType and subType ~= "") and (" " .. subType) or "") .. (ilvl and (", ilvl " .. ilvl) or "")
      end
      if reqLevel and reqLevel > 1 then
        bits[#bits + 1] = L"gereken seviye " .. reqLevel
      end
      if classID == 12 then
        bits[#bits + 1] = L"görev eşyası"
      end
      local price = coins(sellPrice)
      if price then
        bits[#bits + 1] = L"satış " .. price
      elseif sellPrice == 0 then
        bits[#bits + 1] = L"satılamaz"
      end
      lines[#lines + 1] = "- " .. (name or it.link:match("%[(.-)%]") or "?") .. (it.count > 1 and (" x" .. it.count) or "")
        .. (#bits > 0 and (" (" .. table.concat(bits, ", ") .. ")") or "")
    end
  end
  if #order > MAX_BAG_LINES then
    lines[#lines + 1] = string.format(L"... ve %d çeşit eşya daha", #order - MAX_BAG_LINES)
  end
  return lines, #order
end

-- Sırt çantaları: 0 (sırt) ve takılı çantalar.
function Feat.bagIDs()
  local ids = {}
  for bag = 0, (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do
    ids[#ids + 1] = bag
  end
  return ids
end

local function fullBagText()
  local lines, kinds = Feat.containers(Feat.bagIDs())
  if kinds == 0 then
    return L"ÇANTA (tamamı): boş"
  end
  return string.format(L"ÇANTA (tamamı, %d çeşit eşya; %s; satış fiyatı tanesi için, a = altın, g = gümüş, b = bakır):\n%s",
    kinds, ((bagText() or ""):gsub("^[^:]+: ", "")), table.concat(lines, "\n"))
end

-- Banka kapları: karakterin bankası ve (varsa) hesabın ortak bankası ayrı.
function Feat.bankIDs()
  local own, shared, seen = {}, {}, {}
  local function put(list, id)
    if type(id) == "number" and not seen[id] then
      seen[id] = true
      list[#list + 1] = id
    end
  end
  if Enum and type(Enum.BagIndex) == "table" then
    for name, id in pairs(Enum.BagIndex) do
      local l = tostring(name):lower()
      if l == "bank" or l == "reagentbank" or l:match("^bankbag_%d+$") or l:match("^characterbanktab_%d+$") then
        put(own, id)
      elseif l:match("^accountbanktab_%d+$") then
        put(shared, id)
      end
    end
  end
  if #own == 0 then -- eski API: -1 ana banka, sırt çantalarından sonrakiler banka çantaları
    put(own, BANK_CONTAINER or -1)
    local first = (NUM_BAG_SLOTS or 4) + 1
    for id = first, first + (NUM_BANKBAGSLOTS or 6) - 1 do
      put(own, id)
    end
  end
  table.sort(own)
  table.sort(shared)
  return own, shared
end

function Feat.slotCount(ids)
  local getSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  local n = 0
  for _, id in ipairs(ids) do
    n = n + ((getSlots and getSlots(id)) or 0)
  end
  return n
end

-- Karakter başına kayıt: DB.inv["Ad-Realm"] = { bags, bank, seviye, sınıf, para... }.
-- Banka yalnız açıkken okunabilir; kapalıyken son görülen hâli kullanılır.
function Feat.inv()
  DB.inv = DB.inv or {}
  local key = charKey()
  DB.inv[key] = DB.inv[key] or {}
  return DB.inv[key]
end

function Feat.saveBags()
  local inv = Feat.inv()
  inv.bags = (Feat.containers(Feat.bagIDs(), true))
  inv.at = time()
  inv.level = UnitLevel("player")
  inv.class = plain(UnitClass("player"))
  inv.money = GetMoney and GetMoney() or nil
  inv.zone = plain(GetRealZoneText())
end

function Feat.saveBank()
  if not Feat.bankOpen then
    return
  end
  local own, shared = Feat.bankIDs()
  if Feat.slotCount(own) > 0 then
    local inv = Feat.inv()
    inv.bank, inv.bankAt = (Feat.containers(own, true)), time()
  end
  if #shared > 0 and Feat.slotCount(shared) > 0 then
    DB.warband = { lines = (Feat.containers(shared, true)), at = time() }
  end
end

function Feat.bankText()
  local own, shared = Feat.bankIDs()
  local out = {}
  local inv = (DB.inv or {})[charKey()]
  if Feat.bankOpen then
    local lines, kinds = Feat.containers(own)
    out[#out + 1] = kinds == 0 and L"BANKA (şu an bankada): boş"
      or string.format(L"BANKA (şu an bankada, %d çeşit eşya; satış fiyatı tanesi için):\n%s", kinds, table.concat(lines, "\n"))
  elseif inv and inv.bank then
    out[#out + 1] = string.format(L"BANKA (son görülme %s; oyuncu bankayı açınca güncellenir):\n%s",
      date("%d.%m.%Y %H:%M", inv.bankAt or 0), #inv.bank > 0 and table.concat(inv.bank, "\n") or L"boş")
  else
    out[#out + 1] = L"BANKA: henüz görülmedi (oyuncu bankayı bir kez açınca addon kaydeder)."
  end
  if Feat.bankOpen and #shared > 0 and Feat.slotCount(shared) > 0 then
    local lines = Feat.containers(shared, true)
    out[#out + 1] = L"HESAP BANKASI (bütün karakterler ortak, şu an açık): " .. (#lines > 0 and table.concat(lines, ", ") or L"boş")
  elseif DB.warband and DB.warband.lines then
    out[#out + 1] = string.format(L"HESAP BANKASI (bütün karakterler ortak, son görülme %s): ", date("%d.%m.%Y", DB.warband.at or 0))
      .. (#DB.warband.lines > 0 and table.concat(DB.warband.lines, ", ") or L"boş")
  end
  return table.concat(out, "\n")
end

-- Bütün karakterlerin son görülen hâli (seviye, para, çanta ve banka kısaca).
function Feat.altsText()
  safe(Feat.saveBags) -- şu anki karakter taze olsun
  local me, all, keys = charKey(), DB.inv or {}, {}
  for key in pairs(all) do
    keys[#keys + 1] = key
  end
  table.sort(keys, function(a, b)
    return (all[a].at or 0) > (all[b].at or 0)
  end)
  local out = { L"KARAKTERLERİM (addon'un her karakterde son gördüğü; eşyalar kısaca, a = altın):" }
  local budget = 500 -- satır sınırı: soru çok uzamasın
  for _, key in ipairs(keys) do
    local inv = all[key]
    out[#out + 1] = string.format(L"== %s%s: seviye %s %s, para %s, son görülme %s%s", key, key == me and L" (şu anki karakter)" or "",
      tostring(inv.level or "?"), inv.class or "", coins(inv.money) or "0", inv.at and date("%d.%m.%Y", inv.at) or "?",
      inv.zone and (", " .. inv.zone) or "")
    for _, part in ipairs({ { L"Çanta", inv.bags }, { L"Banka", inv.bank, true } }) do
      local list = part[2]
      if list and #list > 0 and budget > 0 then
        local n = math.min(#list, budget, 80)
        out[#out + 1] = part[1] .. ": " .. table.concat(list, ", ", 1, n) .. (n < #list and (" ... (+" .. (#list - n) .. ")") or "")
        budget = budget - n
      elseif part[3] and not list then
        out[#out + 1] = L"Banka: henüz görülmedi"
      end
    end
  end
  if DB.warband and DB.warband.lines and #DB.warband.lines > 0 then
    out[#out + 1] = L"Hesap bankası (ortak): " .. table.concat(DB.warband.lines, ", ")
  end
  if #keys <= 1 then
    out[#out + 1] = L"(Başka karakter kaydı yok: addon her karakteri o karakterle oyuna girince kaydeder.)"
  end
  return table.concat(out, "\n")
end

-- Soruya eklenmiş görev ve eşyalar: Shift+tık linkleri ve "[Görev: ad]" yazıları.
local function attachedText(raw)
  local out, done = {}, {}
  local quests = questLog()
  local function addQuest(q)
    local key = q.id or q.title
    if done[key] then
      return
    end
    done[key] = true
    local line = string.format(L"EKLENEN GÖREV: [%s] %s", q.level or "?", q.title)
    if q.id then
      line = line .. " (id " .. q.id .. ")"
    end
    if q.done then
      line = line .. L" - teslime hazır"
    end
    if #q.objectives > 0 then
      line = line .. L" | Hedefler: " .. table.concat(q.objectives, ", ")
    end
    local desc, obj
    if q.id then
      desc, obj = safe(questDescription, q.id)
    end
    if obj and obj ~= "" then
      line = line .. L" | Görevin hedef metni: " .. clean(obj)
    end
    if desc and desc ~= "" then
      line = line .. L" | Görev metni: " .. utf8sub(clean(desc), 900)
    end
    out[#out + 1] = line
  end
  for id in raw:gmatch("|Hquest:(%d+)") do
    id = tonumber(id)
    local found
    for _, q in ipairs(quests) do
      if q.id == id then
        found = q
      end
    end
    if found then
      addQuest(found)
    elseif not done[id] then
      done[id] = true
      out[#out + 1] = string.format(L"EKLENEN GÖREV: id %d (görev defterinde değil)", id)
    end
  end
  raw = Feat.trTokens(raw)
  for title in raw:gmatch("%[Görev: (.-)%]") do
    for _, q in ipairs(quests) do
      if q.title == title then
        addQuest(q)
      end
    end
  end
  for itemString in raw:gmatch("|H(item:[%-%d:]+)|h") do
    if not done[itemString] then
      done[itemString] = true
      out[#out + 1] = itemText(itemString)
    end
  end
  if raw:find("[Çanta]", 1, true) then
    out[#out + 1] = safe(fullBagText) or L"ÇANTA: okunamadı"
    if DB.richContext == false then
      out[#out + 1] = safe(gearText) -- "giyebileceğim var mı?" için kıyas (ayrıntılı bilgi kapalıyken)
    end
  end
  if raw:find("[Banka]", 1, true) then
    out[#out + 1] = Feat.bankText and safe(Feat.bankText) or L"BANKA: okunamadı"
  end
  if raw:find("[Karakterlerim]", 1, true) then
    out[#out + 1] = Feat.altsText and safe(Feat.altsText) or L"KARAKTERLER: okunamadı"
  end
  return out
end

-- Son olaylar günlüğü (karakter başına): Claude "az önce ne yaptığını" bilsin.
local MAX_JOURNAL = 40
local JOURNAL_IN_CONTEXT = 12
local JOURNAL_MAX_AGE = 3 * 60 * 60

function charKey()
  return (UnitName("player") or "?") .. "-" .. ((GetRealmName and GetRealmName()) or "?")
end

function journal(text)
  DB.journal = DB.journal or {}
  local list = DB.journal
  list[#list + 1] = { t = time(), c = charKey(), e = text }
  while #list > MAX_JOURNAL do
    table.remove(list, 1)
  end
end

local function journalText()
  local now, key, lines = time(), charKey(), {}
  local list = DB.journal or {}
  for i = #list, 1, -1 do
    local j = list[i]
    if j.c == key and now - (j.t or 0) <= JOURNAL_MAX_AGE then
      table.insert(lines, 1, date("%H:%M", j.t) .. " " .. j.e)
      if #lines >= JOURNAL_IN_CONTEXT then
        break
      end
    end
  end
  if #lines == 0 then
    return nil
  end
  return string.format(L"Son olaylar (eskiden yeniye, saat %s): ", date("%H:%M")) .. table.concat(lines, "; ")
end

-- Her parça ayrı korunur: biri okunamazsa (ör. Midnight'ın gizli değerleri) diğerleri gider.
-- raw: sorunun linkleri temizlenmemiş hâli (eklenen görev/eşya için).
function buildContext(raw)
  local parts = {}
  local fns = { locationText, characterText, targetText, questDialogText, questText, journalText }
  if DB.richContext ~= false then
    for _, fn in ipairs({ xpText, moneyText, bagText, talentText, Feat.spellbook, skillText, gearText, groupText }) do
      fns[#fns + 1] = fn
    end
  end
  if raw then
    local extra = safe(attachedText, raw) or {}
    for _, line in ipairs(extra) do
      parts[#parts + 1] = line
    end
  end
  for _, fn in ipairs(fns) do
    local text = safe(function()
      local t = fn()
      if t == nil or (issecretvalue and issecretvalue(t)) then
        return nil
      end
      return clean(t)
    end)
    if text and text ~= "" then
      parts[#parts + 1] = text
    end
  end
  if GetLocale then
    parts[#parts + 1] = L"Oyun istemcisinin dili: " .. tostring(GetLocale()) -- makrolardaki büyü adları için
  end
  if Feat.extra then -- bir önerinin soruya eklediği bilgi (ör. kaldığın yer)
    parts[#parts + 1] = Feat.extra
    Feat.extra = nil
  end
  return table.concat(parts, "\n")
end

end -- oyun bağlamı bloğu

---------------------------------------------------------------------------
-- Sohbetler (session)
---------------------------------------------------------------------------

local function currentSession()
  return DB.sessions[DB.current]
end

local function findSession(id)
  for _, s in ipairs(DB.sessions) do
    if s.id == id then
      return s
    end
  end
end

-- Sohbetin anahtarı: uygulama bununla sohbetin gerçek Claude oturumunu bulur.
-- Yeni anahtar = yeni Claude oturumu (yeni sohbet, temizle, hafızayı aç/kapat).
local function newChatKey(session)
  session.cid = string.format("%d-%d-%04d", time(), session.id, math.random(0, 9999))
end

local function newSession()
  DB.sessionCounter = (DB.sessionCounter or 0) + 1
  local session = { id = DB.sessionCounter, name = L"Yeni sohbet", history = {}, updated = time(), mem = DB.memDefault ~= false }
  newChatKey(session)
  DB.sessions[#DB.sessions + 1] = session
  DB.current = #DB.sessions
end

local function display(kind, text)
  local c = COLORS[kind] or COLORS.sys
  local bottom = Feat.atBottom()
  messages:AddMessage((PREFIX[kind] or "") .. tostring(text or ""), c[1], c[2], c[3])
  Feat.follow(bottom)
end

-- Başlıktaki "Hafıza" düğmesi. Açıkken sohbet uygulamada tek bir gerçek Claude
-- oturumudur (Claude bütün konuşmayı hatırlar); kapalıyken her soru ayrı sorulur.
local function updateMemButton()
  if memButton then
    local session = currentSession()
    local on = session.mem
    local mem = on and session.memInfo
    if mem and (mem.lim or 0) > 0 and (mem.tok or 0) > 0 then
      memButton:SetText(string.format(L"Hafıza: %%%d", math.floor(mem.tok / mem.lim * 100 + 0.5)))
    else
      memButton:SetText(on and L"Hafıza: açık" or L"Hafıza: kapalı")
    end
    if on then
      memButton:LockHighlight()
    else
      memButton:UnlockHighlight()
    end
  end
end

local function toggleMemory()
  local session = currentSession()
  session.mem = not session.mem
  -- Sohbetin anahtarı (cid) değişmez: uygulama aynı Claude oturumundan devam eder, hafıza
  -- kapalıyken konuşulanları da ona aktarır. Eskiden açınca yeni anahtar veriliyordu ve
  -- kapatıp açınca eski hafıza kayboluyordu (kullanıcı bildirdi).
  updateMemButton()
  if session.mem then
    display("sys", L"Hafıza açık: bu sohbet tek bir Claude oturumunda sürer, Claude bütün konuşmayı hatırlar; daha önce açıktıysa kaldığı yerden devam eder. (Düğmeye sağ tık: sohbeti bilgisayarda Claude Code'da aç.)")
  else
    display("sys", L"Hafıza kapalı: her soru ayrı sorulur, yanında yalnız son birkaç soru ve cevap gider. Claude oturumu silinmez: hafızayı yeniden açınca kaldığı yerden devam eder, arada konuşulanlar da ona aktarılır.")
  end
end

-- Claude cevabının altındaki bağlantı satırı: harita işaretleri, gruba yaz, sesli oku.
-- Bağlantı: |Haddon:claudechat:<tür>:<satır no>:<ek>|h[yazı]|h
local function actionLink(kind, n, extra, label, color)
  return string.format("%s|Haddon:claudechat:%s:%d:%d|h[%s]|h|r", color or LINK_COLOR, kind, n, extra or 0, label)
end

-- Claude cevabı: "Claude:" kendi satırında, cevabın her satırı ayrı ve girintili,
-- altında bağlantılar, en sonda bir boş satır (sorular birbirine karışmasın).
local function displayEntry(entry)
  if entry.k ~= "claude" and entry.k ~= "err" then
    display(entry.k, entry.s and (entry.t .. L"  |cff8a8a8a[ekran görüntüsü]|r") or entry.t)
    return
  end
  local c = COLORS[entry.k]
  local bottom = Feat.atBottom()
  messages:AddMessage(strtrim(PREFIX[entry.k]), c[1], c[2], c[3])
  local blank = false
  for line in (tostring(entry.t or "") .. "\n"):gmatch("(.-)\r?\n") do
    line = line:gsub("%s+$", "")
    if line == "" then
      if not blank then
        messages:AddMessage(" ")
      end
      blank = true
    else
      messages:AddMessage("    " .. line, c[1], c[2], c[3])
      blank = false
    end
  end
  if entry.k == "claude" and entry.n and DB.answerLinks ~= false then
    -- Her yer ve her görev kendi satırında (yan yana dizilince satır kırılıp
    -- birbirine karışıyordu); gruba yaz / sesli oku en altta, ayrı satırda.
    -- Link satırları arasında boş satır: oyunun link tıklama alanı satırdan biraz büyük,
    -- alt alta üç link satırında ortadakinin alanı komşularının altında kalıyor, fare ona
    -- gelmiyordu (kullanıcı bildirdi).
    local lastLink
    local function linkLine(text)
      messages:AddMessage(" ") -- ilk linkten önce cevaptan, sonrakilerde öncekinden ayırır
      messages:AddMessage("    " .. text)
      lastLink = true
    end
    for i, p in ipairs(entry.p or {}) do
      local label = (p.label and p.label ~= "") and p.label or p.map
      linkLine(actionLink("wp", entry.n, i, string.format(L"Haritada göster: %s  (%s %.0f, %.0f)", label, p.map, p.x, p.y)))
    end
    for i, q in ipairs(entry.q or {}) do
      linkLine(actionLink("quest", entry.n, i, L"Görevi seç: " .. q.title))
    end
    -- Makrolar: bağlantı makroyu oluşturur; altında makronun satırları sönük.
    for i, m in ipairs(entry.m or {}) do
      linkLine(actionLink("macro", entry.n, i, L"Makroyu oluştur: " .. m.name))
      for line in (tostring(m.body) .. "\n"):gmatch("(.-)\r?\n") do
        if line ~= "" then
          messages:AddMessage("        |cff9a9a9a" .. (line:gsub("|", "||")) .. "|r")
        end
      end
    end
    -- Yetenek dizilimi: tek bağlantı bütün tuşları dizer.
    if entry.b and #entry.b > 0 then
      local parts = {}
      for _, b in ipairs(entry.b) do
        parts[#parts + 1] = b.slot .. " " .. b.name
      end
      linkLine(actionLink("bar", entry.n, 0, L"Çubuğa diz: " .. table.concat(parts, ", ")))
    end
    local dim = "|cff7f97b2" -- ikincil bağlantılar sönük mavi
    local star = Feat.starIndex(entry.n)
    local tags = star and Feat.tagText(DB.starred[star].tags) or ""
    if lastLink then
      messages:AddMessage(" ")
    end
    messages:AddMessage("    " .. (star and actionLink("star", entry.n, 0, L"Yıldızlı", "|cffffd200") or actionLink("star", entry.n, 0, L"Yıldızla", dim))
      .. "    " .. actionLink("tag", entry.n, 0, tags ~= "" and (L"Etiket: " .. tags) or L"Etiketle", dim)
      .. "    " .. actionLink("say", entry.n, 0, L"Gruba yaz", dim) .. "    " .. actionLink("tts", entry.n, 0, L"Sesli oku", dim)
      .. "    " .. actionLink("copy", entry.n, 0, L"Kopyala", dim))
  end
  messages:AddMessage(" ")
  Feat.follow(bottom)
end

-- points: { { map, x, y, label } }, quests: { { id, title, attached } } (yalnız Claude cevaplarında)
-- shot: soruyla ekran görüntüsü gitti (yalnız oyuncu satırlarında)
-- macros: { { name, body } }, bar: { { slot, name } } (yalnız Claude cevaplarında)
local function record(session, kind, text, points, quests, shot, macros, bar)
  DB.entryCounter = (DB.entryCounter or 0) + 1
  local entry = { k = kind, t = text, n = DB.entryCounter, p = points, q = quests, s = shot or nil, m = macros, b = bar }
  local history = session.history
  history[#history + 1] = entry
  while #history > MAX_HISTORY do
    table.remove(history, 1)
  end
  if session == currentSession() then
    displayEntry(entry)
  end
  return entry
end

-- Hafıza bağlamı: hafızası açık sohbetin cevabıyla uygulama oturumun durumunu da yollar
-- (tok: Claude'un her soruda okuduğu bağlam, lim: özet sınırı, 0 = kapalı; cmp: bu cevaptan
-- sonra özet başladı; sums/sumFrom/sumTo: oturumun özet sayısı ve son özetin boyları).
-- session.memInfo'da saklanır, Hafıza düğmesi ve ipucu onu gösterir.
-- 820 -> "820", 1234 -> "1,2 bin" / "1.2k", 82400 -> "82 bin" / "82k".
function Feat.kilo(n)
  n = tonumber(n) or 0
  if n < 1000 then
    return tostring(math.floor(n))
  end
  local k = n / 1000
  local num = k < 10 and string.format("%.1f", k):gsub("%.0$", "") or string.format("%d", math.floor(k + 0.5))
  if Feat.lang() == "en" then
    return num .. "k"
  end
  return (num:gsub("%.", ",")) .. " bin"
end

-- before: cevap sohbete yazılmadan önce (önceki sorudan bu yana biten özetin satırı),
-- yoksa sonra (durum, başlayan özetin satırı, düğme).
function Feat.memInfo(session, a, before)
  local tok = tonumber(a.tok)
  if not tok or tok <= 0 or a.ok == false then
    return
  end
  local mem = session.memInfo or {}
  local sums = tonumber(a.sums) or 0
  if before then
    if mem.sums and sums > mem.sums and (tonumber(a.sumTo) or 0) > 0 then
      record(session, "sys", string.format(L"Sohbet özetlendi: %s → %s token. Claude eski konuşmayı özetten hatırlıyor.",
        Feat.kilo(a.sumFrom), Feat.kilo(a.sumTo)))
    end
    return
  end
  session.memInfo = mem
  mem.sums, mem.tok, mem.lim, mem.at = sums, tok, tonumber(a.lim) or 0, time()
  mem.cmp = a.cmp == true or nil
  if mem.cmp then
    record(session, "sys", string.format(L"Sohbet uzadı (%s token): uygulama onu arka planda özetliyor, sıradaki soru özet bitince sorulur.",
      Feat.kilo(tok)))
  end
  updateMemButton()
end

-- Hafıza düğmesinin ipucu.
function Feat.memHint()
  local session = currentSession()
  local mem = session.mem and session.memInfo
  local lines = { "|cffffb88c" .. (session.mem and L"Hafıza açık" or L"Hafıza kapalı") .. "|r" }
  if not session.mem then
    lines[#lines + 1] = L"Her soru ayrı sorulur, yanında yalnız son birkaç soru ve cevap gider."
  elseif not mem then
    lines[#lines + 1] = L"Sohbet bilgisayarda tek bir Claude oturumu. Bağlamı ilk cevaptan sonra görünür."
  else
    if mem.lim > 0 then
      lines[#lines + 1] = string.format(L"Bağlam: %s / %s token", Feat.kilo(mem.tok), Feat.kilo(mem.lim))
      lines[#lines + 1] = L"Claude her soruda bütün konuşmayı yeniden okur. Sınıra gelince sohbet arka planda özetlenir."
    else
      lines[#lines + 1] = string.format(L"Bağlam: %s token (özet kapalı)", Feat.kilo(mem.tok))
    end
    if mem.cmp then
      lines[#lines + 1] = "|cffffd100" .. L"Şu an özetleniyor." .. "|r"
    end
    if (mem.sums or 0) > 0 then
      lines[#lines + 1] = string.format(L"Bu oturum %d kez özetlendi.", mem.sums)
    end
  end
  lines[#lines + 1] = "|cffaaaaaa" .. L"Sol tık: hafızayı aç / kapat. Sağ tık: sohbeti bilgisayarda aç. Sınır uygulamada: Ayarlar > Hafıza özeti." .. "|r"
  return table.concat(lines, "\n")
end

local function findEntry(n)
  for _, s in ipairs(DB.sessions) do
    for _, e in ipairs(s.history) do
      if e.n == n then
        return e, s
      end
    end
  end
end

-- Claude'un önceki konuşmayı hatırlaması için son soru/cevaplar.
local function historyForApp(session)
  local lines = {}
  local history = session.history
  for i = #history, 1, -1 do
    local entry = history[i]
    if entry.k == "you" or entry.k == "claude" then
      local text = clean(entry.t)
      if entry.k == "claude" then
        text = utf8sub(text, CONTEXT_ANSWER_CHARS)
      end
      table.insert(lines, 1, { r = entry.k == "you" and "oyuncu" or "claude", t = text })
      if #lines >= CONTEXT_LINES then
        break
      end
    end
  end
  return lines
end

-- Yardım kendi penceresinde (Feat.openHelp); sohbete yazılmaz.
local function showHelp()
  Feat.openHelp(true)
end

function renderSession()
  local session = currentSession()
  session.unread = nil
  messages:Clear()
  if #session.history == 0 then
    display("sys", "|cffd97757" .. TITLE .. " " .. VERSION .. "|r  |cff8a8a8a" .. Feat.AUTHOR .. "  -  " .. Feat.SITE:gsub("^https?://", "") .. "|r")
    display("sys", L"Sorunu aşağıdaki kutuya yaz, Enter'a bas. Neler yapabildiğimi görmek için: " .. actionLink("help", 0, 0, L"Yardım"))
  else
    for _, entry in ipairs(session.history) do
      displayEntry(entry)
    end
  end
  chatTitle:SetText(session.name)
  updateMemButton()
  Feat.stick()
  refreshList()
end

local function selectSession(id)
  for i, s in ipairs(DB.sessions) do
    if s.id == id then
      DB.current = i
    end
  end
  renameBox:Hide()
  titleButton:Show()
  showChat()
  renderSession()
  readyStatus() -- durum satırı yeni açılan sohbete göre
end

-- "+ Yeni sohbet": boş bir sohbet varsa yenisini açmak yerine ona geçer.
local function openNewSession()
  local empty
  for _, s in ipairs(DB.sessions) do
    if #s.history == 0 then
      empty = s
    end
  end
  if empty then
    empty.updated = time()
  else
    newSession()
  end
  selectSession((empty or DB.sessions[#DB.sessions]).id)
end

local function deleteSession(id)
  for pendingId, p in pairs(DB.pending) do
    if p.session == id then
      DB.pending[pendingId] = nil -- silinen sohbetin cevabı başka sohbete düşmesin
    end
  end
  if #DB.sessions <= 1 then
    local only = DB.sessions[1]
    wipe(only.history)
    only.name = L"Yeni sohbet"
    only.updated = time()
    newChatKey(only) -- eski Claude oturumundan devam etmesin
  else
    for i, s in ipairs(DB.sessions) do
      if s.id == id then
        table.remove(DB.sessions, i)
        break
      end
    end
    DB.current = math.min(DB.current, #DB.sessions)
  end
  showChat()
  renderSession()
  readyStatus()
end

local function sessionPending(session)
  for _, p in pairs(DB.pending) do
    if p.session == session.id and not p.late and not p.canceled then
      return true
    end
  end
  return false
end

local function stamp(t)
  if not t then
    return ""
  end
  if date("%Y%m%d", t) == date("%Y%m%d") then
    return date("%H:%M", t)
  end
  return date("%d.%m", t)
end

-- Listedeki bir sohbet satırı: ad, alt satırda saat/soru sayısı ya da
-- "Claude yazıyor...", okunmamış cevap noktası, üstüne gelince silme (x).
local function getRow(i)
  if rows[i] then
    return rows[i]
  end
  local row = CreateFrame("Button", nil, list)
  row.selected = row:CreateTexture(nil, "BACKGROUND")
  row.selected:SetAllPoints()
  row.selected:SetColorTexture(0.85, 0.47, 0.34, 0.2)
  local hl = row:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.07)

  row.name = row:CreateFontString(nil, "OVERLAY")
  row.name:SetFontObject(chatFont)
  row.name:SetPoint("TOPLEFT", 6, -4)
  row.name:SetPoint("RIGHT", -20, 0)
  row.name:SetJustifyH("LEFT")
  row.name:SetWordWrap(false)
  row.info = row:CreateFontString(nil, "OVERLAY")
  row.info:SetFontObject(smallFont)
  row.info:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -3)
  row.info:SetPoint("RIGHT", -20, 0)
  row.info:SetJustifyH("LEFT")
  row.info:SetWordWrap(false)

  row.dot = row:CreateTexture(nil, "OVERLAY")
  row.dot:SetSize(7, 7)
  row.dot:SetPoint("TOPRIGHT", -7, -7)
  row.dot:SetColorTexture(0.3, 0.9, 0.35, 1)

  local x = CreateFrame("Button", nil, row)
  x:SetSize(18, 18)
  x:SetPoint("BOTTOMRIGHT", -2, 2)
  local xText = x:CreateFontString(nil, "OVERLAY")
  xText:SetFontObject(buttonFont)
  xText:SetPoint("CENTER")
  xText:SetText("x")
  x:Hide()
  x:SetScript("OnClick", function(self)
    if self.confirm then
      self.confirm = nil
      deleteSession(row.sessionId)
      return
    end
    local token = {}
    self.confirm = token
    row.info:SetText(L"|cffff6060Silmek için tekrar tıkla|r")
    C_Timer.After(3, function()
      if self.confirm == token then
        self.confirm = nil
        refreshList()
      end
    end)
  end)
  row.deleteButton = x
  local function hover(on)
    x:SetShown((on or x.confirm) and true or false)
  end
  row:SetScript("OnEnter", function()
    hover(true)
  end)
  row:SetScript("OnLeave", function()
    if not x:IsMouseOver() then
      hover(false)
    end
  end)
  x:SetScript("OnLeave", function()
    if not row:IsMouseOver() then
      hover(false)
    end
  end)
  row:SetScript("OnClick", function(self)
    selectSession(self.sessionId)
  end)
  rows[i] = row
  return row
end

function refreshList()
  if not list then
    return
  end
  local sorted = {}
  for _, s in ipairs(DB.sessions) do
    sorted[#sorted + 1] = s
  end
  table.sort(sorted, function(a, b)
    return (a.updated or 0) > (b.updated or 0)
  end)
  local width = list:GetWidth()
  local height = math.max(ROW_H, DB.fontSize * 2 + 12) -- büyük yazıda satır da büyür
  local current = currentSession()
  for i, s in ipairs(sorted) do
    local row = getRow(i)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", 0, -(i - 1) * height)
    row:SetSize(width, height - 2)
    if row.sessionId ~= s.id then
      row.deleteButton.confirm = nil -- satır başka sohbete geçti
    end
    row.sessionId = s.id
    row.name:SetText(s.name)
    if not row.deleteButton.confirm and not row:IsMouseOver() then
      row.deleteButton:Hide()
    end
    if not row.deleteButton.confirm then
      if sessionPending(s) then
        row.info:SetText(L"|cffffd100Claude yazıyor...|r")
      else
        local questions = 0
        for _, e in ipairs(s.history) do
          if e.k == "you" then
            questions = questions + 1
          end
        end
        row.info:SetText(string.format(L"%s · %d soru", stamp(s.updated), questions))
      end
    end
    local isCurrent = s == current
    row.selected:SetShown(isCurrent)
    if isCurrent then
      row.name:SetTextColor(1, 1, 1)
    else
      row.name:SetTextColor(1, 0.82, 0)
    end
    row.dot:SetShown(s.unread and not isCurrent or false)
    row:Show()
  end
  for i = #sorted + 1, #rows do
    rows[i]:Hide()
  end
  list:SetHeight(math.max(10, #sorted * height))
end

---------------------------------------------------------------------------
-- Soru / cevap akışı
---------------------------------------------------------------------------

function setStatus(text, r, g, b)
  status:SetText(text)
  status:SetTextColor(r or 0.7, g or 0.7, b or 0.7)
  if DB.minimized then
    safe(Feat.updateMini) -- küçültme şeridi bekleyen soruyu göstersin
  end
end

-- Süresi dolan sorular: ANSWER_TIMEOUT'ta "gelmedi" yazılır (geç gelen cevap
-- yine de gösterilir), PENDING_TIMEOUT'ta tamamen unutulur.
local function expirePending()
  local now = time()
  local expired = false
  for id, p in pairs(DB.pending) do
    local age = now - (p.at or 0)
    if age > PENDING_TIMEOUT then
      DB.pending[id] = nil
      expired = true
    elseif age > ANSWER_TIMEOUT and not p.late and (p.canceled or p.kind) then
      p.late = true -- iptal edilmiş ya da yan istek: sohbete "cevap gelmedi" yazılmaz
      expired = true
    elseif age > ANSWER_TIMEOUT and not p.late then
      p.late = true
      expired = true
      local session = findSession(p.session)
      if session then
        record(session, "err", L"Cevap gelmedi. Bilgisayarda uygulama açık mı? Sağ üstteki duruma bak, gerekirse tekrar sor.")
      end
      if p.via == "voice" and K:AppState() == "ready" then
        -- Uygulama açık ama soru ona ulaşmadı: görünmez ses çalışmıyor olabilir.
        K.voiceBroken = true
        if session then
          record(session, "sys", L"Bu oturumda sorular Ctrl+C ile gönderilecek. Sorun sürerse uygulamada \"Görünmez gönderim\"i yeniden kur.")
        end
      end
    end
  end
  return expired
end

local function hasPending()
  if expirePending() then
    if state == "waiting" then
      state = "idle"
    end
    if state ~= "copy" then
      setStatus(TEXT_READY)
    end
    refreshList()
  end
  for _, p in pairs(DB.pending) do
    if not p.late then
      return true
    end
  end
  return false
end

-- Durum satırı açık sohbetin durumunu gösterir: başka sohbetteki bekleyen soru
-- burada "düşünüyor" yazdırmaz, yalnız adıyla anılır.
function readyStatus()
  if state == "copy" then
    setStatus(TEXT_COPY, 1, 0.82, 0)
    return
  end
  local current = currentSession()
  local here, elsewhere, side = false, nil, false
  if hasPending() then
    for _, p in pairs(DB.pending) do
      if not p.late and not p.canceled then
        if p.kind then
          side = true
        elseif current and p.session == current.id then
          here = true
        else
          local s = findSession(p.session)
          elsewhere = elsewhere or (s and s.name) or L"başka bir"
        end
      end
    end
  end
  if Side.cancelButton then
    Side.cancelButton:SetShown(here)
  end
  if here and K.app and K.app.web then
    setStatus(L"Claude web'de arıyor...", 0.55, 0.8, 1)
  elseif here then
    setStatus(TEXT_SENT, 0.55, 0.8, 1)
  elseif elsewhere then
    setStatus(L"Hazır. (\"" .. utf8sub(elsewhere, 20) .. L"\" sohbetinde Claude düşünüyor)")
  elseif side then
    setStatus(L"Hazır. (Claude bir çeviri üzerinde çalışıyor)")
  else
    setStatus(TEXT_READY)
  end
end

local function updateAppLabel(appState)
  local t = APP_TEXT[appState or K:AppState()] or APP_TEXT.unknown
  appLabel:SetText(t[1])
  appLabel:SetTextColor(t[2], t[3], t[4])
  if DB.minimized then
    safe(Feat.updateMini)
  end
end

local copyId -- Ctrl+C bekleyen sorunun kimliği

-- Ctrl+C yapılmadan vazgeçildi: soru uygulamaya hiç gitmedi.
local function cancelCopy()
  if copyId then
    local p = DB.pending[copyId]
    DB.pending[copyId] = nil
    copyId = nil
    local session = p and findSession(p.session)
    if session then
      record(session, "sys", L"(Bu soru gönderilmedi.)")
    end
  end
  state = "idle"
  readyStatus()
  refreshList()
end

-- Cevabın ilgili olduğu görevler (en fazla 3): soruya eklenmiş olanlar (Görev ekle,
-- Shift+tık linki) önce, sonra cevapta adı geçen defterdeki görevler.
local function relatedQuests(raw, answer)
  local out, seen = {}, {}
  local quests = safe(questLog) or {}
  local function add(q, attached)
    if q and q.id and q.title and not seen[q.id] and #out < 3 then
      seen[q.id] = true
      out[#out + 1] = { id = q.id, title = q.title, attached = attached }
    end
  end
  raw = raw or ""
  for id in raw:gmatch("|Hquest:(%d+)") do
    for _, q in ipairs(quests) do
      if q.id == tonumber(id) then
        add(q, true)
      end
    end
  end
  raw = Feat.trTokens(raw)
  for title in raw:gmatch("%[Görev: (.-)%]") do
    for _, q in ipairs(quests) do
      if q.title == title then
        add(q, true)
      end
    end
  end
  local lower = (answer or ""):lower()
  for _, q in ipairs(quests) do
    if q.title and #q.title >= 4 and lower:find(q.title:lower(), 1, true) then
      add(q, false)
    end
  end
  return out
end

---------------------------------------------------------------------------
-- Ekran görüntüsü: oyunun kendi Screenshot() komutu. Görüntü alınırken bu pencere
-- saydamlaşır; resim oyunun Screenshots klasörüne düşer, soru o anı (unix saniye)
-- taşır, uygulama resmi oradan bulup Claude'a gönderir.
---------------------------------------------------------------------------

function Shot.update()
  local b = Shot.button
  if b then
    b:SetText(Shot.at and L"Ekran eklendi" or L"Ekran ekle")
    if Shot.at then
      b:LockHighlight()
    else
      b:UnlockHighlight()
    end
  end
end

-- after: görüntü alındıktan (ya da alınamadıktan) sonra çağrılır.
function Shot.take(after)
  if Shot.busy then
    return
  end
  Shot.busy = true
  Shot.after = after
  frame:SetAlpha(0)
  -- Uygulama TGA okuyamaz; düşük JPG kalitesi yazıları bozar. O an değiştir, sonra geri al.
  Shot.restore = {}
  local okFormat, format = pcall(GetCVar, "screenshotFormat")
  if okFormat and format == "tga" and pcall(SetCVar, "screenshotFormat", "jpeg") then
    Shot.restore.screenshotFormat = format
  end
  local okQuality, quality = pcall(GetCVar, "screenshotQuality")
  if okQuality and tonumber(quality) and tonumber(quality) < 8 and pcall(SetCVar, "screenshotQuality", "8") then
    Shot.restore.screenshotQuality = quality
  end
  if not Shot.events then
    Shot.events = CreateFrame("Frame")
    Shot.events:RegisterEvent("SCREENSHOT_SUCCEEDED")
    Shot.events:RegisterEvent("SCREENSHOT_FAILED")
    Shot.events:SetScript("OnEvent", function(_, event)
      Shot.finish(event == "SCREENSHOT_SUCCEEDED")
    end)
  end
  -- Bir kare bekle: pencere saydamlaşmış olarak çizilsin.
  C_Timer.After(0.1, function()
    Shot.taken = time()
    if not pcall(Screenshot) then
      Shot.finish(false)
      return
    end
    C_Timer.After(3, function()
      Shot.finish(true) -- olay gelmediyse yine de dene; resim yoksa uygulama söyler
    end)
  end)
end

function Shot.finish(ok)
  if not Shot.busy then
    return
  end
  Shot.busy = false
  frame:SetAlpha(1)
  for name, value in pairs(Shot.restore or {}) do
    pcall(SetCVar, name, value)
  end
  Shot.restore = nil
  if ok then
    Shot.at = Shot.taken
    setStatus(L"Ekran görüntüsü eklendi: sorunu yaz, Enter'a bas. (Düğmeye sağ tık: kaldır)", 0.55, 0.8, 1)
  else
    setStatus(L"Ekran görüntüsü alınamadı.", 1, 0.4, 0.4)
  end
  Shot.update()
  local after = Shot.after
  Shot.after = nil
  if after then
    after()
  end
end

function Shot.clear()
  Shot.at = nil
  Shot.update()
  readyStatus()
end

-- Bir sonraki soruya eklenecek görüntünün anı; okununca düşer.
function Shot.use()
  local at = Shot.at
  Shot.at = nil
  Shot.update()
  return at
end

-- Düğme, tuş ataması ve /ai ekran: görüntüyü al, pencereyi aç, yazmaya başla.
function Shot.start()
  Shot.take(function()
    frame:Show()
    showChat()
    C_Timer.After(0, function()
      input:SetFocus()
    end)
  end)
end

---------------------------------------------------------------------------
-- Gönderim ve yan istekler. Yan istek sohbete yazılmaz: bir tür (kind) taşır,
-- cevabı Side.handlers[kind] işler (ör. çeviri sohbet penceresine yazılır).
---------------------------------------------------------------------------

-- Görünmez sesle gönderir; olmazsa kutuya kopyalanacak metni koyar (Ctrl+C).
-- true: gitti. false: oyuncunun Ctrl+C'ye basması bekleniyor.
function Side.send(id, payload, pending)
  DB.pending[id] = pending
  K:OnSent()
  if not K.voiceBroken and K:VoiceAvailable() and K:SendVoice(id, payload) then
    pending.via = "voice"
    return true
  end
  pending.via = "clip"
  frame:Show()
  showChat()
  state = "copy"
  copyId = id
  input:SetText(K:ClipText(id, payload))
  input:SetFocus()
  input:HighlightText()
  setStatus(TEXT_COPY, 1, 0.82, 0)
  return false
end

-- fields: isteğe eklenecek alanlar. data: cevap gelince işleyiciye geri verilir.
function Side.ask(kind, text, fields, data)
  if state == "copy" then
    cancelCopy()
  end
  local id = string.format("%d%04d", time(), math.random(0, 9999))
  local sig, reset = K:RequestFields()
  local body = { v = 1, id = id, kind = kind, q = text, sig = sig, reset = reset, addon = VERSION, lang = Feat.lang() }
  for k, v in pairs(fields or {}) do
    body[k] = v
  end
  Side.send(id, K.Json(body), { kind = kind, at = time(), data = data })
end

function Side.answer(pending, a)
  local handler = Side.handlers[pending.kind]
  if handler then
    safe(handler, pending.data or {}, a, strtrim(tostring(a.text or "")))
  end
end

local function ask(question)
  local raw = tostring(question or "") -- linkler (görev/eşya) bağlam için korunur
  question = clean(raw)
  if question == "" then
    return
  end
  if state == "copy" then
    cancelCopy() -- önceki soru kopyalanmadan yenisi yazıldı
  end
  frame:Show()
  showChat()

  local session = currentSession()
  local history = historyForApp(session)
  if #session.history == 0 then
    session.name = utf8sub(question, 24) -- sohbete ilk sorusunun adını ver
  end
  session.updated = time()
  local shotAt = Shot.use()
  local guide = Guide.wanted(question) -- "rehber: ..." ile başlayan soru adım listesi ister
  record(session, "you", question, nil, nil, shotAt ~= nil)

  local id = string.format("%d%04d", time(), math.random(0, 9999))
  local sig, reset = K:RequestFields()
  local payload = K.Json({
    v = 1,
    id = id,
    q = question,
    h = history, -- hafıza açıkken de gider: uygulama oturumu bulamazsa yeni oturuma aktarır
    c = session.cid,
    m = session.mem and true or false,
    shot = shotAt, -- ekran görüntüsünün alındığı an (yoksa alan gitmez)
    g = guide, -- rehber modu: cevap @adim satırları taşır
    cn = session.name, -- uygulamadaki oturum listesinde görünen ad
    death = Death.use(question), -- "neden öldüm?": son ölümün kaydı
    ctx = safe(buildContext, raw) or L"okunamadı",
    sig = sig,
    reset = reset,
    addon = VERSION,
    lang = Feat.lang(), -- cevabın dili
  })
  local pending = { session = session.id, at = time(), raw = raw:find("|H", 1, true) and raw or nil, guide = guide }
  if not pending.raw and Feat.trTokens(raw):find("[Görev: ", 1, true) then
    pending.raw = raw
  end
  if Side.send(id, payload, pending) then
    state = "waiting"
    input:SetText("")
    input:ClearFocus()
  end
  renderSession()
  readyStatus() -- "Claude düşünüyor" ve Vazgeç düğmesi
end

-- Uygulamanın posta kutusuna yazdığı cevaplar.
local function applyInbox(inbox)
  if type(inbox) ~= "table" then
    return
  end
  if type(inbox.app) == "table" then
    DB.app = inbox.app
  end
  local got = false
  local side = false
  -- Pencere kapalı kalırsa minimap altında kısa bildirim için son cevap.
  local toastSession, toastText
  for _, a in ipairs(type(inbox.answers) == "table" and inbox.answers or {}) do
    local pending = a.id and DB.pending[a.id]
    if pending then
      DB.pending[a.id] = nil
      if a.id == copyId then
        copyId = nil -- uygulama panodan almış: Ctrl+C algılanmasa da gitmiş
        state = "idle"
        input:SetText("")
      end
    end
    if pending and pending.canceled then
      side = true -- iptal edilmiş sorunun cevabı (ya da uygulamanın "iptal edildi"si): gösterilmez
    elseif pending and pending.kind then
      Side.answer(pending, a)
      side = true
    elseif pending then
      local session = findSession(pending.session) or currentSession()
      local text = strtrim(tostring(a.text or ""))
      local points
      if a.ok ~= false and type(a.points) == "table" then
        points = {}
        for _, p in ipairs(a.points) do
          local x, y = tonumber(type(p) == "table" and p.x), tonumber(type(p) == "table" and p.y)
          if x and y and type(p.map) == "string" and #points < 3 then
            points[#points + 1] = { map = p.map, x = x, y = y, label = type(p.label) == "string" and p.label or "" }
          end
        end
      end
      local quests, macros, bar
      if a.ok ~= false then
        quests = safe(relatedQuests, pending.raw, text)
        if quests and #quests == 0 then
          quests = nil
        end
        for _, m in ipairs(type(a.macros) == "table" and a.macros or {}) do
          if type(m) == "table" and type(m.name) == "string" and type(m.body) == "string" and m.body ~= "" then
            macros = macros or {}
            if #macros < 3 then
              macros[#macros + 1] = { name = m.name, body = m.body }
            end
          end
        end
        for _, b in ipairs(type(a.bar) == "table" and a.bar or {}) do
          local slot = type(b) == "table" and tonumber(b.slot)
          if slot and slot >= 1 and slot <= 12 and slot % 1 == 0 and type(b.name) == "string" and b.name ~= "" then
            bar = bar or {}
            if #bar < 12 then
              bar[#bar + 1] = { slot = slot, name = b.name }
            end
          end
        end
      end
      safe(Feat.memInfo, session, a, true)
      record(session, a.ok == false and "err" or "claude", text, points, quests, nil, macros, bar)
      safe(Feat.memInfo, session, a)
      toastSession, toastText = session, text
      session.updated = time()
      if session ~= currentSession() then
        session.unread = true
        display("sys", L"Cevap \"" .. session.name .. L"\" sohbetine geldi (solda yeşil nokta).")
      end
      if a.ok ~= false then
        if pending.guide and type(a.steps) == "table" then
          safe(Guide.load, a.steps, text)
        end
        if type(a.reminders) == "table" then
          safe(Remind.add, a.reminders)
        end
      end
      got = true
    end
  end
  if not got and not side then
    return
  end
  K:OnAnswer()
  if state == "waiting" and not hasPending() then
    state = "idle"
  end
  readyStatus()
  if not got then
    return -- yalnız yan istek cevabı: pencere açılmaz, ses çalmaz
  end
  refreshList()
  Feat.stick()
  if DB.soundAlert ~= false and SOUNDKIT and SOUNDKIT.TELL_MESSAGE then
    pcall(PlaySound, SOUNDKIT.TELL_MESSAGE)
  end
  if DB.minimized and not frame:IsShown() then
    Feat.miniNew = true -- küçültülmüş pencere açılmaz, şeritte yeni cevap görünür
    Feat.updateMini()
    return
  end
  if DB.autoOpen ~= false and not frame:IsShown() and not InCombatLockdown() then
    frame:Show()
    showChat()
  end
  if not frame:IsShown() and toastSession then
    safe(Feat.toast, toastSession, toastText)
  end
end

local function onTrouble(kind, n)
  if kind == "missing" and (n or 1) > 1 then
    -- Kutular yeni kurulumla çoğaldı ama oyun yalnız açılıştakileri görüyor.
    setStatus(L"Bu oturumun posta kutuları bitti: Yeniden yükle'ye tıkla (yeni kutular oyun yeniden başlayınca gelir).", 1, 0.6, 0.2)
    Feat.reloadOffer(L"Bu oturumun posta kutuları bitti; kalan cevaplar yeniden yükleyince gelir. (Uygulamanın kurduğu yeni kutular oyunu tamamen kapatıp açınca kullanılır.)")
  elseif kind == "missing" then
    setStatus(L"Posta kutuları eksik: uygulamada Addon'u kur, sonra oyunu yeniden başlat.", 1, 0.4, 0.4)
  elseif kind == "out" then
    setStatus(L"Bu oturumun posta kutuları bitti: Yeniden yükle'ye tıkla ya da /reload yap, kalan cevaplar gelir.", 1, 0.6, 0.2)
    Feat.reloadOffer(L"Bu oturumun posta kutuları bitti; kalan cevaplar yeniden yükleyince gelir.")
  elseif kind == "low" then
    Feat.reloadOffer(L"Posta kutusu azaldı: bu oturumda " .. tostring(n) .. L" cevaplık kaldı. Uygun bir anda yeniden yükle (bekleyen cevaplar kaybolmaz).", true)
  end
end

local function markCopied()
  if state ~= "copy" then
    return
  end
  state = "waiting"
  copyId = nil
  input:SetText("")
  input:ClearFocus()
  readyStatus()
end

local function onEnterPressed(self)
  local text = self:GetText() or ""
  if text:find(K.PREFIX .. ":", 1, true) == 1 then
    self:HighlightText()
    return
  end
  if strtrim(text) == "" then
    self:ClearFocus()
    return
  end
  ask(text)
end

local function onEscapePressed(self)
  if state == "copy" then
    self:SetText("")
    cancelCopy()
  end
  self:ClearFocus()
end

local function onKeyDown(_, key)
  if state == "copy" and key == "C" and IsControlKeyDown() then
    C_Timer.After(0.1, markCopied)
  end
end

local function onTextChanged(self, userInput)
  if state == "copy" and userInput then
    local text = self:GetText() or ""
    if text:find(K.PREFIX .. ":", 1, true) ~= 1 then
      -- Oyuncu kopyalamak yerine yeni bir şey yazmaya başladı.
      cancelCopy()
    end
  end
end

---------------------------------------------------------------------------
-- Cevap bağlantıları: haritada göster, gruba yaz, sesli oku
---------------------------------------------------------------------------

-- Cevap metni oyunda gösterilmek için "|" yerine "||" taşır; sohbet ve ses için düz metin.
local function plainAnswer(text)
  return clean((tostring(text or ""):gsub("||", "/")))
end

-- Bölge adı -> harita kimliği. Oyuncunun bulunduğu dünyanın bütün haritaları bir kez taranır.
local mapIndex
local ZONE_TYPE = (Enum and Enum.UIMapType and Enum.UIMapType.Zone) or 3

local function indexMaps()
  mapIndex = {}
  if not (C_Map and C_Map.GetMapInfo and C_Map.GetMapChildrenInfo) then
    return
  end
  local function add(id, name, mapType)
    if type(name) ~= "string" or name == "" then
      return
    end
    local key = name:lower()
    local before = mapIndex[key]
    -- Aynı adlı kat/zindan haritaları yerine bölgeyi tercih et.
    if not before or (mapType == ZONE_TYPE and before.type ~= ZONE_TYPE) then
      mapIndex[key] = { id = id, type = mapType }
    end
  end
  local top = C_Map.GetBestMapForUnit("player")
  for _ = 1, 10 do
    local info = top and C_Map.GetMapInfo(top)
    if not info or not info.parentMapID or info.parentMapID == 0 then
      break
    end
    top = info.parentMapID
  end
  -- 946 evren, 947 Azeroth, 1414 Kalimdor, 1415 Doğu Krallıkları
  for _, root in ipairs({ top or 946, 946, 947, 1414, 1415 }) do
    local info = C_Map.GetMapInfo(root)
    if info then
      add(root, info.name, info.mapType)
      for _, child in ipairs(C_Map.GetMapChildrenInfo(root, nil, true) or {}) do
        add(child.mapID, child.name, child.mapType)
      end
    end
  end
end

local function findMap(name)
  if not mapIndex or next(mapIndex) == nil then
    safe(indexMaps)
  end
  local key = strtrim(tostring(name or "")):lower()
  if key == "" or not mapIndex then
    return nil
  end
  if mapIndex[key] then
    return mapIndex[key].id
  end
  -- "Elwynn" ya da "Elwynn Forest (Goldshire)" gibi yarım/uzun adlar
  local best
  for k, v in pairs(mapIndex) do
    if #k >= 4 and (k:find(key, 1, true) or key:find(k, 1, true)) then
      if not best or (v.type == ZONE_TYPE and best.type ~= ZONE_TYPE) then
        best = v
      end
    end
  end
  return best and best.id
end

-- Görev defterindeki sırası (yoksa nil).
local function questIndex(id)
  if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then
    return C_QuestLog.GetLogIndexForQuestID(id)
  end
  if GetQuestLogIndexByID then
    local i = GetQuestLogIndexByID(id)
    return (i and i > 0) and i or nil
  end
end

-- Görevi takibe alır, haritada seçili açar. focus: yön oku da göreve döner
-- (oyunun kendi görev odağı). Haritada göster'den gelince ok Claude'un noktasında kalır.
local function selectQuest(q, focus)
  local index = questIndex(q.id)
  if not index then
    display("sys", "\"" .. q.title .. L"\" artık görev defterinde değil.")
    return false
  end
  if C_QuestLog and C_QuestLog.AddQuestWatch then
    pcall(C_QuestLog.AddQuestWatch, q.id)
  elseif AddQuestWatch then
    pcall(AddQuestWatch, index)
  end
  if focus and C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then
    pcall(C_SuperTrack.SetSuperTrackedQuestID, q.id)
  end
  if not InCombatLockdown() then
    if QuestMapFrame_OpenToQuestDetails then
      pcall(QuestMapFrame_OpenToQuestDetails, q.id)
    elseif QuestLog_OpenToQuest then
      pcall(QuestLog_OpenToQuest, index)
    elseif SelectQuestLogEntry and QuestLogFrame and ShowUIPanel then
      SelectQuestLogEntry(index)
      pcall(ShowUIPanel, QuestLogFrame)
    end
  end
  return true
end

-- "Haritada göster" noktası hangi görevle ilgili: etiket görevin adında ya da bir
-- hedefinde geçiyorsa o; yoksa soruya eklenmiş görev; yoksa cevapta adı geçen ilk görev.
local function questForPoint(entry, p)
  local list = entry.q or {}
  if #list == 0 then
    return nil
  end
  local label = strtrim((p.label or ""):lower())
  if #label >= 4 then
    local log = safe(questLog) or {}
    for _, info in ipairs(list) do
      local title = info.title:lower()
      if title:find(label, 1, true) or label:find(title, 1, true) then
        return info
      end
      for _, q in ipairs(log) do
        if q.id == info.id then
          for _, o in ipairs(q.objectives) do
            local target = o:lower():match("^(.-):") or o:lower()
            if target:find(label, 1, true) or (#target >= 4 and label:find(target, 1, true)) then
              return info
            end
          end
        end
      end
    end
  end
  for _, info in ipairs(list) do
    if info.attached then
      return info
    end
  end
  return list[1]
end

local function showOnMap(p, entry)
  local label = (p.label ~= "" and p.label) or p.map
  local mapID = findMap(p.map)
  if not mapID then
    display("sys", string.format(L"\"%s\" haritada bulunamadı. Koordinat: %.1f, %.1f", p.map, p.x, p.y))
    return
  end
  local quest = entry and questForPoint(entry, p)
  local x, y = p.x / 100, p.y / 100
  local done = {}
  if TomTom and TomTom.AddWaypoint then
    if pcall(TomTom.AddWaypoint, TomTom, mapID, x, y, { title = label, from = "ClaudeChat", persistent = false }) then
      done[#done + 1] = L"TomTom oku"
    end
  end
  if C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates then
    local can = true
    if C_Map.CanSetUserWaypointOnMap then
      local ok, result = pcall(C_Map.CanSetUserWaypointOnMap, mapID)
      can = ok and result
    end
    if can and pcall(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(mapID, x, y)) then
      if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
        pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true)
      end
      done[#done + 1] = L"harita işareti ve yön oku"
    end
  end
  -- İlgili görev: takibe al ve haritada seçili aç. Görevin haritası noktanınkinden
  -- farklıysa (ör. teslim başka bölgede) harita noktanın bölgesinde açılır.
  local questMap = quest and GetQuestUiMapID and GetQuestUiMapID(quest.id)
  local sameMap = quest and (not questMap or questMap == 0 or questMap == mapID)
  local selected = false
  if quest and sameMap then
    selected = selectQuest(quest, false)
  elseif quest then
    local index = questIndex(quest.id)
    if index and C_QuestLog and C_QuestLog.AddQuestWatch then
      pcall(C_QuestLog.AddQuestWatch, quest.id)
    elseif index and AddQuestWatch then
      pcall(AddQuestWatch, index)
    end
  end
  if not selected and not InCombatLockdown() then
    if OpenWorldMap then
      pcall(OpenWorldMap, mapID)
    elseif WorldMapFrame and ShowUIPanel then
      pcall(ShowUIPanel, WorldMapFrame)
      if WorldMapFrame.SetMapID then
        pcall(WorldMapFrame.SetMapID, WorldMapFrame, mapID)
      end
    end
  end
  local questNote = quest and (L" Görev seçildi ve takipte: " .. quest.title .. ".") or ""
  if #done > 0 then
    display("sys", string.format(L"%s (%.1f, %.1f): %s kondu.%s", label, p.x, p.y, table.concat(done, L" ve "), questNote))
  else
    display("sys", string.format(L"%s: harita açıldı; bu oyun sürümü işaret koymaya izin vermiyor. Koordinat %.1f, %.1f.%s", label, p.x, p.y, questNote))
  end
end

local SendChat = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
local CHANNEL_NAMES = { RAID = "raide", PARTY = "gruba", INSTANCE_CHAT = "zindan grubuna", GUILD = "guild'e" }
local sayArmed

-- UTF-8 harfleri bölmeden en fazla maxBytes baytlık parçalar.
local function chunks(text, maxBytes)
  local out, line = {}, ""
  for word in text:gmatch("%S+") do
    if line == "" then
      line = word
    elseif #line + 1 + #word <= maxBytes then
      line = line .. " " .. word
    else
      out[#out + 1] = line
      line = word
    end
    while #line > maxBytes do
      local cut = maxBytes
      while cut > 1 and (line:byte(cut + 1) or 0) >= 128 and (line:byte(cut + 1) or 0) < 192 do
        cut = cut - 1
      end
      out[#out + 1] = line:sub(1, cut)
      line = line:sub(cut + 1)
    end
  end
  if line ~= "" then
    out[#out + 1] = line
  end
  return out
end

-- Sol tık: grup/raid/zindan grubu; sağ tık: guild. Yanlışlıkla gitmesin diye iki tık.
local function sendToGroup(entry, button)
  local channel
  if button == "RightButton" then
    if IsInGuild and IsInGuild() then
      channel = "GUILD"
    end
  elseif IsInRaid and IsInRaid() then
    channel = "RAID"
  elseif IsInGroup and LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
    channel = "INSTANCE_CHAT"
  elseif IsInGroup and IsInGroup() then
    channel = "PARTY"
  end
  if not channel then
    setStatus(button == "RightButton" and L"Bir guild'de değilsin." or L"Grupta değilsin. (Sağ tık: guild'e yaz.)", 1, 0.6, 0.2)
    return
  end
  local key = entry.n .. channel
  if sayArmed ~= key then
    sayArmed = key
    setStatus(L"Cevabı " .. CHANNEL_NAMES[channel] .. L" yazmak için bağlantıya tekrar tıkla.", 1, 0.82, 0)
    C_Timer.After(4, function()
      if sayArmed == key then
        sayArmed = nil
        readyStatus()
      end
    end)
    return
  end
  sayArmed = nil
  local parts = chunks("Claude: " .. plainAnswer(entry.t), 250)
  if #parts > 4 then
    parts = { parts[1], parts[2], parts[3], parts[4] .. " ..." }
  end
  for i, msg in ipairs(parts) do
    C_Timer.After((i - 1) * 0.7, function()
      pcall(SendChat, msg, channel)
    end)
  end
  setStatus(L"Cevap " .. CHANNEL_NAMES[channel] .. L" yazıldı.", 0.45, 0.9, 0.45)
end

-- Uygulama Windows'un Türkçe sesiyle okur (oyunun kendi sesleri arasında Türkçe yok).
local function readAloud(entry)
  if K:VoiceAvailable() and K:SendCommand("oku", plainAnswer(entry.t)) then
    setStatus(L"Uygulama cevabı sesli okuyor. Durdurmak için: \"Sesi durdur\" düğmesi.", 0.55, 0.8, 1)
  else
    setStatus(L"Sesli okuma için uygulamada \"Görünmez gönderim\" kurulu olmalı.", 1, 0.6, 0.2)
  end
end

-- Uygulamanın okumasını keser (elle istenen ya da "Cevapları sesli oku" ile kendiliğinden başlayan).
local function stopSpeech()
  if K:SendCommand("sus", "") then
    setStatus(L"Sesli okuma durduruldu.", 0.8, 0.8, 0.8)
    return true
  end
  setStatus(L"Durdurmak için uygulamada \"Görünmez gönderim\" kurulu olmalı.", 1, 0.6, 0.2)
  return false
end

local function onLink(_, data, _, button)
  local kind, n, extra = tostring(data or ""):match("^addon:claudechat:(%a+):(%d+):(%d+)")
  if not kind then
    return
  end
  local dragged = Feat.dragLink
  if dragged and dragged.data == data and GetTime() - dragged.at < 1 then
    Feat.dragLink = nil -- bu basış sürüklemede zaten tık sayıldı
    return
  end
  if kind == "test" then
    Feat.linkClicked("pencere") -- /ai test
    return
  end
  if kind == "reload" then
    Feat.reload()
    return
  end
  if kind == "barundo" then
    Feat.undoBar()
    return
  end
  if kind == "help" then
    Feat.openHelp(true)
    return
  end
  local entry, entrySession = findEntry(tonumber(n))
  if not entry then
    return
  end
  if kind == "wp" then
    local p = entry.p and entry.p[tonumber(extra)]
    if p then
      if entry.q == nil then
        -- Bu sürümden önceki cevaplar: ilgili görevi cevabın metninden bul.
        entry.q = safe(relatedQuests, nil, entry.t) or {}
      end
      showOnMap(p, entry)
    end
  elseif kind == "quest" then
    local q = entry.q and entry.q[tonumber(extra)]
    if q and selectQuest(q, true) then
      display("sys", "\"" .. q.title .. L"\" seçildi: takipte, haritada açık, yön oku görevin hedefinde.")
    end
  elseif kind == "say" then
    sendToGroup(entry, button)
  elseif kind == "tts" then
    readAloud(entry)
  elseif kind == "macro" then
    local m = entry.m and entry.m[tonumber(extra)]
    if m then
      Feat.makeMacro(m)
    end
  elseif kind == "bar" then
    Feat.placeBar(entry)
  elseif kind == "star" then
    Feat.star(entry, entrySession)
  elseif kind == "tag" then
    Feat.editTags(entry, entrySession)
  elseif kind == "copy" then
    Feat.copy(entry)
  end
end

local function onLinkEnter(_, data)
  local kind = tostring(data or ""):match("^addon:claudechat:(%a+):")
  Feat.overLink = kind and data or nil -- sohbet alanındaki sürükleme bunu tık sayar
  if kind == "say" and not sayArmed then
    setStatus(L"Sol tık: gruba / raide yaz. Sağ tık: guild'e yaz.", 0.8, 0.8, 0.8)
  elseif kind == "wp" then
    setStatus(L"Haritada işaret koyar ve haritayı açar.", 0.8, 0.8, 0.8)
  elseif kind == "macro" then
    setStatus(L"Makroyu oluşturur ve imlece verir: eylem çubuğuna bırak.", 0.8, 0.8, 0.8)
  elseif kind == "bar" then
    setStatus(L"Ana eylem çubuğundaki tuşlara yerleştirir (dövüş dışında). Eski düzen yedeklenir, Geri al ile döner.", 0.8, 0.8, 0.8)
  elseif kind == "barundo" then
    setStatus(L"Son dizilimden önceki eylem çubuğunu geri koyar.", 0.8, 0.8, 0.8)
  elseif kind == "star" then
    setStatus(L"Cevabı yıldızlar (bir daha tık: kaldırır). Hepsi soldaki Yıldızlılar penceresinde.", 0.8, 0.8, 0.8)
  elseif kind == "tag" then
    setStatus(L"Etiket ver (farm, makro, zindan...): Yıldızlılar'da etikete göre süzülür.", 0.8, 0.8, 0.8)
  elseif kind == "copy" then
    setStatus(L"Cevabı seçili hâlde bir kutuda açar: Ctrl+C ile kopyala.", 0.8, 0.8, 0.8)
  elseif kind == "quest" then
    setStatus(L"Görevi seçer: takibe alır, görev defterinde açar, yön okunu ona çevirir.", 0.8, 0.8, 0.8)
  elseif kind == "tts" then
    setStatus(L"Cevabı bilgisayarda sesli okur.", 0.8, 0.8, 0.8)
  elseif kind == "help" then
    setStatus(L"Yardım penceresini açar.", 0.8, 0.8, 0.8)
  elseif kind == "reload" then
    setStatus(L"Arayüzü yeniden yükler (/reload).", 0.8, 0.8, 0.8)
  end
end

local function onLinkLeave(_, data)
  if data and Feat.overLink and data ~= Feat.overLink then
    return -- önceki linkten çıkış yenisine girişten sonra geldi: yeni linkin açıklaması kalsın
  end
  Feat.overLink = nil
  if not sayArmed then
    readyStatus()
  end
end

---------------------------------------------------------------------------
-- Görev ekle ve hazır sorular menüleri
---------------------------------------------------------------------------

local MENU_ROW = 18

local function openMenu(anchor, items)
  if not menu then
    menu = CreateFrame("Frame", "ClaudeChatMenu", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    menu:SetFrameStrata("DIALOG")
    menu:SetClampedToScreen(true)
    menu:EnableMouse(true)
    makeBackdrop(menu, 0.95)
    menu.buttons = {}
    -- Başka bir yere tıklanınca kapan (olay yoksa Escape ya da düğme kapatır).
    pcall(menu.RegisterEvent, menu, "GLOBAL_MOUSE_DOWN")
    menu:SetScript("OnEvent", function(self)
      if self:IsShown() and not self:IsMouseOver() and not (self.anchor and self.anchor:IsMouseOver()) then
        self:Hide()
      end
    end)
    tinsert(UISpecialFrames, "ClaudeChatMenu")
  end
  if menu:IsShown() and menu.anchor == anchor then
    menu:Hide()
    return
  end
  menu.anchor = anchor
  local width = 180
  for i, item in ipairs(items) do
    local b = menu.buttons[i]
    if not b then
      b = CreateFrame("Button", nil, menu)
      b:SetHeight(MENU_ROW)
      b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
      local hl = b:CreateTexture(nil, "HIGHLIGHT")
      hl:SetAllPoints()
      hl:SetColorTexture(1, 1, 1, 0.1)
      b.text = b:CreateFontString(nil, "OVERLAY")
      b.text:SetFontObject(buttonFontHighlight)
      b.text:SetPoint("LEFT", 6, 0)
      b.text:SetJustifyH("LEFT")
      b.text:SetWordWrap(false)
      menu.buttons[i] = b
    end
    b.text:SetWidth(0)
    b.text:SetText(item.text)
    local c = item.color or { 1, 1, 1 }
    b.text:SetTextColor(c[1], c[2], c[3])
    b:SetScript("OnClick", function(_, mouse)
      menu:Hide()
      if item.onClick then
        item.onClick(mouse)
      end
    end)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", 6, -6 - (i - 1) * MENU_ROW)
    b:Show()
    width = math.max(width, b.text:GetStringWidth() + 28)
  end
  for i = #items + 1, #menu.buttons do
    menu.buttons[i]:Hide()
  end
  width = math.min(width, 460)
  for i = 1, #items do
    menu.buttons[i]:SetWidth(width - 12)
    menu.buttons[i].text:SetWidth(width - 24)
  end
  menu:SetSize(width, #items * MENU_ROW + 12)
  menu:ClearAllPoints()
  menu:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 2)
  menu:Show()
end

local GREY = { 0.6, 0.6, 0.6 }

-- Kutunun başına "[Görev: ad]" ya da "[Çanta]" yazar; soru gidince içeriği bağlama eklenir.
-- İngilizce arayüzün işaretleri ("[Quest: ad]", "[Bags]"...) bağlamda Türkçeleriyle aynı.
function Feat.trTokens(raw)
  return (tostring(raw or ""):gsub("%[Quest: ", "[Görev: "):gsub("%[Bags%]", "[Çanta]")
    :gsub("%[Bank%]", "[Banka]"):gsub("%[My characters%]", "[Karakterlerim]"))
end

local function insertToken(token, note)
  if state == "copy" then
    input:SetText("")
    cancelCopy()
  end
  local text = input:GetText() or ""
  if not text:find(token, 1, true) then
    input:SetText(token .. text)
  end
  input:SetFocus()
  input:SetCursorPosition(#input:GetText())
  setStatus(note, 0.55, 0.8, 1)
end

local function insertQuest(q)
  insertToken(L"[Görev: " .. q.title .. "] ", (q.track and L"Takip ettiğin görev eklendi" or L"Görev eklendi")
    .. L": metni ve hedefleri soruyla gider. Sorunu yaz, Enter'a bas.")
end

local function questMenu()
  local items = {
    {
      text = L"Çantanın tamamı",
      onClick = function()
        insertToken(L"[Çanta] ", L"Çanta eklendi: çantadaki bütün eşyalar soruyla gider. Sorunu yaz, Enter'a bas.")
      end,
    },
    {
      text = L"Banka",
      onClick = function()
        insertToken(L"[Banka] ", L"Banka eklendi: bankadaki eşyalar (son açtığında gördüğü hâliyle) soruyla gider.")
      end,
    },
    {
      text = L"Karakterlerim",
      onClick = function()
        insertToken(L"[Karakterlerim] ", L"Karakterlerin eklendi: her karakterin seviyesi, parası, çantası ve bankası soruyla gider.")
      end,
    },
    { text = L"Görevler:", color = GREY },
  }
  -- Takip ettiğin görevler başta ve işaretli (yön oku olan en başta), sonra defterin sırası.
  local quests = safe(questLog) or {}
  local rank = { focus = 1, watch = 2 }
  for i, q in ipairs(quests) do
    q.order, q.track = i, safe(Feat.questTrack, q.id)
  end
  table.sort(quests, function(a, b)
    local ra, rb = rank[a.track] or 3, rank[b.track] or 3
    if ra ~= rb then
      return ra < rb
    end
    return a.order < b.order
  end)
  for i = 1, math.min(#quests, MAX_QUESTS) do
    local q = quests[i]
    -- İşaret başta: uzun görev adı menüde kesilse de görünsün.
    local mark = q.track == "focus" and L"|cffffd200takip ediliyor (ok bunda):|r "
      or q.track == "watch" and L"|cff59e659takip ediliyor:|r " or ""
    items[#items + 1] = {
      text = string.format("%s[%s] %s%s", mark, q.level or "?", q.title, q.done and L"  (teslime hazır)" or ""),
      onClick = function()
        insertQuest(q)
      end,
    }
  end
  if #quests == 0 then
    items[#items + 1] = { text = L"  (görev defterin boş)", color = GREY }
  end
  openMenu(questButton, items)
end

local function quickMenu()
  local items = {}
  for _, q in ipairs(QUICK_QUESTIONS) do
    items[#items + 1] = {
      text = q[1],
      onClick = function()
        ask(q[2])
      end,
    }
  end
  DB.quick = DB.quick or {}
  for i, text in ipairs(DB.quick) do
    items[#items + 1] = {
      text = utf8sub(text, 60),
      color = COLORS.you,
      onClick = function(mouse)
        if mouse == "RightButton" then
          table.remove(DB.quick, i)
          setStatus(L"Hazır soru silindi.")
        else
          ask(text)
        end
      end,
    }
  end
  local typed = state ~= "copy" and clean(input:GetText() or "") or ""
  if typed ~= "" then
    items[#items + 1] = {
      text = L"+ Kutudaki yazıyı hazır soru yap",
      color = { 0.45, 0.9, 0.45 },
      onClick = function()
        table.insert(DB.quick, typed)
        setStatus(L"Hazır sorulara eklendi. Silmek için menüde üstüne sağ tıkla.", 0.45, 0.9, 0.45)
      end,
    }
  elseif #DB.quick == 0 then
    items[#items + 1] = { text = L"(Kutuya bir soru yazıp buradan kendi hazır sorunu ekleyebilirsin)", color = GREY }
  else
    items[#items + 1] = { text = L"(Kendi sorunu silmek için üstüne sağ tıkla)", color = GREY }
  end
  openMenu(quickButton, items)
end

---------------------------------------------------------------------------
-- Akıllı öneriler: oyunda bir şey olunca hazır soru önerilir (kendiliğinden sorulmaz)
---------------------------------------------------------------------------

local offers = {} -- en yenisi başta
local offerBar, offerText, minimapDot
local MAX_OFFERS = 5

local function updateOfferBar()
  if not offerBar then
    return
  end
  local o = offers[1]
  -- Şerit açılıp kapanınca mesaj alanı kısalıp uzar: en alttaysa en altta kalsın.
  local bottom = Feat.atBottom()
  if not o or DB.offers == false then
    offerBar:Hide()
    messages:SetPoint("BOTTOMRIGHT", toolbar, "TOPRIGHT", -2, 4)
    if minimapDot then
      minimapDot:Hide()
    end
    Feat.follow(bottom)
    Feat.updateMini()
    return
  end
  local more = #offers > 1 and string.format("  |cff999999(+%d)|r", #offers - 1) or ""
  offerText:SetText(o.text .. more)
  offerBar:Show()
  messages:SetPoint("BOTTOMRIGHT", offerBar, "TOPRIGHT", -2, 4)
  if minimapDot then
    minimapDot:SetShown(not frame:IsShown())
  end
  Feat.follow(bottom)
  Feat.updateMini()
end

-- key: aynı öneri ikinci kez gelirse eskisinin yerine geçer.
-- extra: soruyla bağlama eklenecek bilgi. run: soru sormak yerine çalışır (ör. zindan kartı).
local function offer(key, text, question, extra, run)
  if DB.offers == false then
    return
  end
  for i = #offers, 1, -1 do
    if offers[i].key == key then
      table.remove(offers, i)
    end
  end
  table.insert(offers, 1, { key = key, text = text, question = question, extra = extra, run = run })
  while #offers > MAX_OFFERS do
    table.remove(offers)
  end
  updateOfferBar()
end

local function dropOffers(prefix)
  for i = #offers, 1, -1 do
    if offers[i].key:find(prefix, 1, true) == 1 then
      table.remove(offers, i)
    end
  end
  updateOfferBar()
end

local function offerAsk()
  local o = table.remove(offers, 1)
  updateOfferBar()
  if o then
    if o.run then
      o.run()
      return
    end
    Death.armed = o.key == "death" or nil -- ölüm önerisi: ölüm kaydı soruya eklenir
    Feat.extra = o.extra
    ask(o.question)
  end
end

local function offerDismiss()
  table.remove(offers, 1)
  updateOfferBar()
end

local function questTitle(questID)
  if not questID then
    return nil
  end
  if C_QuestLog and C_QuestLog.GetTitleForQuestID then
    local title = plain(C_QuestLog.GetTitleForQuestID(questID))
    if title and title ~= "" then
      return title
    end
  end
  for _, q in ipairs(safe(questLog) or {}) do
    if q.id == questID then
      return q.title
    end
  end
end

-- Görev hedefleri yeni bittiyse ("teslime hazır") öner. İlk çağrı yalnız durumu kaydeder.
local questDone
local function snapshotQuests()
  local now = {}
  for _, q in ipairs(safe(questLog) or {}) do
    if q.id then
      now[q.id] = q.done and true or false
      if questDone and q.done and questDone[q.id] == false then
        journal(string.format(L"'%s' görevinin hedeflerini bitirdi", q.title))
        offer(
          "done" .. q.id,
          q.title .. L" bitti: nereye teslim edeceğim?",
          L"[Görev: " .. q.title .. L"] Bu görevin hedeflerini bitirdim. Kime, nereye teslim edeceğim? Yönü ve mesafeyi söyle."
        )
      end
    end
  end
  questDone = now
end

local lastZone, lastInstance, lastDeathOffer

local function markSeen(zone)
  DB.seenZones = DB.seenZones or {}
  local key = charKey()
  DB.seenZones[key] = DB.seenZones[key] or {}
  local seen = DB.seenZones[key][zone]
  DB.seenZones[key][zone] = true
  return seen
end

-- initial: oyuna girişte bulunulan bölge öneri doğurmaz, yalnız kaydedilir.
local function checkPlace(initial)
  local zone = plain(GetRealZoneText()) or ""
  if zone == "" then
    return
  end
  local inInstance, instanceType = IsInInstance()
  if inInstance and (instanceType == "party" or instanceType == "raid") then
    local name = (GetInstanceInfo and plain(GetInstanceInfo())) or zone
    if lastInstance ~= name then
      lastInstance = name
      journal(string.format(L"%s zindanına girdi", name))
      -- Zindan kartı: bosslar, tuzaklar, ganimet; bir kez hazırlanır, sonra hemen açılır.
      offer(
        "instance" .. name,
        name .. L": zindan kartını aç (bosslar, tuzaklar, ganimet)",
        nil,
        nil,
        function()
          Feat.card(name)
        end
      )
    end
    return
  end
  lastInstance = nil
  if lastZone == zone then
    return
  end
  lastZone = zone
  local seenBefore = markSeen(zone)
  if initial then
    return
  end
  journal(string.format(L"%s bölgesine girdi", zone))
  if not seenBefore then
    offer(
      "zone" .. zone,
      L"Yeni bölge: " .. zone .. L". Burada ne yapayım?",
      string.format(L"%s bölgesine ilk kez geldim. Seviyeme uygun burada hangi görevler, önemli NPC'ler, uçuş noktası ve tehlikeli yerler var?", zone)
    )
  end
end

local snapshotQueued
local function onGameEvent(event, ...)
  if event == "PLAYER_LEVEL_UP" then
    local level = tostring((...) or "?")
    journal(string.format(L"seviye %s oldu", level))
    C_Timer.After(1, function()
      safe(Remind.check) -- UnitLevel bir an sonra güncellenir
    end)
    offer(
      "level" .. level,
      L"Seviye " .. level .. L" oldun: ne öğrenmeliyim, nerede kasmalıyım?",
      string.format(L"%s. seviyeye geldim. Sınıfım için bu seviyede hangi yetenek ve büyüleri öğrenmeliyim, en yakın eğitmen nerede? Harcanmamış yetenek puanım varsa nereye vermeliyim? Bu seviyede nerede kasmalıyım?", level)
    )
  elseif event == "QUEST_ACCEPTED" then
    -- Classic: (defter sırası, görev id); yeni sürümler: (görev id)
    local a, b = ...
    local questID = b or a
    C_Timer.After(0.5, function()
      local title = questTitle(questID)
      if title then
        journal(string.format(L"'%s' görevini aldı", title))
        offer(
          "quest" .. questID,
          L"Yeni görev: " .. title .. L". Nasıl yapılır?",
          L"[Görev: " .. title .. L"] Bu görevi yeni aldım. Nasıl yapılır, nereye gitmeliyim, nelere dikkat etmeliyim?"
        )
      end
    end)
  elseif event == "QUEST_TURNED_IN" then
    local questID = ...
    journal(string.format(L"'%s' görevini teslim etti", questTitle(questID) or string.format(L"görev %s", tostring(questID))))
    safe(Guide.turnedIn, questID)
    dropOffers("done" .. tostring(questID))
    dropOffers("quest" .. tostring(questID))
  elseif event == "QUEST_LOG_UPDATE" then
    if not snapshotQueued then
      snapshotQueued = true
      C_Timer.After(1, function()
        snapshotQueued = false
        safe(snapshotQuests)
      end)
    end
  elseif event == "PLAYER_DEAD" then
    safe(Death.snapshot) -- son hasarlar ve ölüm anındaki durum ("neden öldüm?" için)
    local target = UnitExists("target") and plain(UnitName("target"))
    local where = plain(GetRealZoneText()) or "?"
    journal(target and string.format(L"öldü (%s, hedefi %s)", where, target) or string.format(L"öldü (%s)", where))
    if not lastDeathOffer or GetTime() - lastDeathOffer > 120 then
      lastDeathOffer = GetTime()
      offer(
        "death",
        L"Öldün: neden olabilir, nasıl kaçınırım?",
        L"Az önce öldüm (son olaylara ve bağlama bak). Neden olmuş olabilir, bir dahaki sefere nelere dikkat etmeliyim? Cesedime dönmek ya da ruh şifacısı için ne yapmalıyım?"
      )
    end
  elseif event == "ZONE_CHANGED_NEW_AREA" then
    C_Timer.After(1, function()
      safe(checkPlace, false)
      safe(Remind.check)
    end)
  elseif event == "PLAYER_ENTERING_WORLD" then
    C_Timer.After(2, function()
      safe(checkPlace, lastZone == nil)
    end)
  end
end

local function startOffers()
  local f = CreateFrame("Frame")
  for _, e in ipairs({
    "PLAYER_LEVEL_UP", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE",
    "PLAYER_DEAD", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD",
  }) do
    pcall(f.RegisterEvent, f, e)
  end
  f:SetScript("OnEvent", function(_, event, ...)
    safe(onGameEvent, event, ...)
  end)
  C_Timer.After(2, function()
    safe(snapshotQuests) -- başlangıç durumu: girişte "bitti" önerisi çıkmasın
    safe(checkPlace, true)
  end)
end

---------------------------------------------------------------------------
-- Çeviri: gelen sohbet satırlarının yanına [Çevir]; cevap aynı sohbet penceresine
-- yazılır. /cevir <Türkçe> İngilizcesini verir, [Sohbete yaz] onu yazma kutusuna koyar.
---------------------------------------------------------------------------

Tr.GROUP = {
  CHAT_MSG_WHISPER = true,
  CHAT_MSG_BN_WHISPER = true,
  CHAT_MSG_PARTY = true,
  CHAT_MSG_PARTY_LEADER = true,
  CHAT_MSG_RAID = true,
  CHAT_MSG_RAID_LEADER = true,
  CHAT_MSG_RAID_WARNING = true,
  CHAT_MSG_INSTANCE_CHAT = true,
  CHAT_MSG_INSTANCE_CHAT_LEADER = true,
  CHAT_MSG_GUILD = true,
  CHAT_MSG_OFFICER = true,
}
Tr.PUBLIC = { CHAT_MSG_SAY = true, CHAT_MSG_YELL = true, CHAT_MSG_CHANNEL = true }
Tr.MODE_TEXT = { group = "Fısıltı, grup, guild", all = "Bütün kanallar", off = "Kapalı" }
Tr.NEXT = { group = "all", all = "off", off = "group" }

function Tr.mode()
  return Tr.MODE_TEXT[DB.translate or ""] and DB.translate or "group"
end

-- Oyuncunun baktığı sohbet penceresine yazar.
function Tr.print(text)
  local f = SELECTED_CHAT_FRAME or DEFAULT_CHAT_FRAME
  if f then
    f:AddMessage("|cffd97757Claude|r " .. text, 0.9, 0.9, 0.9)
  end
end

function Tr.oneLine(text)
  local t = tostring(text or ""):gsub("%s*\n+%s*", "  ")
  return strtrim(t)
end

function Tr.link(kind, n, label)
  return string.format("%s|Haddon:claudechat:%s:%d:0|h[%s]|h|r", LINK_COLOR, kind, n, label)
end

-- Sohbet süzgeci: false = mesaj gösterilsin; ikinci değer mesajın yeni hâli.
function Tr.filter(_, event, msg, author, ...)
  local mode = Tr.mode()
  if mode == "off" or not (Tr.GROUP[event] or (mode == "all" and Tr.PUBLIC[event])) then
    return false
  end
  if issecretvalue and (issecretvalue(msg) or issecretvalue(author)) then
    return false -- dövüşte gizli tutulan mesaj: dokunma
  end
  if type(msg) ~= "string" or type(author) ~= "string" or not msg:find("%a%a") or msg:find("claudechat:", 1, true) then
    return false
  end
  local me = UnitName("player")
  if me and (author == me or author:match("^[^%-]+") == me) then
    return false
  end
  local lineID = select(9, ...)
  local id = not (issecretvalue and issecretvalue(lineID)) and tonumber(lineID) or nil
  if not id then
    Tr.seq = (Tr.seq or 0) + 1
    id = 900000000 + Tr.seq
  end
  if not Tr.lines[id] then
    Tr.lines[id] = { text = msg, author = author }
    Tr.order[#Tr.order + 1] = id
    if #Tr.order > 300 then
      Tr.lines[table.remove(Tr.order, 1)] = nil
    end
  end
  Tr.last = id
  return false, msg .. "  " .. Tr.link("tr", id, L"Çevir"), author, ...
end

function Tr.translate(id)
  local line = Tr.lines[id]
  if not line then
    Tr.print(L"bu mesaj artık hatırlanmıyor.")
    return
  end
  if line.busy then
    return
  end
  line.busy = true
  -- Battle.net arkadaşının adı addon'lara yalnız |K...|k koduyla gelir: uygulamaya gitmez,
  -- sohbete kod olarak yazılır (oyun onu adla gösterir).
  local bn = line.author:find("|K", 1, true)
  Side.ask("tr", clean(line.text), { from = bn and "" or clean(line.author) }, { author = bn and line.author or clean(line.author), id = id })
end

function Tr.toEnglish(text)
  text = clean(text)
  if text == "" then
    if Tr.last then
      Tr.translate(Tr.last) -- /cevir tek başına: son gelen mesajı çevir
    else
      Tr.print(L"/cevir <Türkçe metin> İngilizcesini verir. Gelen mesajların yanındaki [Çevir] Türkçeye çevirir.")
    end
    return
  end
  Tr.print(L"|cff8a8a8açevriliyor: " .. text .. "|r")
  Side.ask("tren", text)
end

-- Sohbet penceresindeki bağlantılar (iki kancadan da gelebilir: bir kez işle).
function Tr.click(link)
  local kind, n = tostring(link or ""):match("^addon:claudechat:(%a+):(%d+)")
  if kind ~= "tr" and kind ~= "trw" and kind ~= "tt" and kind ~= "rl" then
    return
  end
  local now = GetTime()
  if Tr.clicked == link and Tr.clickedAt == now then
    return
  end
  Tr.clicked, Tr.clickedAt = link, now
  n = tonumber(n)
  if kind == "tt" then
    Feat.linkClicked("sohbet") -- /ai test
  elseif kind == "rl" then
    Feat.reload() -- posta kutuları bitti
  elseif kind == "tr" then
    Tr.translate(n)
  else
    local text = Tr.results[n]
    local open = ChatFrame_OpenChat or (ChatFrameUtil and ChatFrameUtil.OpenChat)
    if text and open then
      pcall(open, text)
    end
  end
end

Side.handlers.tr = function(data, a, text)
  local line = Tr.lines[data.id]
  if line then
    line.busy = nil
  end
  -- Başka addon'lar (Whispers) çeviriyi sohbet satırının numarasıyla alır, sohbete yazılanı
  -- ayrıştırmaları gerekmez: EventRegistry "ClaudeChat.Translation" (numara, başarılı mı, metin).
  if EventRegistry and EventRegistry.TriggerEvent then
    pcall(EventRegistry.TriggerEvent, EventRegistry, "ClaudeChat.Translation", data.id, a.ok ~= false, Tr.oneLine(text))
  end
  if a.ok == false then
    Tr.print(L"çeviri olmadı: " .. Tr.oneLine(text))
    return
  end
  local who = tostring(data.author or ""):match("^[^%-]+") or "?"
  Tr.print("|cff8a8a8a" .. who .. ":|r " .. Tr.oneLine(text))
end

Side.handlers.tren = function(_, a, text)
  if a.ok == false then
    Tr.print(L"çeviri olmadı: " .. Tr.oneLine(text))
    return
  end
  text = Tr.oneLine(text)
  Tr.counter = Tr.counter + 1
  Tr.results[Tr.counter] = (text:gsub("||", "|"))
  Tr.print(L"İngilizcesi: " .. text .. "  " .. Tr.link("trw", Tr.counter, L"Sohbete yaz"))
end

function Tr.install()
  if Tr.installed then
    return
  end
  Tr.installed = true
  local add = ChatFrame_AddMessageEventFilter or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
  if add then
    for event in pairs(Tr.GROUP) do
      pcall(add, event, Tr.filter)
    end
    for event in pairs(Tr.PUBLIC) do
      pcall(add, event, Tr.filter)
    end
  end
  if EventRegistry and EventRegistry.RegisterCallback then
    pcall(EventRegistry.RegisterCallback, EventRegistry, "SetItemRef", function(_, link)
      Tr.click(link)
    end, Tr)
  end
  if SetItemRef then
    pcall(hooksecurefunc, "SetItemRef", function(link)
      Tr.click(link)
    end)
  end
end

SLASH_CLAUDECEVIR1 = "/cevir"
SlashCmdList.CLAUDECEVIR = function(msg)
  Tr.toEnglish(msg)
end

---------------------------------------------------------------------------
-- Rehber modu: "Rehber: ..." diye başlayan soru adım listesi ister. Adımlar
-- ekranın kenarındaki küçük listede durur; görevli adım teslim edilince işaretlenir.
---------------------------------------------------------------------------

function Guide.wanted(question)
  local l = tostring(question or ""):lower()
  if l:find("^%s*rehber") or l:find("^%s*guide") then
    return true
  end
  return nil
end

function Guide.load(steps)
  local list = {}
  for _, s in ipairs(steps) do
    if type(s) == "table" and type(s.t) == "string" and s.t ~= "" and #list < 12 then
      local hasMap = type(s.map) == "string" and s.map ~= "" and tonumber(s.x) and tonumber(s.y)
      list[#list + 1] = {
        t = s.t,
        map = hasMap and s.map or nil,
        x = hasMap and tonumber(s.x) or nil,
        y = hasMap and tonumber(s.y) or nil,
        quest = type(s.quest) == "string" and s.quest ~= "" and s.quest or nil,
      }
    end
  end
  if #list == 0 then
    return
  end
  DB.guide = { steps = list, at = time(), c = charKey() }
  DB.guideHidden = nil
  Guide.refresh()
  display("sys", L"Rehber hazır: " .. #list .. L" adım ekranın sağında. Adıma tıkla: haritada göster. Sağ tık: yapıldı / geri al.")
end

function Guide.build()
  local f = CreateFrame("Frame", "ClaudeChatGuide", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  Guide.frame = f
  f:SetSize(276, 60)
  local pos = DB.guidePos
  if pos then
    f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
  else
    f:SetPoint("RIGHT", UIParent, "RIGHT", -60, 80)
  end
  f:SetFrameStrata("MEDIUM")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    self:SetUserPlaced(false)
    local point, _, relPoint, x, y = self:GetPoint(1)
    DB.guidePos = { point, relPoint, x, y }
  end)
  makeBackdrop(f, 0.75)
  f.title = f:CreateFontString(nil, "OVERLAY")
  f.title:SetFontObject(buttonFontHighlight)
  f.title:SetPoint("TOPLEFT", 12, -10)
  local close = makeButton(f, "x", 22, function()
    DB.guideHidden = true
    f:Hide()
  end)
  close:SetPoint("TOPRIGHT", -6, -6)
  local finish = makeButton(f, L"Bitir", 48, function()
    DB.guide = nil
    f:Hide()
  end)
  finish:SetPoint("RIGHT", close, "LEFT", -2, 0)
  f.rows = {}
end

function Guide.row(i)
  local f = Guide.frame
  if f.rows[i] then
    return f.rows[i]
  end
  local r = CreateFrame("Button", nil, f)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  r.text = r:CreateFontString(nil, "OVERLAY")
  r.text:SetFontObject(chatFont)
  r.text:SetPoint("TOPLEFT", 0, 0)
  r.text:SetWidth(250)
  r.text:SetJustifyH("LEFT")
  local hl = r:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.07)
  r:SetScript("OnClick", function(self, button)
    Guide.click(self.index, button)
  end)
  f.rows[i] = r
  return r
end

function Guide.refresh()
  local g = DB.guide
  if not g or DB.guideHidden or g.c ~= charKey() then
    if Guide.frame then
      Guide.frame:Hide()
    end
    return
  end
  if not Guide.frame then
    Guide.build()
  end
  local f = Guide.frame
  local done, nextIndex = 0, nil
  for i, s in ipairs(g.steps) do
    if s.done then
      done = done + 1
    elseif not nextIndex then
      nextIndex = i
    end
  end
  f.title:SetText(string.format(L"Rehber  %d / %d", done, #g.steps))
  local y = -34
  for i, s in ipairs(g.steps) do
    local r = Guide.row(i)
    r.index = i
    local where = s.map and string.format("  |cff6fb6ff(%s %.0f, %.0f)|r", s.map, s.x, s.y) or ""
    if s.done then
      r.text:SetText("|cff777777" .. i .. ". " .. s.t .. L"  (yapıldı)|r")
    elseif i == nextIndex then
      r.text:SetText("|cffffd200» " .. i .. ". " .. s.t .. "|r" .. where)
    else
      r.text:SetText(i .. ". " .. s.t .. where)
    end
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", 12, y)
    local h = math.max(14, (r.text:GetStringHeight() or 12) + 4)
    r:SetSize(250, h)
    r:Show()
    y = y - h - 3
  end
  for i = #g.steps + 1, #f.rows do
    f.rows[i]:Hide()
  end
  f:SetHeight(-y + 8)
  f:Show()
end

function Guide.click(i, button)
  local g = DB.guide
  local s = g and g.steps[i]
  if not s then
    return
  end
  if button == "RightButton" then
    s.done = not s.done
    Guide.refresh()
    return
  end
  if s.map then
    showOnMap({ map = s.map, x = s.x, y = s.y, label = s.t }, nil)
  end
  if s.quest then
    for _, q in ipairs(safe(questLog) or {}) do
      if q.title == s.quest then
        selectQuest({ id = q.id, title = q.title }, not s.map)
        break
      end
    end
  end
end

function Guide.turnedIn(questID)
  local g = DB.guide
  local title = questTitle(questID)
  if not (g and title) then
    return
  end
  local changed = false
  for _, s in ipairs(g.steps) do
    if not s.done and s.quest == title then
      s.done = true
      changed = true
    end
  end
  if changed then
    Guide.refresh()
  end
end

function Guide.command(arg)
  if arg ~= "" then
    ask(L"Rehber: " .. arg)
    return
  end
  if not DB.guide then
    display("sys", L"Henüz rehber yok. Örnek: /ai rehber 15. seviyeye kadar plan  (ya da kutuya \"Rehber: ...\" yaz)")
    frame:Show()
    return
  end
  DB.guideHidden = (Guide.frame and Guide.frame:IsShown()) or nil
  Guide.refresh()
end

---------------------------------------------------------------------------
-- Hatırlatıcılar: oyuncu isteyince Claude "@hatirlat" satırı ekler, uygulama onu
-- ayırır; addon seviye, bölge ya da süre gelince ekranda ve sohbette hatırlatır.
---------------------------------------------------------------------------

Remind.WHEN = { level = "seviye %s olunca", zone = "%s bölgesine girince", time = "%s dakika sonra" }

function Remind.list()
  DB.reminders = DB.reminders or {}
  return DB.reminders
end

function Remind.describe(r)
  return string.format(Remind.WHEN[r.when] or "%s", tostring(r.v)) .. ": " .. r.t
end

function Remind.add(items)
  local list = Remind.list()
  for _, r in ipairs(items) do
    if type(r) == "table" and Remind.WHEN[r.when] and type(r.t) == "string" and r.v ~= nil and #list < 30 then
      local item = { when = r.when, v = tostring(r.v), t = r.t, c = charKey(), at = time() }
      if r.when == "time" then
        item.due = time() + (tonumber(r.v) or 0) * 60
      end
      list[#list + 1] = item
      display("sys", L"Hatırlatma kuruldu: " .. Remind.describe(item))
    end
  end
  Remind.check()
end

function Remind.due(r)
  if r.c ~= charKey() then
    return false
  end
  if r.when == "level" then
    return (UnitLevel("player") or 0) >= (tonumber(r.v) or 999)
  elseif r.when == "zone" then
    local want = r.v:lower()
    local zone = ((GetRealZoneText and GetRealZoneText()) or ""):lower()
    local sub = ((GetSubZoneText and GetSubZoneText()) or ""):lower()
    return want ~= "" and (zone == want or sub == want)
  elseif r.when == "time" then
    return time() >= (r.due or 0)
  end
  return false
end

function Remind.fire(r)
  local text = L"Hatırlatma: " .. r.t
  Tr.print("|cffffd200" .. text .. "|r")
  if UIErrorsFrame then
    pcall(UIErrorsFrame.AddMessage, UIErrorsFrame, text, 1, 0.82, 0)
  end
  if SOUNDKIT and SOUNDKIT.RAID_WARNING then
    pcall(PlaySound, SOUNDKIT.RAID_WARNING)
  end
  display("sys", text)
end

function Remind.check()
  local list = Remind.list()
  for i = #list, 1, -1 do
    if Remind.due(list[i]) then
      Remind.fire(table.remove(list, i))
    end
  end
end

function Remind.start()
  C_Timer.After(5, function()
    safe(Remind.check)
  end)
  C_Timer.NewTicker(20, function()
    safe(Remind.check)
  end)
end

function Remind.command(arg)
  local list = Remind.list()
  if arg == "sil" or arg == "delete" or arg == "clear" then
    for i = #list, 1, -1 do
      if list[i].c == charKey() then
        table.remove(list, i)
      end
    end
    print(TITLE .. L": hatırlatmalar silindi.")
    return
  end
  local n = 0
  for _, r in ipairs(list) do
    if r.c == charKey() then
      n = n + 1
      print(TITLE .. L" hatırlatma " .. n .. ": " .. Remind.describe(r))
    end
  end
  if n == 0 then
    print(TITLE .. L": hatırlatma yok. Sohbete \"20 olunca bana mount almayı hatırlat\" gibi yazabilirsin.")
  else
    print(L"Hepsini silmek için: /ai hatirlat sil")
  end
end

---------------------------------------------------------------------------
-- Ölüm analizi: oyuncuya gelen son hasarlar (dövüş kaydı addon'lara açıksa) ve
-- ölüm anındaki durum. "Neden öldüm?" sorusuna (ölüm önerisi dahil) eklenir.
---------------------------------------------------------------------------

Death.hits = {}
Death.WINDOW = 12 -- saniye

local function secret(...)
  if not issecretvalue then
    return false
  end
  for i = 1, select("#", ...) do
    if issecretvalue((select(i, ...))) then
      return true
    end
  end
  return false
end

function Death.onCombatLog()
  local _, sub, _, _, srcName, _, _, destGUID = CombatLogGetCurrentEventInfo()
  if secret(sub, destGUID) or destGUID ~= Death.guid then
    return
  end
  local spell, amount, overkill
  if sub == "SWING_DAMAGE" then
    amount, overkill = select(12, CombatLogGetCurrentEventInfo())
    spell = L"Vuruş"
  elseif sub == "SPELL_DAMAGE" or sub == "SPELL_PERIODIC_DAMAGE" or sub == "RANGE_DAMAGE" then
    local _, name, _, a, o = select(12, CombatLogGetCurrentEventInfo())
    spell, amount, overkill = name, a, o
  elseif sub == "ENVIRONMENTAL_DAMAGE" then
    local env, a = select(12, CombatLogGetCurrentEventInfo())
    spell, amount = tostring(env) .. L" (çevre)", a
  else
    return
  end
  if secret(srcName, spell, amount, overkill) then
    return
  end
  local hits = Death.hits
  hits[#hits + 1] = { at = GetTime(), src = srcName or "?", spell = spell or "?", amount = tonumber(amount) or 0, over = tonumber(overkill) or 0 }
  if #hits > 40 then
    table.remove(hits, 1)
  end
end

function Death.start()
  Death.guid = UnitGUID and UnitGUID("player")
  if not CombatLogGetCurrentEventInfo or secret(Death.guid) then
    return
  end
  local f = CreateFrame("Frame")
  if pcall(f.RegisterEvent, f, "COMBAT_LOG_EVENT_UNFILTERED") then
    f:SetScript("OnEvent", function()
      Death.events = (Death.events or 0) + 1 -- /ai test: dövüş kaydı gerçekten geliyor mu
      pcall(Death.onCombatLog)
    end)
    Death.logging = true
  end
end

local function number(fn, unit)
  local ok, v = pcall(fn, unit)
  if ok and type(v) == "number" and not secret(v) then
    return v
  end
end

function Death.snapshot()
  local now = GetTime()
  local lines, total, last = {}, 0, nil
  for _, h in ipairs(Death.hits) do
    if now - h.at <= Death.WINDOW then
      lines[#lines + 1] = string.format(L"-%.1f sn: %s, %s, %d hasar%s", now - h.at, h.src, h.spell, h.amount, h.over > 0 and string.format(L" (fazlası %d)", h.over) or "")
      total = total + h.amount
      last = h
    end
  end
  wipe(Death.hits)
  local parts = {}
  if last then
    parts[#parts + 1] = string.format(L"Son %d saniyede aldığı hasar (toplam %d):\n%s", Death.WINDOW, total, table.concat(lines, "\n"))
    parts[#parts + 1] = L"Son darbe: " .. last.spell .. " (" .. last.src .. ")"
  elseif Death.logging then
    parts[#parts + 1] = L"Dövüş kaydında son saniyelerde oyuncuya hasar yok (düşme ya da kaydedilmeyen hasar olabilir)."
  else
    parts[#parts + 1] = L"Bu oyun sürümünde dövüş kaydı addon'lara kapalı: hasar ayrıntısı yok."
  end
  local maxHp = number(UnitHealthMax, "player")
  if maxHp then
    parts[#parts + 1] = L"Oyuncunun en yüksek canı: " .. maxHp
  end
  if UnitExists("target") then
    local name = plain(UnitName("target")) or "?"
    local level = number(UnitLevel, "target")
    local kind = UnitClassification and UnitClassification("target")
    local hp, hpMax = number(UnitHealth, "target"), number(UnitHealthMax, "target")
    parts[#parts + 1] = string.format(
      L"Ölürken hedefi: %s, seviye %s%s%s",
      name,
      level and level > 0 and tostring(level) or "??",
      (kind and kind ~= "normal" and not secret(kind)) and (", " .. kind) or "",
      (hp and hpMax and hpMax > 0) and string.format(L", canı %%%d", math.floor(hp / hpMax * 100 + 0.5)) or ""
    )
  end
  if IsInGroup and IsInGroup() then
    parts[#parts + 1] = string.format(L"Grupta (%s kişi).", tostring(GetNumGroupMembers and GetNumGroupMembers() or "?"))
  else
    parts[#parts + 1] = L"Yalnız."
  end
  Death.last = { at = time(), text = table.concat(parts, "\n") }
end

-- Son 10 dakikadaki ölümün kaydı; soru ölümle ilgiliyse (ya da ölüm önerisinden
-- geliyorsa) bir kez verilir.
function Death.use(question)
  local d = Death.last
  local armed = Death.armed
  Death.armed = nil
  if not d or time() - d.at > 600 then
    return nil
  end
  local q = tostring(question or "")
  if armed or q:find("öldüm") or q:find("Öldüm") or q:find("ölüm") or q:lower():find("died") or q:lower():find("death") then
    Death.last = nil
    return d.text
  end
end

---------------------------------------------------------------------------
-- Vazgeç: açık sohbette bekleyen soruyu iptal eder. Uygulama Claude'u durdurur
-- ve zili yine çalar (sıradaki cevaplar kaymasın); gelen cevap gösterilmez.
-- Bilgisayarda aç: hafızası açık sohbetin Claude oturumunun bir kopyası
-- bilgisayarda Claude Code'da açılır (oyundaki sohbet ayrı sürer).
---------------------------------------------------------------------------

function Side.current()
  local session = currentSession()
  local bestId, best
  for id, p in pairs(DB.pending) do
    if session and p.session == session.id and not p.late and not p.canceled and not p.kind then
      if not best or (p.at or 0) > (best.at or 0) then
        bestId, best = id, p
      end
    end
  end
  return bestId, best
end

function Side.cancel()
  local id, p = Side.current()
  if not id then
    display("sys", L"Bu sohbette bekleyen soru yok.")
    return
  end
  if state == "copy" and copyId == id then
    cancelCopy() -- henüz uygulamaya gitmedi
    return
  end
  p.canceled = true
  K:SendCommand("iptal", id)
  record(currentSession(), "sys", L"Soru iptal edildi.")
  if state == "waiting" and not Side.current() then
    state = "idle"
  end
  readyStatus()
  refreshList()
end

function Side.openOnPC()
  local session = currentSession()
  if not session.mem then
    display("sys", L"Bu sohbetin hafızası kapalı: bilgisayarda açılacak bir Claude oturumu yok.")
    return
  end
  K:SendCommand("ac", session.cid)
  display("sys", L"Bu sohbetin bir kopyası bilgisayarda Claude Code'da açılıyor (oyundaki sohbet ayrı devam eder).")
end

---------------------------------------------------------------------------
-- 0.6: sınama (/ai test), kaldığın yer, makro, banka ve karakter kaydı,
-- zindan kartı, pencere kapalıyken bildirim, cevabı kopyala, takipteki görev.
-- (Banka ve karakter dökümü oyun bağlamı bloğunda: Feat.bankText, Feat.altsText.)
---------------------------------------------------------------------------

do

-- Küçük, sürüklenebilir pencere; yeri DB[posKey]'de kalır, Esc kapatır.
function Feat.panel(name, w, h, posKey, point)
  local f = CreateFrame("Frame", name, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  f:SetSize(w, h)
  local pos = DB[posKey]
  if pos then
    f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
  else
    f:SetPoint(point[1], UIParent, point[2], point[3], point[4])
  end
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    self:SetUserPlaced(false)
    local p, _, rel, x, y = self:GetPoint(1)
    DB[posKey] = { p, rel, x, y }
  end)
  makeBackdrop(f, 0.88)
  f.title = f:CreateFontString(nil, "OVERLAY")
  f.title:SetFontObject(buttonFontHighlight)
  f.title:SetPoint("TOPLEFT", 12, -11)
  f.title:SetJustifyH("LEFT")
  f.title:SetWordWrap(false)
  f.close = makeButton(f, "x", 22, function()
    f:Hide()
  end)
  f.close:SetPoint("TOPRIGHT", -6, -6)
  tinsert(UISpecialFrames, name)
  return f
end

-- Sınama ----------------------------------------------------------------

local function addonPresent(name)
  local info = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo
  if not info then
    return nil
  end
  local ok, n, _, _, _, reason = pcall(info, name)
  return ok and n ~= nil and reason ~= "MISSING"
end

-- Oyunda çalışıp çalışmadığı ancak burada görülebilen şeyleri dener; sonucu
-- pencereye yazar ve uygulamaya gönderir (%APPDATA%\ClaudeChat\game-test.txt).
function Feat.selfTest()
  frame:Show()
  showChat()
  local list = {}
  local function add(ok, name, detail)
    list[#list + 1] = { ok = ok, name = name, detail = tostring(detail or "") }
  end
  local build, _, _, iface = GetBuildInfo()
  add("info", L"Sürüm", string.format(L"addon %s, oyun %s (arayüz %s), dil %s", VERSION, tostring(build), tostring(iface),
    tostring(GetLocale and GetLocale())))
  local voice = K:FindVoice() ~= nil
  add(voice and not K.voiceBroken, L"Görünmez ses", not voice and L"kurulu değil: uygulamada \"Görünmez gönderim\"i kur (yedek: Ctrl+C)"
    or K.voiceBroken and L"kurulu ama bu oturumda gönderemedi (/reload sıfırlar)" or L"kurulu")
  add(K.soundOK and true or false, L"Oyun sesi (zil)", K.soundOK and L"açık" or L"kapalı: cevaplar zilsiz, geç gelir")
  local appState = K:AppState()
  add(appState == "ready", L"Uygulama", appState)
  local slots = addonPresent("ClaudeChat_S01")
  local all = addonPresent(string.format("ClaudeChat_S%02d", K.SLOTS))
  add(slots and all and true or false, L"Posta kutuları", string.format(L"%s, bu oturumda kullanılan %d/%d",
    not slots and L"yok: uygulamada Addon'u kur, oyunu yeniden başlat"
      or not all and L"eksik (eski kurulum): uygulamada Addon'u kur ya da oyunu tamamen kapatıp aç" or L"kurulu",
    K.usedSlots or 0, K.SLOTS))
  local ctx = safe(buildContext, "")
  add(ctx ~= nil and #ctx > 0, L"Oyun bağlamı", ctx and (#ctx .. L" karakter") or L"okunamadı")
  local quests = safe(questLog)
  add(quests ~= nil, L"Görev defteri", quests and (#quests .. L" görev") or L"okunamadı")
  local _, kinds = safe(Feat.containers, Feat.bagIDs(), true)
  add(kinds ~= nil, L"Çanta", kinds and (kinds .. L" çeşit eşya") or L"okunamadı")
  local _, spells = safe(Feat.spellbook)
  add((spells or 0) > 0, L"Yetenek kitabı", spells and (spells .. L" büyü") or L"okunamadı")
  local own, shared = Feat.bankIDs()
  local inv = (DB.inv or {})[charKey()]
  add("info", L"Banka", string.format(L"%d kap%s; %s", #own, #shared > 0 and (L", hesap bankası " .. #shared .. L" sekme") or "",
    Feat.bankOpen and L"şu an açık" or (inv and inv.bankAt) and (L"son görülme " .. date("%d.%m %H:%M", inv.bankAt))
    or L"henüz görülmedi (bankayı bir kez aç)"))
  local chars = 0
  for _ in pairs(DB.inv or {}) do
    chars = chars + 1
  end
  add("info", L"Kayıtlı karakter", chars)
  add(type(Screenshot) == "function", L"Ekran görüntüsü", type(Screenshot) == "function" and L"var (\"Ekran ekle\" ile dene)" or L"yok")
  add(C_Map and C_Map.SetUserWaypoint and true or false, L"Harita işareti", C_Map and C_Map.SetUserWaypoint and L"var" or L"yok")
  add(type(CreateMacro) == "function", L"Makro oluşturma", type(CreateMacro) == "function" and L"var" or L"yok")
  local canPlace = type(PlaceAction) == "function" and type(GetActionInfo) == "function"
  local barSlot = safe(Feat.barSlot, 1)
  add(canPlace, L"Eylem çubuğuna dizme", canPlace and (L"var (1. tuşun yuvası " .. tostring(barSlot) .. ")") or L"yok")
  local filter = ChatFrame_AddMessageEventFilter or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
  add(filter and Tr.installed and true or false, L"Sohbet filtresi ([Çevir])", filter and L"var" or L"yok")
  if not Death.logging then
    add(false, L"Dövüş kaydı", L"addon'lara kapalı: ölüm analizinde hasar ayrıntısı olmaz")
  elseif (Death.events or 0) == 0 then
    add("info", L"Dövüş kaydı", L"açık, bu oturumda henüz olay yok (bir dövüşten sonra yeniden dene)")
  else
    add(true, L"Dövüş kaydı", L"açık, bu oturumda " .. Death.events .. L" olay")
  end
  add("info", L"Rehber / hatırlatma", string.format(L"rehber %s, %d hatırlatma", DB.guide and (#DB.guide.steps .. L" adım") or L"yok",
    #(safe(Remind.list) or {})))
  local blocked = DB.blocked and DB.blocked[#DB.blocked]
  add(blocked and "info" or true, L"Engellenen eylem", blocked
    and string.format("%s, %s() · %s", blocked.addon, blocked.fn, date("%d.%m %H:%M", blocked.at)) or L"yok")

  display("sys", TITLE .. L" sınaması:")
  local report = {}
  for _, l in ipairs(list) do
    local tag = l.ok == true and L"|cff59e659tamam|r" or l.ok == "info" and L"|cffbbbbbbbilgi|r" or L"|cffff6666sorun|r"
    display("sys", "  " .. tag .. "  " .. l.name .. ": " .. l.detail)
    report[#report + 1] = (l.ok == true and L"[tamam] " or l.ok == "info" and L"[bilgi] " or L"[sorun] ") .. l.name .. ": " .. l.detail
  end
  display("sys", L"Bağlantıları da dene: aşağıdakine ve oyunun sohbet penceresindekine tıkla.")
  messages:AddMessage("    " .. actionLink("test", 0, 1, L"Sınama: bu bağlantıya tıkla"))
  Tr.print(L"sınama: " .. Tr.link("tt", 1, L"bu bağlantıya tıkla") .. L" (sohbet penceresi bağlantıları)")
  if K:SendCommand("rapor", table.concat(report, "\n")) then
    display("sys", L"Sonuç uygulamaya da gitti (uygulamanın günlüğünde; dosya: %APPDATA%\\ClaudeChat\\game-test.txt).")
  else
    display("sys", L"Sonuç uygulamaya gidemedi (görünmez ses kurulu değil); yukarıdaki satırlar yeterli.")
  end
end

-- Engellenen eylem: oyun "Interface action failed because of an AddOn" satırını oturumda
-- yalnız bir kez ve addon adı olmadan yazar. ADDON_ACTION_BLOCKED (dövüşte korumalı bir
-- çerçeveye dokunuldu) ve ADDON_ACTION_FORBIDDEN (yalnız Blizzard arayüzüne açık bir
-- işlev çağrıldı) olaylarında oyunun suçladığı addon ve işlev DB.blocked'a yazılır (son
-- 10); sohbete her addon ve işlev için bir satır düşer, /ai test sonuncuyu gösterir.
function Feat.onBlocked(event, addon, fn)
  addon, fn = tostring(addon or "?"), tostring(fn or "?")
  local combat = InCombatLockdown() and true or nil
  DB.blocked = DB.blocked or {}
  table.insert(DB.blocked, { at = time(), addon = addon, fn = fn, combat = combat,
    forbidden = event == "ADDON_ACTION_FORBIDDEN" or nil })
  while #DB.blocked > 10 do
    table.remove(DB.blocked, 1)
  end
  Feat.blockedSeen = Feat.blockedSeen or {}
  local key = addon .. "|" .. fn
  if Feat.blockedSeen[key] then
    return
  end
  Feat.blockedSeen[key] = true
  display("sys", string.format(L"Oyun bir eylemi engelledi (\"Interface action failed\"): sorumlu addon %s, işlev %s()%s.",
    addon == ADDON_NAME and TITLE or addon, fn, combat and L", dövüşte" or ""))
end

function Feat.watchBlocked()
  local f = CreateFrame("Frame")
  f:RegisterEvent("ADDON_ACTION_BLOCKED")
  f:RegisterEvent("ADDON_ACTION_FORBIDDEN")
  f:SetScript("OnEvent", function(_, event, addon, fn)
    safe(Feat.onBlocked, event, addon, fn)
  end)
end

function Feat.linkClicked(where)
  local text = where == "pencere" and L"Claude penceresindeki bağlantılar çalışıyor."
    or L"Oyunun sohbet penceresindeki bağlantılar ([Çevir], [Sohbete yaz]) çalışıyor."
  if where == "pencere" then
    display("sys", L"  |cff59e659tamam|r  " .. text)
  else
    Tr.print(text)
  end
  K:SendCommand("rapor", L"[tamam] " .. text)
end

-- Mesaj alanının kaydırması --------------------------------------------------
-- Oyunun ScrollingMessageFrame'i toplu eklemeden, boyutu değiştikten (öneri şeridi,
-- pencereyi büyütme) ya da gizliyken eklenen satırlardan sonra yanlış yerde, boş
-- görünebiliyor; kaydırınca düzeliyordu. En alttaysak bir kare sonra yeniden en alta
-- ineriz. Yukarı kaydırılmışsa yer değişmez, "En alta in" / "Yeni mesaj" düğmesi çıkar.

function Feat.atBottom()
  if not messages then
    return true
  end
  if messages.AtBottom then
    return messages:AtBottom() and true or false
  end
  return ((messages.GetScrollOffset and messages:GetScrollOffset()) or 0) == 0
end

function Feat.updateDown()
  local b = Feat.downButton
  if not b then
    return
  end
  if Feat.atBottom() then
    Feat.unseen = nil
    b:Hide()
  else
    b:SetText(Feat.unseen and L"Yeni mesaj" or L"En alta in")
    b:Show()
  end
end

function Feat.stick()
  if not messages then
    return
  end
  messages:ScrollToBottom()
  Feat.unseen = nil
  Feat.updateDown()
  if Feat.stickQueued then
    return
  end
  Feat.stickQueued = true
  C_Timer.After(0, function()
    Feat.stickQueued = nil
    messages:ScrollToBottom()
    Feat.updateDown()
  end)
end

-- Satır ekledikten sonra; bottom: eklemeden önce en altta mıydık.
function Feat.follow(bottom)
  if bottom then
    Feat.stick()
  else
    Feat.unseen = true
    Feat.updateDown()
  end
end

-- Posta kutuları azalınca / bitince: pencerede ve oyunun sohbet penceresinde bir kez
-- "Yeniden yükle" bağlantısı. Bekleyen sorular kayıtta kalır, cevaplar yüklemeden sonra gelir.
function Feat.reloadOffer(text, low)
  local key = low and "low" or "out"
  Feat.reloadShown = Feat.reloadShown or {}
  if Feat.reloadShown[key] then
    return
  end
  Feat.reloadShown[key] = true
  display("sys", text .. "  " .. actionLink("reload", 0, 0, L"Yeniden yükle"))
  Tr.print(text .. "  " .. Tr.link("rl", 0, L"Yeniden yükle"))
end

function Feat.reload()
  local reload = (C_UI and C_UI.Reload) or ReloadUI
  if reload then
    reload()
  else
    print(TITLE .. L": sohbete /reload yaz.")
  end
end

-- Kaldığın yer ---------------------------------------------------------------

-- 15 dakikadan uzun aradan sonra oyuna girince: son olaylar ve rehberin sıradaki
-- adımıyla "kaldığın yer" önerisi. /reload'da çıkmaz (çıkış anı kaydedilir).
function Feat.recap()
  local key = charKey()
  local last = DB.seen and DB.seen[key]
  if not last or time() - last < 15 * 60 then
    return
  end
  local entries, journalList = {}, DB.journal or {}
  for i = #journalList, 1, -1 do
    local j = journalList[i]
    if j.c == key then
      table.insert(entries, 1, date("%d.%m %H:%M", j.t) .. " " .. j.e)
      if #entries >= 10 then
        break
      end
    end
  end
  local nextStep
  if DB.guide and DB.guide.c == key then
    for _, s in ipairs(DB.guide.steps) do
      if not s.done then
        nextStep = s.t
        break
      end
    end
  end
  if #entries == 0 and not nextStep then
    return
  end
  local lastText = #entries > 0 and entries[#entries]:gsub("^%S+ %S+ ", "") or nextStep
  local extra = L"ÖNCEKİ OTURUMDAN SON OLAYLAR (eskiden yeniye): " .. (#entries > 0 and table.concat(entries, "; ") or L"hiç yok")
    .. (nextStep and (L"\nRehberde sıradaki adım: " .. nextStep) or "")
  offer("recap", L"Kaldığın yer: " .. utf8sub(lastText, 44) .. L". Özet ister misin?",
    L"Oyuna yeniden girdim. Kaldığım yeri kısaca özetle: en son ne yapıyordum, yarım kalan işlerim ve şimdi sıradaki adımım ne?", extra)
end

-- Makro ----------------------------------------------------------------------

-- quiet: eylem çubuğu dizilirken; makro imlece verilmez, numarası döner.
function Feat.makeMacro(m, quiet)
  if InCombatLockdown() then
    display("sys", L"Dövüşteyken makro oluşturulamaz: dövüş bitince bağlantıya yeniden tıkla.")
    return
  end
  if type(CreateMacro) ~= "function" then
    display("sys", L"Bu oyun sürümünde addon'lar makro oluşturamıyor: satırları /macro penceresine elle yaz.")
    return
  end
  local body = strtrim((tostring(m.body or ""):gsub("\r", "")))
  if #body > 255 then
    display("sys", L"Makro 255 karakterden uzun (" .. #body .. L"): oyun kabul etmez. Claude'dan kısaltmasını iste.")
    return
  end
  local name = utf8sub(strtrim(tostring(m.name or "Claude")), 16)
  local icon = "INV_MISC_QUESTIONMARK"
  local index = GetMacroIndexByName and GetMacroIndexByName(name) or 0
  local ok, result, done
  if index and index > 0 then
    ok, result = pcall(EditMacro, index, name, icon, body)
    if ok then
      result = index
    end
    done = L"güncellendi"
  else
    local global, perChar = GetNumMacros()
    local perCharacter = (perChar or 0) < (MAX_CHARACTER_MACROS or 18)
    if not perCharacter and (global or 0) >= (MAX_ACCOUNT_MACROS or 120) then
      display("sys", L"Makro yeri dolu: /macro ile birini sil, sonra bağlantıya yeniden tıkla.")
      return
    end
    ok, result = pcall(CreateMacro, name, icon, body, perCharacter)
    done = perCharacter and L"oluşturuldu (bu karaktere özel)" or L"oluşturuldu (bütün karakterler)"
  end
  if not ok then
    display("sys", L"Makro oluşturulamadı: " .. tostring(result))
    return
  end
  if quiet then
    display("sys", "\"" .. name .. L"\" makrosu " .. done .. ".")
    return type(result) == "number" and result or nil
  end
  if type(result) == "number" and result > 0 and PickupMacro and not GetCursorInfo() then
    pcall(PickupMacro, result)
    display("sys", "\"" .. name .. L"\" makrosu " .. done .. L" ve imlecinde: eylem çubuğunda bir yuvaya bırak. (/macro penceresinde de var.)")
  else
    display("sys", "\"" .. name .. L"\" makrosu " .. done .. L": /macro penceresinden eylem çubuğuna sürükle.")
  end
end

-- Eylem çubuğu --------------------------------------------------------------
-- Cevaptaki "@cubuk 1 Charge" satırları: ana çubuktaki 1-12. tuşlara büyü, makro ya da
-- eşya koyar. Yalnız dövüş dışında. Önceki düzen karakter başına yedeklenir
-- (DB.barUndo), "Geri al" onu geri koyar.

-- Ana çubuğun i. tuşunun eylem yuvası: o an görünen sayfa ve duruş/biçim çubuğu dahil
-- (Savaşçı duruşu, Druid biçimi, Rogue gizliliği ayrı yuvalar kullanır).
function Feat.barSlot(i)
  local button = _G["ActionButton" .. i]
  local slot = button and tonumber(rawget(button, "action"))
  if not slot and button and button.CalculateAction then
    slot = tonumber(safe(button.CalculateAction, button))
  end
  if slot and slot > 0 then
    return slot
  end
  local page = (GetActionBarPage and safe(GetActionBarPage)) or 1
  local bonus = (GetBonusBarOffset and safe(GetBonusBarOffset)) or 0
  if page == 1 and bonus > 0 then
    return ((NUM_ACTIONBAR_PAGES or 6) + bonus - 1) * 12 + i
  end
  return (page - 1) * 12 + i
end

local function cursorType()
  return GetCursorInfo and (GetCursorInfo())
end

local function pickSpell(id)
  if C_Spell and C_Spell.PickupSpell then
    pcall(C_Spell.PickupSpell, id)
  elseif PickupSpell then
    pcall(PickupSpell, id)
  end
  return cursorType() ~= nil
end

local function knownSpell(id)
  if IsPlayerSpell and safe(IsPlayerSpell, id) then
    return true
  end
  if IsSpellKnownOrOverridesKnown and safe(IsSpellKnownOrOverridesKnown, id) then
    return true
  end
  if IsSpellKnown then
    return safe(IsSpellKnown, id) and true or false
  end
  return not IsPlayerSpell -- bilme denetimi yoksa adla bulunan büyüye güvenilir
end

-- Yetenek kitabında adla arar (büyük/küçük harf ve "(Rank 3)" yok sayılır); öğrenilmemiş,
-- pasif ve açılır menü (flyout) girdileri atlanır. Dönüş: büyü kimliği, kitaptaki adı.
local function spellbookFind(want)
  local foundId, foundName
  if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines then
    local bank = (Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player) or 0
    local spellType = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
    for t = 1, C_SpellBook.GetNumSpellBookSkillLines() or 0 do
      local line = C_SpellBook.GetSpellBookSkillLineInfo(t)
      local first = line and line.itemIndexOffset or 0
      for i = first + 1, first + (line and line.numSpellBookItems or 0) do
        local info = C_SpellBook.GetSpellBookItemInfo(i, bank)
        if info and info.name and info.name:lower() == want and info.spellID and not info.isPassive
          and (not spellType or info.itemType == spellType) then
          return info.spellID, info.name
        end
      end
    end
  elseif GetNumSpellTabs and GetSpellTabInfo then
    local nameOf = GetSpellBookItemName or GetSpellName
    for t = 1, GetNumSpellTabs() or 0 do
      local _, _, offset, count = GetSpellTabInfo(t)
      for i = (offset or 0) + 1, (offset or 0) + (count or 0) do
        local name = nameOf and nameOf(i, "spell")
        if name and name:lower() == want then
          local kind, id
          if GetSpellBookItemInfo then
            kind, id = GetSpellBookItemInfo(i, "spell")
          end
          if id and kind ~= "FUTURESPELL" and kind ~= "FLYOUT" then
            foundId, foundName = id, name -- rütbeler sırayla: en sonuncusu en yükseği
          end
        end
      end
    end
  end
  return foundId, foundName
end

-- Ad -> imlece alınmış eylem. Sıra: bilinen büyü, makro (bu cevaptaki makro henüz
-- oluşturulmadıysa oluşturulur), çantadaki eşya. Dönüş: neyin konduğu ya da nil, neden.
function Feat.barPick(name, entry)
  local bare = strtrim((tostring(name):gsub("%s*%b()%s*$", "")))
  local want = bare:lower()
  ClearCursor()
  local id
  if C_Spell and C_Spell.GetSpellInfo then
    local info = safe(C_Spell.GetSpellInfo, bare)
    id = info and info.spellID
  elseif GetSpellInfo then
    local ok, _, _, _, _, _, _, sid = pcall(GetSpellInfo, bare)
    id = ok and sid or nil
  end
  if not (id and knownSpell(id)) then
    id = safe(spellbookFind, want)
  end
  if id and pickSpell(id) then
    return L"büyü"
  end
  local index = GetMacroIndexByName and safe(GetMacroIndexByName, bare) or 0
  if (not index or index == 0) and entry then
    for _, m in ipairs(entry.m or {}) do
      if tostring(m.name):lower() == want then
        index = Feat.makeMacro(m, true)
      end
    end
  end
  if index and index > 0 and PickupMacro then
    pcall(PickupMacro, index)
    if cursorType() then
      return L"makro"
    end
  end
  local count = (C_Item and C_Item.GetItemCount and safe(C_Item.GetItemCount, bare)) or (GetItemCount and safe(GetItemCount, bare)) or 0
  if count > 0 then
    pcall((C_Item and C_Item.PickupItem) or PickupItem, bare)
    if cursorType() then
      return L"eşya"
    end
  end
  ClearCursor()
  return nil, id and L"imlece alınamadı" or L"yetenek kitabında, makrolarda ve çantada yok"
end

-- Yuvanın şimdiki hâli: geri almak için. Makro adıyla saklanır (yeni makro eklenince
-- makroların sırası, dolayısıyla numarası değişebilir).
local function saveSlot(slot)
  local kind, id = GetActionInfo(slot)
  local saved = { slot = slot, kind = kind, id = id }
  if kind == "macro" and GetMacroInfo then
    saved.name = safe(GetMacroInfo, id)
  end
  return saved
end

function Feat.placeBar(entry)
  local bar = entry and entry.b
  if not bar or #bar == 0 then
    return
  end
  if InCombatLockdown() then
    display("sys", L"Dövüşteyken eylem çubuğu değiştirilemez: dövüş bitince bağlantıya yeniden tıkla.")
    return
  end
  if not (PlaceAction and GetActionInfo and PickupAction and ClearCursor) then
    display("sys", L"Bu oyun sürümünde addon'lar eylem çubuğuna yetenek koyamıyor: yetenek kitabından elle sürükle.")
    return
  end
  local backup, placed, missing = {}, {}, {}
  for _, b in ipairs(bar) do
    local slot = Feat.barSlot(b.slot)
    local what, why = Feat.barPick(b.name, entry)
    if what then
      backup[#backup + 1] = saveSlot(slot)
      PlaceAction(slot)
      ClearCursor() -- yuvada önceden duran eylem imlece geçti: bırakılır (yedekte)
      placed[#placed + 1] = b.slot .. " " .. b.name
    else
      missing[#missing + 1] = b.name .. " (" .. why .. ")"
    end
  end
  if #backup > 0 then
    DB.barUndo = DB.barUndo or {}
    DB.barUndo[charKey()] = { at = time(), slots = backup }
  end
  local text = #placed > 0 and (L"Eylem çubuğuna dizildi: " .. table.concat(placed, ", ") .. ".") or L"Eylem çubuğuna hiçbir şey konamadı."
  if #missing > 0 then
    text = text .. L" Bulunamadı: " .. table.concat(missing, ", ") .. "."
  end
  if #backup > 0 then
    text = text .. "  " .. actionLink("barundo", 0, 0, L"Geri al")
  end
  display("sys", text)
end

-- Son dizilimden önceki düzeni geri koyar (yalnız büyü, makro, eşya ve boş yuva;
-- binek, uçuş menüsü gibi başka şeyler geri konamazsa söylenir).
function Feat.undoBar()
  local undo = DB.barUndo and DB.barUndo[charKey()]
  if not undo then
    display("sys", L"Geri alınacak bir eylem çubuğu dizilimi yok.")
    return
  end
  if InCombatLockdown() then
    display("sys", L"Dövüşteyken eylem çubuğu değiştirilemez: dövüş bitince yeniden dene.")
    return
  end
  local failed = {}
  for i = #undo.slots, 1, -1 do -- aynı yuva iki kez değiştiyse ilk hâli en son konur
    local s = undo.slots[i]
    ClearCursor()
    if s.kind == "spell" then
      pickSpell(s.id)
    elseif s.kind == "macro" then
      local index = s.name and GetMacroIndexByName and safe(GetMacroIndexByName, s.name) or s.id
      if index and index > 0 then
        pcall(PickupMacro, index)
      end
    elseif s.kind == "item" then
      pcall((C_Item and C_Item.PickupItem) or PickupItem, s.id)
    end
    if cursorType() then
      PlaceAction(s.slot)
    elseif s.kind then
      failed[#failed + 1] = tostring(s.slot)
    else
      PickupAction(s.slot) -- yuva boştu: konan eylem kaldırılır
    end
    ClearCursor()
  end
  DB.barUndo[charKey()] = nil
  display("sys", #failed == 0 and L"Eylem çubuğu eski hâline döndü."
    or (L"Eylem çubuğu eski hâline döndü; şu yuvalardaki eylem geri konamadı: " .. table.concat(failed, ", ") .. "."))
end

-- Takipteki görev: "focus" = yön oku bu görevde, "watch" = görev takip listesinde.
function Feat.questTrack(questID)
  if not questID then
    return nil
  end
  local getSuper = (C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID) or GetSuperTrackedQuestID
  local super = getSuper and safe(getSuper)
  if super and super ~= 0 and super == questID then
    return "focus"
  end
  if C_QuestLog and C_QuestLog.GetQuestWatchType then
    return safe(C_QuestLog.GetQuestWatchType, questID) ~= nil and "watch" or nil
  end
  local getIndex = (C_QuestLog and C_QuestLog.GetLogIndexForQuestID) or GetQuestLogIndexByID
  local index = getIndex and safe(getIndex, questID)
  if index and index > 0 and IsQuestWatched and safe(IsQuestWatched, index) then
    return "watch"
  end
  return nil
end

-- Zindan kartı -----------------------------------------------------------------

Feat.CARD_COLORS, Feat.CARD_LABELS = {}, {}
for label, color in pairs({ ["Özet"] = "|cffd0d0d0", Boss = "|cffffd200", Dikkat = "|cffff7a6b", Ganimet = "|cff59e659",
  ["Görev"] = "|cff6fb6ff", ["İpucu"] = "|cffd9a0ff" }) do
  Feat.CARD_COLORS[label:lower()] = color
  Feat.CARD_LABELS[label:lower()] = label
end
for alias, label in pairs({ summary = "Özet", ["watch out"] = "Dikkat", loot = "Ganimet", quest = "Görev", tip = "İpucu" }) do
  Feat.CARD_COLORS[alias] = Feat.CARD_COLORS[label:lower()] -- İngilizce kartın etiketleri
  Feat.CARD_LABELS[alias] = label
end

function Feat.cardText(text)
  local out = {}
  for line in (tostring(text or "") .. "\n"):gmatch("(.-)\r?\n") do
    local label, rest = line:match("^%s*%-?%s*([^:]+):%s*(.*)$")
    local color = label and #label <= 12 and Feat.CARD_COLORS[label:lower()]
    out[#out + 1] = color and (color .. L(Feat.CARD_LABELS[label:lower()]) .. ":|r " .. rest) or line
  end
  return table.concat(out, "\n")
end

function Feat.buildCard()
  local f = Feat.panel("ClaudeChatCard", 330, 120, "cardPos", { "LEFT", "LEFT", 40, 80 })
  Feat.cardFrame = f
  f.title:SetPoint("RIGHT", f, "RIGHT", -90, 0)
  local again = makeButton(f, L"Yenile", 58, function()
    Feat.card(f.name, true)
  end)
  again:SetPoint("RIGHT", f.close, "LEFT", -2, 0)
  f.body = f:CreateFontString(nil, "OVERLAY")
  f.body:SetFontObject(chatFont)
  f.body:SetPoint("TOPLEFT", 12, -36)
  f.body:SetWidth(306)
  f.body:SetJustifyH("LEFT")
  f.body:SetJustifyV("TOP")
  f.status = f:CreateFontString(nil, "OVERLAY")
  f.status:SetFontObject(smallFont)
  f.status:SetPoint("BOTTOMLEFT", 12, 12)
  f.status:SetTextColor(0.6, 0.6, 0.6)
  local chat = makeButton(f, L"Sohbette sor", 96, function()
    ask(string.format(L"%s zindanındayım. Kısa rehber ver: burada bitirebileceğim görevler (görev defterime bak), dikkat edilecek bosslar ve tuzaklar, sınıfım ve grubum için ipuçları, değerli ganimetler.", f.name))
  end)
  chat:SetPoint("BOTTOMRIGHT", -8, 8)
  return f
end

function Feat.showCard(name, text, note)
  local f = Feat.cardFrame or Feat.buildCard()
  if text then
    f.body:SetText(Feat.cardText(text))
  elseif f.name ~= name then
    f.body:SetText(L"|cff999999Bosslar, tuzaklar ve ganimetler birazdan burada.|r")
  end
  f.name = name
  f.title:SetText(name)
  f.status:SetText(note or "")
  f:SetHeight(math.min(math.max((f.body:GetStringHeight() or 40) + 76, 110), 640))
  f:Show()
end

-- Kart bir kez hazırlanır ve saklanır; "Yenile" yeniden sorar.
function Feat.card(name, refresh)
  name = strtrim(tostring(name or ""))
  if name == "" then
    local inInstance = IsInInstance()
    name = inInstance and ((GetInstanceInfo and plain(GetInstanceInfo())) or plain(GetRealZoneText())) or ""
  end
  if name == "" then
    print(TITLE .. L": zindanda değilsin. Bir zindanın kartı için: /ai zindan <zindan adı>")
    return
  end
  DB.cards = DB.cards or {}
  local c = DB.cards[name]
  -- Kart hangi dilde hazırlandıysa o dilde saklı (eskiler Türkçe); dil değiştiyse yeniden sorulur,
  -- yenisi gelene kadar eskisi görünür.
  if c and not refresh and (c.lang or "tr") == Feat.lang() then
    Feat.showCard(name, c.t, L"Hazırlandı: " .. date("%d.%m.%Y", c.at) .. L"  (Yenile: yeniden sor)")
    return
  end
  Feat.showCard(name, c and c.t, L"Claude hazırlıyor...")
  if Feat.cardBusy == name and GetTime() - (Feat.cardBusyAt or 0) < ANSWER_TIMEOUT then
    return -- zaten soruldu (cevap gelmezse süre dolunca yeniden sorulabilir)
  end
  Feat.cardBusy, Feat.cardBusyAt = name, GetTime()
  Side.ask("zindan", name, { ctx = safe(buildContext, "") or L"okunamadı" }, { name = name })
end

Side.handlers.zindan = function(data, a, text)
  if Feat.cardBusy == data.name then
    Feat.cardBusy = nil
  end
  local name = data.name or "?"
  if a.ok == false then
    local old = DB.cards and DB.cards[name]
    Feat.showCard(name, old and old.t, L"Olmadı: " .. utf8sub(clean(text), 80))
    return
  end
  DB.cards = DB.cards or {}
  DB.cards[name] = { t = text, at = time(), lang = Feat.lang() }
  local count, oldest = 0, nil
  for key, card in pairs(DB.cards) do
    count = count + 1
    if not oldest or (card.at or 0) < (DB.cards[oldest].at or 0) then
      oldest = key
    end
  end
  if count > 30 then
    DB.cards[oldest] = nil
  end
  Feat.showCard(name, text, L"Hazır. (Yenile: yeniden sor)")
end

-- Bildirim: cevap geldi ama pencere kapalı (dövüşte ya da kendiliğinden açılma kapalı).
function Feat.toast(session, text)
  if DB.toast == false then
    return
  end
  local t = Feat.toastFrame
  if not t then
    t = CreateFrame("Button", "ClaudeChatToast", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    Feat.toastFrame = t
    t:SetSize(270, 50)
    t:SetFrameStrata("HIGH")
    t:SetClampedToScreen(true)
    makeBackdrop(t, 0.9)
    t.text = t:CreateFontString(nil, "OVERLAY")
    t.text:SetFontObject(smallFont)
    t.text:SetPoint("TOPLEFT", 10, -8)
    t.text:SetPoint("BOTTOMRIGHT", -10, 8)
    t.text:SetJustifyH("LEFT")
    t.text:SetJustifyV("TOP")
    t:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    t:SetScript("OnClick", function(self, button)
      self:Hide()
      if button == "LeftButton" then
        frame:Show()
        selectSession(self.session)
      end
    end)
  end
  t:ClearAllPoints()
  if Minimap and Minimap:IsVisible() then
    t:SetPoint("TOPRIGHT", Minimap, "BOTTOMRIGHT", 0, -30)
  else
    t:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -20, -220)
  end
  t.session = session.id
  t.text:SetText(L"|cffd97757Claude cevap verdi|r  |cff8a8a8a" .. utf8sub(session.name or "", 22) .. L"  (tıkla: aç, sağ tık: kapat)|r\n"
    .. utf8sub(plainAnswer(text), 90))
  t:Show()
  local token = {}
  t.token = token
  C_Timer.After(15, function()
    if t.token == token then
      t:Hide()
    end
  end)
end

-- Kopyala: cevap seçili hâlde çok satırlı bir kutuda (Ctrl+C, Esc kapatır).
function Feat.copy(entry, title)
  local f = Feat.copyFrame
  if not f then
    f = Feat.panel("ClaudeChatCopy", 440, 280, "copyPos", { "CENTER", "CENTER", 0, 60 })
    Feat.copyFrame = f
    f.title:SetText(L"Cevap seçili: Ctrl+C ile kopyala, Esc kapatır")
    local scroll = CreateFrame("ScrollFrame", nil, f)
    scroll:SetPoint("TOPLEFT", 12, -36)
    scroll:SetPoint("BOTTOMRIGHT", -12, 12)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetFontObject(chatFont)
    edit:SetWidth(412)
    edit:SetScript("OnEscapePressed", function()
      f:Hide()
    end)
    edit:SetScript("OnTextChanged", function(self, user)
      if user then -- yazılamaz: metin hep cevabın kendisi
        self:SetText(f.text or "")
        self:HighlightText()
      end
    end)
    scroll:SetScrollChild(edit)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
      local range = self:GetVerticalScrollRange() or 0
      self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * 40)))
    end)
    f.scroll, f.edit = scroll, edit
  end
  f.title:SetText(title or L"Cevap seçili: Ctrl+C ile kopyala, Esc kapatır")
  f.text = (tostring(entry.t or ""):gsub("||", "|"))
  f.edit:SetText(f.text)
  f.scroll:SetVerticalScroll(0)
  f:Show()
  f.edit:SetFocus()
  f.edit:HighlightText()
end

-- Olaylar: banka açılıp kapanması, çanta değişimi, çıkış.

Feat.timers = {}
function Feat.later(key, delay, fn)
  if Feat.timers[key] then
    return
  end
  Feat.timers[key] = true
  C_Timer.After(delay, function()
    Feat.timers[key] = nil
    safe(fn)
  end)
end

function Feat.isBanker(kind)
  local types = Enum and Enum.PlayerInteractionType
  if type(types) ~= "table" or kind == nil then
    return false
  end
  for name, v in pairs(types) do
    if v == kind and tostring(name):find("Bank") and not tostring(name):find("Guild") then
      return true
    end
  end
  return false
end

function Feat.onEvent(event, arg)
  if event == "BANKFRAME_OPENED" or (event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" and Feat.isBanker(arg)) then
    Feat.bankOpen = true
    C_Timer.After(1, function()
      safe(Feat.saveBank)
    end)
  elseif event == "BANKFRAME_CLOSED" or (event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" and Feat.isBanker(arg)) then
    Feat.bankOpen = nil -- kapanırken okunan boş banka kaydın üstüne yazılmasın
  elseif event == "BAG_UPDATE_DELAYED" then
    if Feat.bankOpen then
      Feat.later("bank", 2, Feat.saveBank)
    end
    Feat.later("bags", 30, Feat.saveBags)
  elseif event == "PLAYER_LOGOUT" then
    safe(Feat.saveBags)
    DB.seen = DB.seen or {}
    DB.seen[charKey()] = time()
  end
end

function Feat.start()
  local f = CreateFrame("Frame")
  for _, e in ipairs({ "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW",
    "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "BAG_UPDATE_DELAYED", "PLAYER_LOGOUT" }) do
    pcall(f.RegisterEvent, f, e)
  end
  f:SetScript("OnEvent", function(_, event, arg)
    safe(Feat.onEvent, event, arg)
  end)
  C_Timer.After(8, function()
    safe(Feat.recap)
    safe(Feat.saveBags)
  end)
end

end -- 0.6 özellikleri

-- Shift+tık ile eşya/görev linki: kutumuz odaktaysa linki oraya yaz.
local lastInsert, lastInsertAt
local function insertLinkHook(text)
  if not (input and input:HasFocus()) or type(text) ~= "string" or state == "copy" then
    return
  end
  local now = GetTime()
  if lastInsert == text and lastInsertAt == now then
    return -- aynı tıklama iki kancadan geldi
  end
  lastInsert, lastInsertAt = text, now
  input:Insert(text)
end

---------------------------------------------------------------------------
-- Ayarlar penceresi, küçültme şeridi, dar pencerede sohbet listesi
--
-- Ayarlar sohbetin yerine geçmez, kendi penceresinde açılır; pencere daraldıkça
-- bölümler tek sütuna iner. Küçült düğmesi pencereyi ekranda küçük bir şeride
-- çevirir: minimap'e gitmeden tek tıkla geri açılır. Hepsi Feat'te (dosya
-- düzeyinde en fazla 200 yerel ad).
---------------------------------------------------------------------------

-- Birçok komut "pencereyi aç, sohbeti göster" diye çağırır; mesaj alanı artık hep
-- görünür, yalnız en alta iner.
function showChat()
  if messages and not messages:IsShown() then
    messages:Show()
    Feat.stick()
  end
end

do

local ROW_H_SET = 24 -- ayar satırı
local SET_FONT_W = 84 -- yazı boyutu düğmeleri
local TWO_COLUMNS = 540 -- içerik bu genişlikten genişse iki sütun
local NARROW_W = 600 -- pencere bundan darsa sohbet listesi kendiliğinden gizlenir
local ACCENT = { 0.85, 0.47, 0.34 }

local WINDOW_MODES = { "open", "toast", "none" }
local WINDOW_TEXT = { open = "Açılır (dövüşte bildirim)", toast = "Açılmaz, bildirim çıkar", none = "Açılmaz, bildirim yok" }

local function windowMode()
  if DB.autoOpen ~= false then
    return "open"
  end
  return DB.toast == false and "none" or "toast"
end

-- (Lua'da "x and false or nil" hep nil verir; bu yüzden if.)
local function setWindowMode(mode)
  DB.autoOpen, DB.toast = nil, nil
  if mode ~= "open" then
    DB.autoOpen = false
  end
  if mode == "none" then
    DB.toast = false
  end
end

-- kind: "check" (açık/kapalı), "cycle" (tık: sıradaki seçenek, sağ tık: önceki),
-- "step" (- değer +). get: kutu için true/false, diğerleri için yazı.
-- help: satırın üstüne gelince pencerenin altında görünür.
Feat.LANGS = { "auto", "tr", "en" }
Feat.LANG_NAMES = { tr = "Türkçe", en = "English" }

Feat.SETTINGS = {
  {
    title = "Görünüm",
    rows = {
      {
        -- Değişince arayüz yeniden yüklenir: yazılar oyun açılırken kurulur.
        kind = "cycle",
        label = "Dil / Language",
        help = "Arayüzün ve cevapların dili. Otomatik: oyun Türkçeyse ya da WoWTR yüklüyse Türkçe, değilse İngilizce. Değişince arayüz yeniden yüklenir.",
        get = function()
          if Feat.LANG_NAMES[DB.lang or ""] then
            return Feat.LANG_NAMES[DB.lang]
          end
          return L"Otomatik" .. " (" .. Feat.LANG_NAMES[Feat.autoLang()] .. ")"
        end,
        set = function(step)
          local current = 1
          for i, lang in ipairs(Feat.LANGS) do
            if lang == (DB.lang or "auto") then
              current = i
            end
          end
          local want = Feat.LANGS[(current - 1 + step) % #Feat.LANGS + 1]
          local before = Feat.lang()
          DB.lang = want ~= "auto" and want or nil
          Feat.resetLang()
          if Feat.lang() ~= before then
            ReloadUI()
          end
        end,
      },
      {
        kind = "step",
        label = "Yazı boyutu",
        help = "Sohbetin, başlığın ve yazma kutusunun yazı boyutu. Ayarlar penceresi sabit boyutta kalır.",
        get = function()
          return tostring(DB.fontSize)
        end,
        set = function(step)
          local index = 1
          for i, size in ipairs(FONT_SIZES) do
            if size == DB.fontSize then
              index = i
            end
          end
          index = math.max(1, math.min(#FONT_SIZES, index + step))
          DB.fontSize = FONT_SIZES[index]
          setupFont()
          applyFontLayout()
        end,
      },
      {
        kind = "check",
        label = "Dar pencerede sohbet listesini gizle",
        help = "Pencere daraltılınca soldaki sohbet listesi kendiliğinden kapanır, genişletince geri gelir. Dar pencerede de Sohbetler düğmesiyle açılabilir.",
        get = function()
          return DB.autoSidebar ~= false
        end,
        set = function(on)
          DB.autoSidebar = on
          Feat.sideOverride = nil
          Feat.applySidebar()
        end,
      },
      {
        kind = "check",
        label = "Kapatınca ekranda kısa yol kalsın",
        help = "Açıkken kapat (x) ve Esc pencereyi küçültür: ekranda tıklayınca geri açılan küçük bir şerit kalır. Kapalıyken yalnız küçült (-) düğmesi şerit bırakır.",
        get = function()
          return DB.closeToMini == true
        end,
        set = function(on)
          DB.closeToMini = on or nil
        end,
      },
      {
        kind = "check",
        label = "Minimap simgesi",
        help = "Minimap'in kenarındaki Claude simgesi. Gizliyken /ai, tuş ataması ya da küçültme şeridi kullanılır.",
        get = function()
          return not DB.hideButton
        end,
        set = function(on)
          DB.hideButton = not on or nil
          placeMinimapButton()
        end,
      },
      {
        kind = "check",
        label = "Cevap altı bağlantılar",
        help = "Her cevabın altında Gruba yaz, Sesli oku ve Kopyala bağlantıları.",
        get = function()
          return DB.answerLinks ~= false
        end,
        set = function(on)
          DB.answerLinks = on
          renderSession()
        end,
      },
    },
  },
  {
    title = "Cevap gelince",
    rows = {
      {
        kind = "check",
        label = "Ses çal",
        help = "Cevap geldiğinde kısa bir fısıltı sesi.",
        get = function()
          return DB.soundAlert ~= false
        end,
        set = function(on)
          DB.soundAlert = on
        end,
      },
      {
        kind = "cycle",
        label = "Pencere",
        help = "Pencere kapalıyken cevap gelirse: kendiliğinden açılır (dövüşteyken yalnız bildirim çıkar), açılmaz ama ekranın sağında bildirim çıkar, ya da hiçbiri. Küçültülmüş pencere açılmaz, şeritte \"Yeni cevap\" yazar.",
        get = function()
          return L(WINDOW_TEXT[windowMode()])
        end,
        set = function(step)
          local current = 1
          for i, mode in ipairs(WINDOW_MODES) do
            if mode == windowMode() then
              current = i
            end
          end
          setWindowMode(WINDOW_MODES[(current - 1 + step) % #WINDOW_MODES + 1])
        end,
      },
    },
  },
  {
    title = "Claude'a giden bilgiler",
    rows = {
      {
        kind = "check",
        label = "Ayrıntılı karakter bilgisi",
        help = "Deneyim, para, çanta özeti, yetenekler, yetenek kitabındaki büyüler, beceriler, ekipman ve grup her soruyla gider. Kapalıyken yalnız yer, seviye, sınıf, hedef ve görev defteri gider.",
        get = function()
          return DB.richContext ~= false
        end,
        set = function(on)
          DB.richContext = on
        end,
      },
      {
        kind = "check",
        label = "Akıllı öneriler",
        help = "Seviye atlayınca, görev alınca, yeni bölgeye ya da zindana girince sohbetin altında soru önerisi. Kendiliğinden hiçbir şey sorulmaz.",
        get = function()
          return DB.offers ~= false
        end,
        set = function(on)
          DB.offers = on
          if not on then
            wipe(offers)
          end
          updateOfferBar()
        end,
      },
      {
        kind = "check",
        label = "Yeni sohbette hafıza",
        help = "Hafızası açık sohbet bilgisayarda gerçek bir Claude oturumudur, bütün konuşmayı hatırlar. Her sohbetin başlığındaki Hafıza düğmesiyle ayrıca açılıp kapanır; bu ayar yalnız yeni sohbetler için.",
        get = function()
          return DB.memDefault ~= false
        end,
        set = function(on)
          DB.memDefault = on
        end,
      },
      {
        kind = "cycle",
        label = "Sohbette [Çevir]",
        help = "Gelen fısıltı, grup, raid ve guild mesajlarının yanına [Çevir] bağlantısı. \"Bütün kanallar\" genel ve ticaret kanallarını da katar.",
        get = function()
          return Tr.MODE_TEXT[Tr.mode()]
        end,
        set = function(step)
          local mode = Tr.NEXT[Tr.mode()]
          if step < 0 then
            mode = Tr.NEXT[mode] -- üç seçenek: iki ileri bir geri demek
          end
          DB.translate = mode
        end,
      },
    },
  },
}

local function defaultHelp()
  local model = DB.app and DB.app.model or "?"
  return L"Model, web araması, cevap uzunluğu, sesli okuma ve sistem istemi bilgisayardaki "
    .. L"WoW AI Bridge uygulamasında. Uygulamanın son bildirdiği model: " .. model
    .. L". Ayrıntılı durum: /ai durum"
end

local function setHelp(text)
  local f = Feat.settingsFrame
  if f then
    f.help:SetText(text or defaultHelp())
  end
end

function Feat.settingsRefresh()
  local f = Feat.settingsFrame
  if not f or not f:IsShown() then
    return
  end
  for _, row in ipairs(f.rows) do
    local r = row.def
    if r.kind == "check" then
      local on = r.get() and true or false
      row.mark:SetShown(on)
      row.box:SetBackdropBorderColor(on and ACCENT[1] or 0.4, on and ACCENT[2] or 0.4, on and ACCENT[3] or 0.44, 1)
    elseif r.kind == "step" then
      row.value:SetText(r.get())
    else
      row.control:SetText(r.get())
    end
  end
end

local function flatBox(parent, w, h)
  local box = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  box:SetSize(w, h)
  if box.SetBackdrop then
    box:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    box:SetBackdropColor(0.1, 0.1, 0.12, 1)
    box:SetBackdropBorderColor(0.4, 0.4, 0.44, 1)
  else
    box.SetBackdropBorderColor = function() end
  end
  return box
end

local function hoverHelp(widget, r)
  widget:HookScript("OnEnter", function()
    setHelp(L(r.help))
  end)
  widget:HookScript("OnLeave", function()
    setHelp(nil)
  end)
end

local function buildRow(parent, r)
  local row = CreateFrame("Button", nil, parent)
  row.def = r
  row:SetHeight(ROW_H_SET)
  row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  local hl = row:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.05)
  row.label = row:CreateFontString(nil, "OVERLAY")
  row.label:SetFontObject(buttonFontHighlight)
  row.label:SetJustifyH("LEFT")
  row.label:SetWordWrap(false)
  row.label:SetText(L(r.label))
  local function changeSetting(value)
    r.set(value)
    Feat.settingsRefresh()
  end
  if r.kind == "check" then
    row.box = flatBox(row, 14, 14)
    row.box:SetPoint("LEFT", 4, 0)
    row.mark = row.box:CreateTexture(nil, "OVERLAY")
    row.mark:SetPoint("TOPLEFT", 3, -3)
    row.mark:SetPoint("BOTTOMRIGHT", -3, 3)
    row.mark:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 1)
    row.label:SetPoint("LEFT", row.box, "RIGHT", 8, 0)
    row.label:SetPoint("RIGHT", -4, 0)
    row:SetScript("OnClick", function()
      changeSetting(not r.get())
    end)
  elseif r.kind == "step" then
    local control = CreateFrame("Frame", nil, row)
    control:SetSize(SET_FONT_W, 20)
    local minus = makeButton(control, "-", 22, function()
      changeSetting(-1)
    end)
    minus:SetPoint("LEFT")
    local plus = makeButton(control, "+", 22, function()
      changeSetting(1)
    end)
    plus:SetPoint("RIGHT")
    row.value = control:CreateFontString(nil, "OVERLAY")
    row.value:SetFontObject(buttonFontHighlight)
    row.value:SetPoint("CENTER")
    hoverHelp(minus, r)
    hoverHelp(plus, r)
    row.control = control
    -- Satırın kendisine tık: sol büyütür, sağ küçültür.
    row:SetScript("OnClick", function(_, mouse)
      changeSetting(mouse == "RightButton" and -1 or 1)
    end)
  else
    row.control = makeButton(row, "", 170, function(_, mouse)
      changeSetting(mouse == "RightButton" and -1 or 1)
    end)
    row.control:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    hoverHelp(row.control, r)
    row:SetScript("OnClick", function(_, mouse)
      changeSetting(mouse == "RightButton" and -1 or 1)
    end)
  end
  if row.control then
    row.control:SetPoint("RIGHT", -4, 0)
    row.label:SetPoint("LEFT", 4, 0)
    row.label:SetPoint("RIGHT", row.control, "LEFT", -8, 0)
  end
  hoverHelp(row, r)
  return row
end

-- Bölümleri genişliğe göre bir ya da iki sütuna dizer; her bölüm o an en kısa
-- sütunun altına gider.
local function layoutSettings(f)
  local width = f.scroll:GetWidth() or 0
  if width < 50 then
    return
  end
  local cols = width >= TWO_COLUMNS and 2 or 1
  local gap = 18
  local colW = math.floor((width - gap * (cols - 1)) / cols)
  local heights = {}
  for c = 1, cols do
    heights[c] = 0
  end
  for _, sec in ipairs(f.sections) do
    local c = 1
    for i = 2, cols do
      if heights[i] < heights[c] then
        c = i
      end
    end
    local x, y = (c - 1) * (colW + gap), -heights[c]
    sec.header:ClearAllPoints()
    sec.header:SetPoint("TOPLEFT", f.content, "TOPLEFT", x + 2, y - 2)
    sec.line:ClearAllPoints()
    sec.line:SetPoint("TOPLEFT", f.content, "TOPLEFT", x, y - 18)
    sec.line:SetWidth(colW)
    y = y - 24
    for _, row in ipairs(sec.rows) do
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", f.content, "TOPLEFT", x, y)
      row:SetWidth(colW)
      if row.def.kind == "cycle" then
        row.control:SetWidth(math.max(110, math.min(190, math.floor(colW * 0.56))))
      end
      y = y - ROW_H_SET
    end
    heights[c] = -y + 14
  end
  local tallest = 0
  for c = 1, cols do
    tallest = math.max(tallest, heights[c])
  end
  f.content:SetSize(width, math.max(1, tallest))
  local range = math.max(0, tallest - (f.scroll:GetHeight() or 0))
  f.scroll:SetVerticalScroll(math.min(f.scroll:GetVerticalScroll() or 0, range))
end

local function resetWindow()
  DB.pos, DB.width, DB.height, DB.miniPos = nil, nil, nil, nil
  frame:ClearAllPoints()
  frame:SetSize(DEFAULT_W, DEFAULT_H)
  frame:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
  frame:Show()
end

local function createSettingsWindow()
  local f = Feat.panel("ClaudeChatSettings", 600, 390, "settingsPos", { "CENTER", "CENTER", 0, 40 })
  f.title:SetText(L"Ayarlar  |cff8a8a8a" .. TITLE .. " " .. VERSION .. "|r")
  f:SetToplevel(true)
  f:SetResizable(true)
  if f.SetResizeBounds then
    f:SetResizeBounds(340, 300, 1000, 800)
  elseif f.SetMinResize then
    f:SetMinResize(340, 300)
  end
  local size = DB.settingsSize
  if size then
    f:SetSize(size[1], size[2])
  end
  local band = f:CreateTexture(nil, "BORDER")
  band:SetPoint("TOPLEFT", 1, -1)
  band:SetPoint("TOPRIGHT", -1, -1)
  band:SetHeight(31)
  band:SetColorTexture(1, 1, 1, 0.035)

  -- Altta: düğmeler ve üstüne gelinen ayarın açıklaması
  local test = makeButton(f, L"Kendini sına", 104, function()
    Feat.selfTest()
  end)
  test:SetPoint("BOTTOMLEFT", 12, 12)
  local help = makeButton(f, L"Yardım", 70, function()
    Feat.openHelp(true)
  end)
  help:SetPoint("LEFT", test, "RIGHT", 6, 0)
  local reset = makeButton(f, L"Pencereyi sıfırla", 128, resetWindow)
  reset:SetPoint("LEFT", help, "RIGHT", 6, 0)
  -- Künye: geliştiren ve GitHub, sağ altta. Oyun bağlantı açamaz: tık adresi kopyalama kutusunda açar.
  local credit = CreateFrame("Button", nil, f)
  credit.text = credit:CreateFontString(nil, "OVERLAY")
  credit.text:SetFontObject(buttonFontHighlight)
  credit.text:SetPoint("RIGHT")
  credit.text:SetText("|cff8a8a8a" .. L"Geliştiren: " .. "|r" .. Feat.AUTHOR .. "  |cff6fb6ffGitHub|r")
  credit:SetSize((credit.text:GetStringWidth() or 120) + 4, 20)
  credit:SetPoint("BOTTOMRIGHT", -24, 12)
  credit:SetScript("OnClick", function()
    Feat.copy({ t = Feat.SITE }, L"GitHub adresi seçili: Ctrl+C ile kopyala, Esc kapatır")
  end)
  hoverHelp(credit, { help = TITLE .. " " .. VERSION .. "  ·  " .. Feat.SITE:gsub("^https?://", "") .. "  ·  " .. L"tıkla: adresi kopyala" })
  f:HookScript("OnSizeChanged", function(_, width)
    credit:SetShown((width or f:GetWidth() or 0) >= 520) -- dar pencerede düğmelerin üstüne binmesin
  end)
  hoverHelp(test, { help = L"Oyunda denenebilen her şeyi dener (ses, posta kutuları, font, harita, makro...) ve raporu uygulamaya gönderir. Aynısı: /ai test" })
  hoverHelp(help, { help = L"Neler yapılabildiği ve komutlar, ayrı pencerede. Aynısı: /ai yardim ya da üst çubuktaki ?" })
  hoverHelp(reset, { help = L"Sohbet penceresini varsayılan boyutuna ve ekranın ortasına getirir; küçültme şeridinin yeri de sıfırlanır." })

  f.help = f:CreateFontString(nil, "OVERLAY")
  f.help:SetFontObject(buttonFontHighlight)
  f.help:SetTextColor(0.68, 0.68, 0.68)
  f.help:SetJustifyH("LEFT")
  f.help:SetJustifyV("TOP")
  f.help:SetPoint("BOTTOMLEFT", test, "TOPLEFT", 2, 10)
  f.help:SetPoint("RIGHT", f, "RIGHT", -14, 0)
  f.help:SetHeight(56)
  local sep = f:CreateTexture(nil, "BORDER")
  sep:SetHeight(1)
  sep:SetPoint("BOTTOMLEFT", f.help, "TOPLEFT", -2, 6)
  sep:SetPoint("RIGHT", f, "RIGHT", -12, 0)
  sep:SetColorTexture(1, 1, 1, 0.08)

  -- Ortada: kaydırılabilir ayarlar (pencere küçükse fare tekeriyle)
  local scroll = CreateFrame("ScrollFrame", nil, f)
  scroll:SetPoint("TOPLEFT", 12, -42)
  scroll:SetPoint("BOTTOMRIGHT", sep, "TOPRIGHT", 0, 6)
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(10, 10)
  scroll:SetScrollChild(content)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(self, delta)
    local range = self:GetVerticalScrollRange() or 0
    local y = (self:GetVerticalScroll() or 0) - delta * ROW_H_SET * 2
    self:SetVerticalScroll(math.max(0, math.min(range, y)))
  end)
  f.scroll, f.content = scroll, content

  f.rows, f.sections = {}, {}
  for _, def in ipairs(Feat.SETTINGS) do
    local sec = { rows = {} }
    sec.header = content:CreateFontString(nil, "OVERLAY")
    sec.header:SetFontObject(buttonFont)
    sec.header:SetText(L(def.title))
    sec.line = content:CreateTexture(nil, "BORDER")
    sec.line:SetHeight(1)
    sec.line:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.35)
    for _, r in ipairs(def.rows) do
      local row = buildRow(content, r)
      sec.rows[#sec.rows + 1] = row
      f.rows[#f.rows + 1] = row
    end
    f.sections[#f.sections + 1] = sec
  end

  local grip = CreateFrame("Button", nil, f)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -3, 3)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function()
    f:StartSizing("BOTTOMRIGHT")
  end)
  grip:SetScript("OnMouseUp", function()
    f:StopMovingOrSizing()
    f:SetUserPlaced(false)
    local p, _, rel, x, y = f:GetPoint(1)
    DB.settingsPos = { p, rel, x, y }
    DB.settingsSize = { math.floor(f:GetWidth() + 0.5), math.floor(f:GetHeight() + 0.5) }
  end)

  scroll:SetScript("OnSizeChanged", function()
    layoutSettings(f)
  end)
  f:SetScript("OnShow", function()
    if settingsButton then
      settingsButton:LockHighlight()
    end
    setHelp(nil)
    layoutSettings(f)
    Feat.settingsRefresh()
  end)
  f:SetScript("OnHide", function()
    if settingsButton then
      settingsButton:UnlockHighlight()
    end
  end)
  return f
end

-- show: true her zaman açar; yoksa açıkken kapatır.
function Feat.openSettings(show)
  local f = Feat.settingsFrame
  if not f then
    f = createSettingsWindow()
    Feat.settingsFrame = f
    f:Hide()
  end
  if f:IsShown() and not show then
    f:Hide()
  else
    f:Show()
    f:Raise()
  end
end

-- Yardım penceresi -------------------------------------------------------
-- Yardım sohbete yazılmaz: kendi penceresinde, bölüm bölüm, kaydırılabilir.

Feat.AUTHOR = (GetMetadata and GetMetadata(ADDON_NAME, "Author")) or "berkegulec"
Feat.SITE = (GetMetadata and GetMetadata(ADDON_NAME, "X-Website")) or "https://github.com/berkegulec/wow-ai-bridge"

function Feat.helpSections()
  return {
    { L"Başlarken", {
      L"Bilgisayarda WoW AI Bridge uygulaması açık olsun (pencerenin üstünde durumu görünür).",
      L"Sorunu alttaki kutuya yaz, Enter'a bas. Oyunun sohbetinden de olur: /sor Hogger nerede?",
      L"Cevap birkaç saniye içinde sohbette belirir. Bekleyen soruyu Vazgeç düğmesi ya da /ai vazgec iptal eder.",
    } },
    { L"Sohbetler", {
      L"Soldaki listede sohbetler: tıkla geç, + Yeni sohbet ile yenisini aç, üstüne gelince x ile sil (iki tık).",
      L"Başlığa tıklayınca sohbetin adı değişir. Hafıza düğmesi açıkken sohbet bütün konuşmayı hatırlar; sağ tık bilgisayarda açar.",
    } },
    { L"Soruya eklemek", {
      L"Ekle: çantanın ya da bankanın tamamı, bütün karakterlerin ya da bir görevin tam metni (takip ettiğin görevler en üstte).",
      L"Çantadaki bir eşyaya Shift+tık: eşya kutuya düşer (\"bu bana iyi mi?\").",
      L"Ekran ekle: o an ekranda açık olanın (yetenek ağacı, eşya, harita) görüntüsü soruyla gider; sağ tık kaldırır.",
      L"Hazır sorular: tek tıkla sorulur; kutudaki soruyu oradan kendi hazır sorun yapabilirsin.",
    } },
    { L"Cevabın altındaki bağlantılar", {
      L"Haritada göster: işaret ve yön oku koyar. Görevi seç: görevi takibe alır, haritada açar.",
      L"Makroyu oluştur: \"bana makro yaz\" de; makro oluşur ve imlecine gelir.",
      L"Çubuğa diz: \"farm için yetenekleri 1-2-3-4 diye diz\" gibi sorularda yetenekleri ana çubuğa yerleştirir. Geri al ya da /ai cubuk geri eski düzeni getirir.",
      L"Yıldızla / Etiketle: cevabı sakla, etiket ver (farm, makro...). Hepsi soldaki Yıldızlılar penceresinde: ara, etikete göre süz, sohbetine dön (/ai yildiz).",
      L"Gruba yaz (sağ tık: guild), Sesli oku, Kopyala.",
    } },
    { L"Kendiliğinden gelenler", {
      L"Akıllı öneriler: seviye atlayınca, görev alınca, yeni bölgeye ya da zindana girince sohbetin altında soru önerisi; hiçbir şey kendiliğinden sorulmaz.",
      L"Zindan kartı: zindana girince önerilir (bosslar, tuzaklar, ganimet); /ai zindan <ad> ile de açılır.",
      L"Rehber: \"Rehber: ...\" diye sorarsan adımlar ekranın sağında liste olur (/ai rehber <hedef>).",
      L"Hatırlatıcı: \"20 olunca bana mount almayı hatırlat\" dersen zamanı gelince hatırlatır (/ai hatirlat).",
      L"Çeviri: gelen mesajların yanındaki [Çevir] Türkçeye çevirir; /cevir <Türkçe> İngilizcesini verir.",
    } },
    { L"Pencere", {
      L"Sağ üstteki - pencereyi ekranda küçük bir şeride çevirir; şeride tıklayınca geri gelir. Esc ya da x kapatır.",
      L"Ayarlar kendi penceresinde açılır. Pencereyi sağ alt köşeden büyütüp küçültebilirsin; darken sohbet listesi kendiliğinden gizlenir.",
      L"Tuş atamak için: Oyun menüsü > Ayarlar > Tuş Atamaları > AddOns > " .. TITLE .. ".",
    } },
    { L"Komutlar", {
      L"/ai: aç / kapat. /ai yardim, ayarlar, yeni, temizle, durum, test (sınama), ekran, oku, dur.",
      L"/ai rehber <hedef>, hatirlat, zindan [ad], cubuk geri, yildiz, vazgec, bilgisayarda, buton (minimap simgesi).",
      L"/ai başka bir addon'la çakışırsa aynısı: /aisohbet ya da /claude.",
      L"/sor <soru>: oyunun sohbetinden sor. /cevir <metin>: İngilizceye çevir.",
    } },
    { L"Bilgisayardaki uygulamada", {
      L"Model, web araması, cevap uzunluğu, sesli okuma ve sistem istemi uygulamanın penceresinde.",
      L"Bir şey çalışmıyorsa: /ai test. Rapor uygulamaya gider.",
    } },
    -- Künye: yazar ve adres addon bilgisinden (ClaudeChat.toc: ## Author, ## X-Website).
    { L"Hakkında", {
      TITLE .. " " .. VERSION .. L" - MIT lisansı",
      L"Geliştiren: " .. Feat.AUTHOR .. "  (github.com/" .. Feat.AUTHOR .. ")",
      L"GitHub: " .. Feat.SITE:gsub("^https?://", ""),
    } },
  }
end

local function helpText()
  local out = {}
  for _, section in ipairs(Feat.helpSections()) do
    out[#out + 1] = "|cffffd200" .. section[1] .. "|r"
    for _, line in ipairs(section[2]) do
      out[#out + 1] = "  - " .. line
    end
    out[#out + 1] = " "
  end
  return table.concat(out, "\n")
end

local function createHelpWindow()
  local f = Feat.panel("ClaudeChatHelp", 540, 460, "helpPos", { "CENTER", "CENTER", 0, 20 })
  f.title:SetText(L"Yardım  |cff8a8a8a" .. TITLE .. " " .. VERSION .. "|r")
  f:SetToplevel(true)
  f:SetResizable(true)
  if f.SetResizeBounds then
    f:SetResizeBounds(340, 260, 1000, 900)
  elseif f.SetMinResize then
    f:SetMinResize(340, 260)
  end
  local size = DB.helpSize
  if size then
    f:SetSize(size[1], size[2])
  end
  local band = f:CreateTexture(nil, "BORDER")
  band:SetPoint("TOPLEFT", 1, -1)
  band:SetPoint("TOPRIGHT", -1, -1)
  band:SetHeight(31)
  band:SetColorTexture(1, 1, 1, 0.035)

  local scroll = CreateFrame("ScrollFrame", nil, f)
  scroll:SetPoint("TOPLEFT", 14, -42)
  scroll:SetPoint("BOTTOMRIGHT", -14, 22)
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(10, 10)
  scroll:SetScrollChild(content)
  local text = content:CreateFontString(nil, "OVERLAY")
  text:SetFontObject(buttonFontHighlight)
  text:SetTextColor(0.88, 0.88, 0.88)
  text:SetJustifyH("LEFT")
  text:SetJustifyV("TOP")
  text:SetPoint("TOPLEFT")
  if text.SetSpacing then
    text:SetSpacing(3)
  end
  f.text, f.scroll, f.content = text, scroll, content
  local function layout()
    local width = scroll:GetWidth() or 0
    if width < 50 then
      return
    end
    text:SetWidth(width - 6)
    text:SetText(helpText())
    content:SetSize(width, (text:GetStringHeight() or 0) + 8)
  end
  scroll:SetScript("OnSizeChanged", layout)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(self, delta)
    local range = self:GetVerticalScrollRange() or 0
    local y = (self:GetVerticalScroll() or 0) - delta * 40
    self:SetVerticalScroll(math.max(0, math.min(range, y)))
  end)
  local hint = f:CreateFontString(nil, "OVERLAY")
  hint:SetFontObject(buttonFontHighlight)
  hint:SetTextColor(0.55, 0.55, 0.55)
  hint:SetPoint("BOTTOMLEFT", 14, 7)
  hint:SetText(L"Fare tekeriyle kaydır. Esc kapatır.")
  local github = makeButton(f, L"GitHub'ı kopyala", 120, function()
    Feat.copy({ t = Feat.SITE }, L"GitHub adresi seçili: Ctrl+C ile kopyala, Esc kapatır")
  end)
  github:SetPoint("BOTTOMRIGHT", -22, 6)

  local grip = CreateFrame("Button", nil, f)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -3, 3)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function()
    f:StartSizing("BOTTOMRIGHT")
  end)
  grip:SetScript("OnMouseUp", function()
    f:StopMovingOrSizing()
    f:SetUserPlaced(false)
    local p, _, rel, x, y = f:GetPoint(1)
    DB.helpPos = { p, rel, x, y }
    DB.helpSize = { math.floor(f:GetWidth() + 0.5), math.floor(f:GetHeight() + 0.5) }
  end)
  f:SetScript("OnShow", function()
    layout()
    scroll:SetVerticalScroll(0)
    if Feat.helpButton then
      Feat.helpButton:LockHighlight()
    end
  end)
  f:SetScript("OnHide", function()
    if Feat.helpButton then
      Feat.helpButton:UnlockHighlight()
    end
  end)
  return f
end

-- show: true her zaman açar; yoksa açıkken kapatır.
function Feat.openHelp(show)
  local f = Feat.helpFrame
  if not f then
    f = createHelpWindow()
    Feat.helpFrame = f
    f:Hide()
  end
  if f:IsShown() and not show then
    f:Hide()
  else
    f:Show()
    f:Raise()
  end
end

-- Yazma kutuları: oyunun dokulu kutusu yerine düz zemin, odaklanınca turuncu kenar.
function Feat.flatInput(edit)
  local name = edit:GetName()
  for _, key in ipairs({ "Left", "Middle", "Right", "Mid" }) do
    local region = edit[key]
    if type(region) ~= "table" then
      region = name and _G[name .. key]
    end
    if type(region) == "table" and region.Hide then
      region:Hide()
    end
  end
  local bg = flatBox(edit:GetParent(), 10, 10)
  bg:SetPoint("TOPLEFT", edit, "TOPLEFT", -6, 2)
  bg:SetPoint("BOTTOMRIGHT", edit, "BOTTOMRIGHT", 2, -2)
  bg:SetFrameLevel(math.max(0, edit:GetFrameLevel() - 1))
  if bg.SetBackdropColor then
    bg:SetBackdropColor(0.03, 0.03, 0.04, 0.9)
  end
  bg:SetBackdropBorderColor(0.3, 0.3, 0.34, 1)
  edit:HookScript("OnEditFocusGained", function()
    bg:SetBackdropBorderColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.9)
  end)
  edit:HookScript("OnEditFocusLost", function()
    bg:SetBackdropBorderColor(0.3, 0.3, 0.34, 1)
  end)
  edit:HookScript("OnShow", function()
    bg:Show()
  end)
  edit:HookScript("OnHide", function()
    bg:Hide()
  end)
  bg:SetShown(edit:IsShown())
  return bg
end

-- Sohbet listesi --------------------------------------------------------

function Feat.narrow()
  return DB.autoSidebar ~= false and frame:GetWidth() < NARROW_W
end

-- DB.sidebar oyuncunun tercihi; dar pencerede liste ancak Sohbetler'e basılınca
-- (sideOverride) görünür, pencere genişleyince yine tercihe döner.
function Feat.sideShown()
  return (DB.sidebar and (Feat.sideOverride or not Feat.narrow())) and true or false
end

function Feat.applySidebar(force)
  local shown = Feat.sideShown()
  if shown == Feat.sideApplied and not force then
    return
  end
  Feat.sideApplied = shown
  local bottom = Feat.atBottom()
  main:ClearAllPoints()
  main:SetPoint("BOTTOMRIGHT", -10, 10)
  if shown then
    side:Show()
    main:SetPoint("TOPLEFT", side, "TOPRIGHT", 8, 0)
    chatsButton:LockHighlight()
    refreshList()
  else
    side:Hide()
    main:SetPoint("TOPLEFT", 10, -36)
    chatsButton:UnlockHighlight()
  end
  Feat.follow(bottom)
end

function Feat.toggleSidebar()
  if Feat.sideShown() then
    if Feat.narrow() then
      Feat.sideOverride = nil
    else
      DB.sidebar = false
    end
  else
    DB.sidebar = true
    Feat.sideOverride = Feat.narrow() or nil
  end
  Feat.applySidebar()
end

function Feat.windowResized()
  if not main then
    return
  end
  if not Feat.narrow() then
    Feat.sideOverride = nil
  end
  Feat.applySidebar()
end

-- Küçültme şeridi --------------------------------------------------------

function Feat.minimize()
  Feat.minimizing = true
  frame:Hide()
  Feat.minimizing = nil
end

-- Pencere kapanınca: küçült düğmesi ya da "kapatınca kısa yol kalsın" açıksa şerit kalır.
-- Arayüz gizlenince (Alt+Z) pencere yerinde kalır; açılışta önceki durum geri gelir.
function Feat.windowHidden(self)
  if self:IsShown() then
    return -- yalnız üst çerçeve gizlendi
  end
  if not Feat.restoring then
    DB.minimized = (Feat.minimizing or DB.closeToMini) and true or nil
  end
  Feat.updateMini()
end

local function placeMini(m)
  m:ClearAllPoints()
  local pos = DB.miniPos
  local left, top = frame:GetLeft(), frame:GetTop()
  if pos then
    m:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
  elseif left and top then
    m:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top) -- pencerenin başlığının yerinde
  else
    m:SetPoint("TOP", UIParent, "TOP", 0, -120)
  end
end

local function miniHint(m)
  local hint = Feat.hint
  if not hint then
    return
  end
  local appText = APP_TEXT[K:AppState()]
  hint.text:SetText(
    "|cffffb88c" .. TITLE .. "|r\n"
      .. L"Tık: pencereyi aç\n"
      .. L"Sağ tık: aç ve yazmaya başla\n"
      .. L"Sürükle: şeridi taşı\n"
      .. (offers[1] and DB.offers ~= false and (L"|cffffd100Öneri: " .. offers[1].text .. "|r\n") or "")
      .. ((appText and appText[1] ~= "") and (appText[1] .. "\n") or "")
      .. "|cffaaaaaa" .. (status:GetText() or "") .. "|r"
  )
  hint:SetSize(250, hint.text:GetStringHeight() + 20)
  hint:ClearAllPoints()
  hint:SetPoint("BOTTOMLEFT", m, "TOPLEFT", 0, 4)
  hint:Show()
end

local function createMini()
  local m = CreateFrame("Button", "ClaudeChatMini", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  m:SetSize(110, 24)
  m:SetFrameStrata("MEDIUM")
  m:SetClampedToScreen(true)
  m:SetMovable(true)
  m:EnableMouse(true)
  m:RegisterForDrag("LeftButton")
  m:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  makeBackdrop(m, 0.92)
  local hl = m:CreateTexture(nil, "HIGHLIGHT")
  hl:SetPoint("TOPLEFT", 1, -1)
  hl:SetPoint("BOTTOMRIGHT", -1, 1)
  hl:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.22)
  local icon = m:CreateTexture(nil, "ARTWORK")
  icon:SetSize(16, 16)
  icon:SetPoint("LEFT", 5, 0)
  icon:SetTexture(ICON)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  m.dot = m:CreateTexture(nil, "OVERLAY")
  m.dot:SetSize(7, 7)
  m.dot:SetPoint("RIGHT", -8, 0)
  m.text = m:CreateFontString(nil, "OVERLAY")
  m.text:SetFontObject(buttonFontHighlight)
  m.text:SetPoint("LEFT", icon, "RIGHT", 6, 0)
  m.text:SetJustifyH("LEFT")
  m.text:SetWordWrap(false)
  m:SetScript("OnClick", function(_, mouse)
    if Feat.hint then
      Feat.hint:Hide()
    end
    frame:Show()
    if mouse == "RightButton" then
      input:SetFocus()
    end
  end)
  m:SetScript("OnDragStart", function(self)
    if Feat.hint then
      Feat.hint:Hide()
    end
    self:StartMoving()
  end)
  m:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    self:SetUserPlaced(false)
    local p, _, rel, x, y = self:GetPoint(1)
    DB.miniPos = { p, rel, x, y }
  end)
  m:SetScript("OnEnter", miniHint)
  m:SetScript("OnLeave", function()
    if Feat.hint then
      Feat.hint:Hide()
    end
  end)
  m:Hide()
  return m
end

-- Şeridin yazısı ve noktası: yeni cevap (sarı), Claude düşünüyor (mavi), öneri
-- (sarı), uygulama kapalı ya da sorunlu (kırmızı/turuncu), hazır (yeşil).
function Feat.updateMini()
  local m = Feat.mini
  if not (DB.minimized and frame and not frame:IsShown()) then
    if m then
      m:Hide()
    end
    return
  end
  if not m then
    m = createMini()
    Feat.mini = m
  end
  local appState = K:AppState()
  local text, r, g, b = TITLE, 0.45, 0.9, 0.45
  if Feat.miniNew then
    text, r, g, b = TITLE .. L"  |cffffd200Yeni cevap|r", 1, 0.82, 0
  elseif hasPending() then
    text, r, g, b = TITLE .. L"  |cff8cc8ffdüşünüyor...|r", 0.55, 0.8, 1
  elseif offers[1] and DB.offers ~= false then
    text, r, g, b = TITLE .. L"  |cffffd200Öneri var|r", 1, 0.82, 0
  elseif appState ~= "ready" and appState ~= "checking" and APP_TEXT[appState] then
    local t = APP_TEXT[appState]
    r, g, b = t[2], t[3], t[4]
  end
  m.text:SetText(text)
  m.dot:SetColorTexture(r, g, b, 1)
  m:SetWidth(math.max(92, math.floor(m.text:GetStringWidth() + 48)))
  if not m:IsShown() then
    placeMini(m)
    m:Show()
  end
end

end -- ayarlar penceresi ve küçültme şeridi

---------------------------------------------------------------------------
-- Yıldızlılar: cevabı yıldızla, etiketle, sonra geri dönüp bak
--
-- Yıldızlanan cevap sorusuyla birlikte DB.starred'a kopyalanır: sohbet geçmişi
-- 200 satırda budanır, sohbet silinebilir; yıldızlılar kalır. entry.n ile bağlı.
---------------------------------------------------------------------------

do

local MAX_STARRED = 300
local ROW = 36 -- listede bir yıldızlı
local GOLD = "|cffffd200"

function Feat.starIndex(n)
  for i, s in ipairs(DB.starred or {}) do
    if s.n == n then
      return i
    end
  end
end

-- Cevabın sorusu: geçmişte cevaptan önceki ilk oyuncu satırı.
local function questionOf(session, entry)
  local h = session and session.history or {}
  for i = #h, 1, -1 do
    if h[i] == entry then
      for j = i - 1, 1, -1 do
        if h[j].k == "you" then
          return h[j].t
        elseif h[j].k == "claude" then
          return nil
        end
      end
    end
  end
end

function Feat.tagText(tags)
  return (tags and #tags > 0) and table.concat(tags, ", ") or ""
end

-- "farm, makro; #zindan" -> { "farm", "makro", "zindan" } (en fazla 6, tekrar yok)
function Feat.parseTags(text)
  local tags, seen = {}, {}
  for part in tostring(text or ""):gmatch("[^,;#]+") do
    local tag = strtrim(part)
    if #tag > 24 then
      tag = utf8sub(tag, 20):gsub("%.%.%.$", "")
    end
    if tag ~= "" and not seen[tag:lower()] and #tags < 6 then
      seen[tag:lower()] = true
      tags[#tags + 1] = tag
    end
  end
  return tags
end

-- on: true yıldızlar, false kaldırır, nil değiştirir.
function Feat.star(entry, session, on)
  DB.starred = DB.starred or {}
  local i = Feat.starIndex(entry.n)
  if on == nil then
    on = not i
  end
  if on and not i then
    table.insert(DB.starred, 1, {
      n = entry.n, sid = session and session.id, sname = session and session.name or "?",
      q = questionOf(session, entry), t = entry.t, at = time(), tags = {},
    })
    while #DB.starred > MAX_STARRED do
      table.remove(DB.starred)
    end
    display("sys", GOLD .. L"Yıldızlandı.|r Hepsi Yıldızlılar penceresinde (soldaki düğme ya da /ai yildiz). "
      .. actionLink("tag", entry.n, 0, L"Etiketle"))
  elseif not on and i then
    table.remove(DB.starred, i)
    display("sys", L"Yıldız kaldırıldı.")
  end
  Feat.starredRefresh()
end

-- Etiket kutusu: Enter kaydeder (yıldızlı değilse yıldızlar), Esc vazgeçer.
function Feat.editTags(entry, session)
  local f = Feat.tagFrame
  if not f then
    f = Feat.panel("ClaudeChatTags", 380, 104, "tagPos", { "CENTER", "CENTER", 0, 140 })
    Feat.tagFrame = f
    f.title:SetText(L"Etiketler")
    local edit = CreateFrame("EditBox", "ClaudeChatTagEdit", f, "InputBoxTemplate")
    edit:SetPoint("TOPLEFT", 20, -40)
    edit:SetPoint("TOPRIGHT", -16, -40)
    edit:SetHeight(20)
    edit:SetAutoFocus(false)
    edit:SetFontObject(chatFont)
    edit:SetScript("OnEnterPressed", function(self)
      local i = Feat.starIndex(f.entry.n)
      if not i then
        Feat.star(f.entry, f.session, true)
        i = Feat.starIndex(f.entry.n)
      end
      if i then
        DB.starred[i].tags = Feat.parseTags(self:GetText())
        local text = Feat.tagText(DB.starred[i].tags)
        display("sys", text ~= "" and (GOLD .. L"Etiketler:|r " .. text) or L"Etiketler kaldırıldı.")
      end
      self:ClearFocus()
      f:Hide()
      Feat.starredRefresh()
    end)
    edit:SetScript("OnEscapePressed", function(self)
      self:ClearFocus()
      f:Hide()
    end)
    Feat.flatInput(edit)
    local hint = f:CreateFontString(nil, "OVERLAY")
    hint:SetFontObject(buttonFontHighlight)
    hint:SetTextColor(0.55, 0.55, 0.55)
    hint:SetPoint("TOPLEFT", edit, "BOTTOMLEFT", -4, -8)
    hint:SetText(L"Virgülle ayır: farm, makro, zindan. Enter kaydeder, Esc vazgeçer.")
    f.edit = edit
  end
  f.entry, f.session = entry, session
  local i = Feat.starIndex(entry.n)
  f.edit:SetText(i and Feat.tagText(DB.starred[i].tags) or "")
  f:Show()
  f:Raise()
  f.edit:SetFocus()
  f.edit:HighlightText()
end

-- Pencere ----------------------------------------------------------------

local function matches(s, filter, tag)
  if tag then
    local found = false
    for _, t in ipairs(s.tags or {}) do
      if t:lower() == tag:lower() then
        found = true
      end
    end
    if not found then
      return false
    end
  end
  if filter == "" then
    return true
  end
  local hay = ((s.q or "") .. " " .. (s.t or "") .. " " .. (s.sname or "") .. " " .. Feat.tagText(s.tags)):lower()
  return hay:find(filter, 1, true) ~= nil
end

local function firstLine(text, max)
  local line = tostring(text or ""):match("[^\r\n]+") or ""
  return utf8sub(line, max)
end

local function showDetail(f)
  local s = f.selected
  local has = s ~= nil
  for _, b in ipairs(f.actions) do
    b:SetShown(has)
  end
  if not s then
    f.detail:SetText(#(DB.starred or {}) == 0
      and L"Henüz yıldızlı yok. Bir cevabın altındaki Yıldızla bağlantısına tıkla; Etiketle ile etiket ver."
      or L"Listeden birini seç.")
  else
    local tags = Feat.tagText(s.tags)
    f.detail:SetText(GOLD .. date("%d.%m.%Y %H:%M", s.at or 0) .. "|r  |cff8a8a8a" .. (s.sname or "")
      .. (tags ~= "" and ("  -  " .. tags) or "") .. "|r\n\n"
      .. (s.q and (L"|cff8cc8ffSoru:|r " .. s.q .. "\n\n") or "")
      .. L"|cffffb88cCevap:|r " .. tostring(s.t or ""))
  end
  local width = f.detailScroll:GetWidth() or 0
  if width > 20 then
    f.detail:SetWidth(width - 6)
  end
  f.detailChild:SetSize(math.max(1, width), (f.detail:GetStringHeight() or 0) + 8)
  f.detailScroll:SetVerticalScroll(0)
end

local function getRow(f, i)
  local row = f.rows[i]
  if row then
    return row
  end
  row = CreateFrame("Button", nil, f.list)
  row:SetHeight(ROW)
  local sel = row:CreateTexture(nil, "BACKGROUND")
  sel:SetAllPoints()
  sel:SetColorTexture(0.85, 0.47, 0.34, 0.2)
  row.sel = sel
  local hl = row:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.06)
  row.top = row:CreateFontString(nil, "OVERLAY")
  row.top:SetFontObject(buttonFont)
  row.top:SetPoint("TOPLEFT", 6, -4)
  row.top:SetPoint("RIGHT", -6, 0)
  row.top:SetJustifyH("LEFT")
  row.top:SetWordWrap(false)
  row.sub = row:CreateFontString(nil, "OVERLAY")
  row.sub:SetFontObject(buttonFontHighlight)
  row.sub:SetTextColor(0.75, 0.75, 0.75)
  row.sub:SetPoint("TOPLEFT", row.top, "BOTTOMLEFT", 0, -3)
  row.sub:SetPoint("RIGHT", -6, 0)
  row.sub:SetJustifyH("LEFT")
  row.sub:SetWordWrap(false)
  row:SetScript("OnClick", function(self)
    f.selected = self.item
    Feat.starredRefresh()
  end)
  f.rows[i] = row
  return row
end

function Feat.starredRefresh()
  local f = Feat.starredFrame
  if not f or not f:IsShown() then
    return
  end
  local filter = strtrim(f.search:GetText() or ""):lower()
  local shown = {}
  for _, s in ipairs(DB.starred or {}) do
    if matches(s, filter, f.tag) then
      shown[#shown + 1] = s
    end
  end
  local stillThere = false
  for _, s in ipairs(shown) do
    if s == f.selected then
      stillThere = true
    end
  end
  if not stillThere then
    f.selected = shown[1]
  end
  local width = f.listScroll:GetWidth() or 0
  for i, s in ipairs(shown) do
    local row = getRow(f, i)
    row.item = s
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW)
    row:SetWidth(math.max(50, width))
    local tags = Feat.tagText(s.tags)
    row.top:SetText(date("%d.%m %H:%M", s.at or 0) .. "  |cffbbbbbb" .. (s.sname or "") .. "|r"
      .. (tags ~= "" and ("  |cff8cc8ff" .. tags .. "|r") or ""))
    row.sub:SetText(firstLine(s.q or s.t, 90))
    row.sel:SetShown(s == f.selected)
    row:Show()
  end
  for i = #shown + 1, #f.rows do
    f.rows[i]:Hide()
  end
  f.list:SetSize(math.max(50, width), math.max(1, #shown * ROW))
  f.count:SetText(#shown .. " / " .. #(DB.starred or {}))
  f.tagButton:SetText(f.tag and (L"Etiket: " .. utf8sub(f.tag, 12)) or L"Etiket: hepsi")
  showDetail(f)
end

local function tagMenu(f)
  local counts, order = {}, {}
  for _, s in ipairs(DB.starred or {}) do
    for _, t in ipairs(s.tags or {}) do
      local key = t:lower()
      if not counts[key] then
        counts[key] = { name = t, n = 0 }
        order[#order + 1] = key
      end
      counts[key].n = counts[key].n + 1
    end
  end
  table.sort(order)
  local items = { { text = L"Hepsi", onClick = function()
    f.tag = nil
    Feat.starredRefresh()
  end } }
  for _, key in ipairs(order) do
    local c = counts[key]
    items[#items + 1] = { text = c.name .. "  |cff8a8a8a(" .. c.n .. ")|r", onClick = function()
      f.tag = c.name
      Feat.starredRefresh()
    end }
  end
  if #order == 0 then
    items[#items + 1] = { text = L"  (henüz etiket yok)", color = { 0.6, 0.6, 0.6 } }
  end
  openMenu(f.tagButton, items)
end

local function scrollable(parent)
  local scroll = CreateFrame("ScrollFrame", nil, parent)
  local child = CreateFrame("Frame", nil, scroll)
  child:SetSize(10, 10)
  scroll:SetScrollChild(child)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(self, delta)
    local range = self:GetVerticalScrollRange() or 0
    self:SetVerticalScroll(math.max(0, math.min(range, (self:GetVerticalScroll() or 0) - delta * ROW)))
  end)
  return scroll, child
end

local function createStarredWindow()
  local f = Feat.panel("ClaudeChatStarred", 600, 480, "starredPos", { "CENTER", "CENTER", 40, 10 })
  f.title:SetText(L"Yıldızlılar")
  f:SetToplevel(true)
  f:SetResizable(true)
  if f.SetResizeBounds then
    f:SetResizeBounds(380, 320, 1100, 900)
  elseif f.SetMinResize then
    f:SetMinResize(380, 320)
  end
  if DB.starredSize then
    f:SetSize(DB.starredSize[1], DB.starredSize[2])
  end
  local band = f:CreateTexture(nil, "BORDER")
  band:SetPoint("TOPLEFT", 1, -1)
  band:SetPoint("TOPRIGHT", -1, -1)
  band:SetHeight(31)
  band:SetColorTexture(1, 1, 1, 0.035)
  f.rows, f.actions = {}, {}

  -- Üstte: arama ve etiket süzgeci
  local search = CreateFrame("EditBox", "ClaudeChatStarSearch", f, "InputBoxTemplate")
  search:SetPoint("TOPLEFT", 20, -42)
  search:SetHeight(20)
  search:SetAutoFocus(false)
  search:SetFontObject(chatFont)
  search:SetScript("OnTextChanged", function()
    Feat.starredRefresh()
  end)
  search:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
  end)
  search:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
  end)
  Feat.flatInput(search)
  f.search = search
  local searchHint = f:CreateFontString(nil, "OVERLAY")
  searchHint:SetFontObject(buttonFontHighlight)
  searchHint:SetTextColor(0.45, 0.45, 0.45)
  searchHint:SetPoint("LEFT", search, "LEFT", 2, 0)
  searchHint:SetText(L"Ara: kelime, sohbet ya da etiket")
  search:HookScript("OnTextChanged", function(self)
    searchHint:SetShown((self:GetText() or "") == "")
  end)
  f.tagButton = makeButton(f, L"Etiket: hepsi", 130, function()
    tagMenu(f)
  end)
  f.tagButton:SetPoint("TOPRIGHT", -14, -42)
  f.count = f:CreateFontString(nil, "OVERLAY")
  f.count:SetFontObject(buttonFontHighlight)
  f.count:SetTextColor(0.55, 0.55, 0.55)
  f.count:SetPoint("RIGHT", f.tagButton, "LEFT", -8, 0)
  search:SetPoint("RIGHT", f.count, "LEFT", -12, 0)

  -- Orta: liste; altında seçilenin tamamı
  f.listScroll, f.list = scrollable(f)
  f.listScroll:SetPoint("TOPLEFT", 14, -70)
  f.listScroll:SetPoint("RIGHT", -14, 0)
  local sep = f:CreateTexture(nil, "BORDER")
  sep:SetHeight(1)
  sep:SetColorTexture(0.85, 0.47, 0.34, 0.35)
  sep:SetPoint("TOPLEFT", f.listScroll, "BOTTOMLEFT", 0, -4)
  sep:SetPoint("RIGHT", -14, 0)
  f.detailScroll, f.detailChild = scrollable(f)
  f.detailScroll:SetPoint("TOPLEFT", sep, "BOTTOMLEFT", 0, -6)
  f.detailScroll:SetPoint("BOTTOMRIGHT", -14, 36)
  f.detail = f.detailChild:CreateFontString(nil, "OVERLAY")
  f.detail:SetFontObject(chatFont)
  f.detail:SetJustifyH("LEFT")
  f.detail:SetJustifyV("TOP")
  f.detail:SetPoint("TOPLEFT")
  f.detail:SetTextColor(0.9, 0.9, 0.9)

  -- Altta: seçilen için işler
  local function selectedEntry()
    local s = f.selected
    local entry, session = findEntry(s and s.n or -1)
    return s, entry, session
  end
  local go = makeButton(f, L"Sohbete git", 96, function()
    local s, _, session = selectedEntry()
    local target = session and session.id or s.sid
    local exists = false
    for _, x in ipairs(DB.sessions) do
      if x.id == target then
        exists = true
      end
    end
    if exists then
      frame:Show()
      selectSession(target)
    else
      display("sys", L"Bu yıldızlının sohbeti silinmiş; cevap Yıldızlılar'da saklı.")
    end
  end)
  go:SetPoint("BOTTOMLEFT", 14, 10)
  local tag = makeButton(f, L"Etiketle", 74, function()
    local s, entry, session = selectedEntry()
    Feat.editTags(entry or { n = s.n, t = s.t }, session)
  end)
  tag:SetPoint("LEFT", go, "RIGHT", 6, 0)
  local copy = makeButton(f, L"Kopyala", 70, function()
    local s = f.selected
    Feat.copy({ t = (s.q and (L"Soru: " .. s.q .. "\n\n") or "") .. L"Cevap: " .. tostring(s.t or "") })
  end)
  copy:SetPoint("LEFT", tag, "RIGHT", 6, 0)
  local unstar = makeButton(f, L"Yıldızı kaldır", 104, function()
    local i = Feat.starIndex(f.selected.n)
    if i then
      table.remove(DB.starred, i)
    end
    f.selected = nil
    Feat.starredRefresh()
  end)
  unstar:SetPoint("LEFT", copy, "RIGHT", 6, 0)
  f.actions = { go, tag, copy, unstar }

  -- Liste üst yarı, ayrıntı alt yarı; pencereyle büyür.
  local function layout()
    local h = f:GetHeight() or 0
    f.listScroll:SetHeight(math.max(ROW * 2, math.floor((h - 120) * 0.45)))
    Feat.starredRefresh()
  end
  f:SetScript("OnSizeChanged", layout)

  local grip = CreateFrame("Button", nil, f)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -3, 3)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function()
    f:StartSizing("BOTTOMRIGHT")
  end)
  grip:SetScript("OnMouseUp", function()
    f:StopMovingOrSizing()
    f:SetUserPlaced(false)
    local p, _, rel, x, y = f:GetPoint(1)
    DB.starredPos = { p, rel, x, y }
    DB.starredSize = { math.floor(f:GetWidth() + 0.5), math.floor(f:GetHeight() + 0.5) }
  end)
  f:SetScript("OnShow", function()
    layout()
    if Feat.starButton then
      Feat.starButton:LockHighlight()
    end
  end)
  f:SetScript("OnHide", function()
    if Feat.starButton then
      Feat.starButton:UnlockHighlight()
    end
  end)
  return f
end

-- /ai kısa ve genel: başka bir addon da tanımlamışsa oyun ikisinden birini seçer,
-- hangisi olduğu belli olmaz. Oyuna girişte bakılır, çakışma varsa bir kez söylenir.
function Feat.slashConflict()
  for name in pairs(SlashCmdList) do
    if name ~= "CLAUDECHAT" then
      for i = 1, 20 do
        local cmd = _G["SLASH_" .. name .. i]
        if type(cmd) ~= "string" then
          break
        end
        if cmd:lower() == "/ai" then
          return name
        end
      end
    end
  end
end

-- show: true her zaman açar; yoksa açıkken kapatır.
function Feat.openStarred(show)
  local f = Feat.starredFrame
  if not f then
    f = createStarredWindow()
    Feat.starredFrame = f
    f:Hide()
  end
  if f:IsShown() and not show then
    f:Hide()
  else
    f:Show()
    f:Raise()
  end
end

end -- yıldızlılar bloğu


---------------------------------------------------------------------------
-- Pencere
---------------------------------------------------------------------------

local function savePosition()
  local point, _, relPoint, x, y = frame:GetPoint(1)
  DB.pos = { point, relPoint, x, y }
  DB.width, DB.height = frame:GetWidth(), frame:GetHeight()
end

-- Pencere birkaç parçada kurulur: Lua 5.1'de bir fonksiyon en fazla 60 dış
-- değişken (upvalue) kullanabilir; tek parça kurulum bu sınırı aşıyordu.
local function createWindow()
  frame = CreateFrame("Frame", "ClaudeChatFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  frame:SetSize(DB.width or DEFAULT_W, DB.height or DEFAULT_H)
  if DB.pos then
    frame:SetPoint(DB.pos[1], UIParent, DB.pos[2], DB.pos[3], DB.pos[4])
  else
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
  end
  frame:SetFrameStrata("MEDIUM")
  frame:SetToplevel(true)
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:SetResizable(true)
  if frame.SetResizeBounds then
    frame:SetResizeBounds(MIN_W, MIN_H, 1400, 1000)
  elseif frame.SetMinResize then
    frame:SetMinResize(MIN_W, MIN_H)
  end
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    self:SetUserPlaced(false)
    savePosition()
  end)
  frame:SetScript("OnShow", function()
    DB.shown = true
    DB.minimized, Feat.miniNew = nil, nil -- küçültme şeridi kalkar
    Feat.updateMini()
    currentSession().unread = nil
    refreshList()
    updateOfferBar() -- minimap'teki öneri noktası söner
    K:CheckApp(updateAppLabel)
    Feat.stick() -- pencere kapalıyken gelen cevaplar boş görünmesin
  end)
  frame:SetScript("OnHide", function(self)
    if menu then
      menu:Hide()
    end
    if not self:IsShown() then -- Alt+Z'de pencere açık sayılır
      DB.shown = false
    end
    Feat.windowHidden(self)
  end)
  -- Dar pencerede sohbet listesi kendiliğinden kapanır (Feat.applySidebar).
  frame:SetScript("OnSizeChanged", function()
    Feat.windowResized()
  end)
  makeBackdrop(frame, 0.9)
  -- Başlık şeridi: biraz açık zemin, altında ince turuncu çizgi
  local band = frame:CreateTexture(nil, "BORDER")
  band:SetPoint("TOPLEFT", 1, -1)
  band:SetPoint("TOPRIGHT", -1, -1)
  band:SetHeight(29)
  band:SetColorTexture(1, 1, 1, 0.04)
  local line = frame:CreateTexture(nil, "BORDER")
  line:SetPoint("TOPLEFT", band, "BOTTOMLEFT", 0, 0)
  line:SetPoint("TOPRIGHT", band, "BOTTOMRIGHT", 0, 0)
  line:SetHeight(1)
  line:SetColorTexture(0.85, 0.47, 0.34, 0.45)
  tinsert(UISpecialFrames, "ClaudeChatFrame") -- Escape pencereyi kapatır
end

-- Üst çubuk: başlık, uygulama durumu, Sohbetler, Ayarlar, küçült, kapat
local function createTopBar()
  local icon = frame:CreateTexture(nil, "ARTWORK")
  icon:SetSize(16, 16)
  icon:SetPoint("TOPLEFT", 9, -7)
  icon:SetTexture(ICON)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("LEFT", icon, "RIGHT", 6, 0)
  title:SetText(TITLE)

  local close = makeButton(frame, "x", 22, function()
    frame:Hide()
  end)
  close:SetPoint("TOPRIGHT", -5, -5)
  -- Küçült: pencere ekranda küçük bir şeride döner, tıklayınca geri açılır.
  local mini = makeButton(frame, "", 22, function()
    Feat.minimize()
  end)
  mini:SetPoint("RIGHT", close, "LEFT", -3, 0)
  local bar = mini:CreateTexture(nil, "OVERLAY")
  bar:SetSize(9, 2)
  bar:SetPoint("CENTER", 0, -3)
  bar:SetColorTexture(1, 0.82, 0, 1)

  -- Yardım: ayrı pencerede, sohbete yazılmaz.
  Feat.helpButton = makeButton(frame, "?", 22, function()
    Feat.openHelp()
  end)
  Feat.helpButton:SetPoint("RIGHT", mini, "LEFT", -3, 0)

  settingsButton = makeButton(frame, L"Ayarlar", 72, function()
    Feat.openSettings()
  end)
  settingsButton:SetPoint("RIGHT", Feat.helpButton, "LEFT", -6, 0)

  chatsButton = makeButton(frame, L"Sohbetler", 82, function()
    Feat.toggleSidebar()
  end)
  chatsButton:SetPoint("RIGHT", settingsButton, "LEFT", -4, 0)

  appLabel = frame:CreateFontString(nil, "OVERLAY")
  appLabel:SetFontObject(chatFont)
  appLabel:SetPoint("LEFT", title, "RIGHT", 10, 0)
  appLabel:SetPoint("RIGHT", chatsButton, "LEFT", -8, 0)
  appLabel:SetJustifyH("LEFT")
  appLabel:SetWordWrap(false)
end

-- Sol: sohbet listesi
local function createSidebar()
  side = CreateFrame("Frame", nil, frame, BackdropTemplateMixin and "BackdropTemplate" or nil)
  side:SetPoint("TOPLEFT", 10, -36)
  side:SetPoint("BOTTOMLEFT", 10, 10)
  side:SetWidth(SIDEBAR_W)
  makeBackdrop(side, 0.35)
  if side.SetBackdropBorderColor then
    side:SetBackdropBorderColor(0.45, 0.45, 0.45, 0.8)
  end

  local newButton = makeButton(side, L"+ Yeni sohbet", SIDEBAR_W - 16, function()
    openNewSession()
    input:SetFocus()
  end)
  newButton:SetPoint("TOP", 0, -8)
  -- Yıldızlanan cevaplar: aranır, etikete göre süzülür.
  Feat.starButton = makeButton(side, L"Yıldızlılar", SIDEBAR_W - 16, function()
    Feat.openStarred()
  end)
  Feat.starButton:SetPoint("TOP", newButton, "BOTTOM", 0, -4)

  -- Şablonsuz kaydırma: fare tekeriyle. (Hazır kaydırma şablonları sürümler arasında değişiyor.)
  local scroll = CreateFrame("ScrollFrame", nil, side)
  scroll:SetPoint("TOPLEFT", 6, -58)
  scroll:SetPoint("BOTTOMRIGHT", -6, 8)
  list = CreateFrame("Frame", nil, scroll)
  list:SetSize(SIDEBAR_W - 12, 10)
  scroll:SetScrollChild(list)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(self, delta)
    local range = self:GetVerticalScrollRange() or 0
    local y = (self:GetVerticalScroll() or 0) - delta * ROW_H
    self:SetVerticalScroll(math.max(0, math.min(range, y)))
  end)
end

-- Sağ: seçili sohbetin başlığı (tıklayınca adı değişir)
local function createChatHeader()
  main = CreateFrame("Frame", nil, frame)
  main:SetPoint("BOTTOMRIGHT", -10, 10)

  titleButton = CreateFrame("Button", nil, main)
  titleButton:SetPoint("TOPLEFT", 0, 0)
  titleButton:SetPoint("TOPRIGHT", 0, 0)
  titleButton:SetHeight(24)
  local titleHl = titleButton:CreateTexture(nil, "HIGHLIGHT")
  titleHl:SetAllPoints()
  titleHl:SetColorTexture(1, 1, 1, 0.06)
  chatTitle = titleButton:CreateFontString(nil, "OVERLAY")
  chatTitle:SetFontObject(titleFont)
  chatTitle:SetPoint("LEFT", 4, 0)
  chatTitle:SetPoint("RIGHT", -122, 0)
  chatTitle:SetJustifyH("LEFT")
  chatTitle:SetWordWrap(false)

  -- Başlığın sağında: bu sohbetin hafızası (gerçek Claude oturumu) açık mı
  memButton = makeButton(main, "", 112, function(_, mouse)
    if mouse == "RightButton" then
      Side.openOnPC() -- sağ tık: bu sohbetin Claude oturumunu bilgisayarda aç
    else
      toggleMemory()
    end
  end)
  memButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  memButton:SetPoint("RIGHT", titleButton, "RIGHT", -2, 0)
  memButton:SetFrameLevel(titleButton:GetFrameLevel() + 2)
  memButton:SetScript("OnEnter", function(self)
    local hint = Feat.hint
    if not hint then
      return
    end
    hint.text:SetText(Feat.memHint())
    hint:SetSize(250, hint.text:GetStringHeight() + 20)
    hint:ClearAllPoints()
    hint:SetPoint("TOPRIGHT", self, "BOTTOMRIGHT", 0, -2)
    hint:Show()
  end)
  memButton:SetScript("OnLeave", function()
    if Feat.hint then
      Feat.hint:Hide()
    end
  end)

  renameBox = CreateFrame("EditBox", "ClaudeChatRename", main, "InputBoxTemplate")
  renameBox:SetPoint("TOPLEFT", 8, -2)
  renameBox:SetPoint("TOPRIGHT", -120, -2)
  renameBox:SetHeight(20)
  renameBox:SetAutoFocus(false)
  renameBox:SetFontObject(chatFont)
  renameBox:Hide()
  local function endRename()
    renameBox:Hide()
    titleButton:Show()
  end
  renameBox:SetScript("OnEnterPressed", function(self)
    local name = clean(self:GetText())
    if name ~= "" then
      local session = currentSession()
      session.name = utf8sub(name, 40)
      chatTitle:SetText(session.name)
      refreshList()
    end
    self:ClearFocus()
  end)
  renameBox:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
  end)
  renameBox:SetScript("OnEditFocusLost", endRename)
  Feat.flatInput(renameBox) -- odak kancaları SetScript'lerden sonra
  titleButton:SetScript("OnClick", function()
    titleButton:Hide()
    renameBox:SetText(currentSession().name)
    renameBox:Show()
    renameBox:SetFocus()
    renameBox:HighlightText()
  end)
end

-- Alt çubuklar: durum satırı, araç çubuğu, akıllı öneri şeridi
-- Durum satırı (ipuçları burada) sabit yükseklikte: dar pencerede iki, genişte bir satır;
-- sığmayan yazı kesilir. Yazıya göre büyüyüp küçülseydi üstündeki düğmeler ve öneri
-- şeridi kayar, fare üstünde durduğu bağlantıdan çıkıp yeniden girer, ipucu yanıp söner.
function Feat.statusHeight(width)
  if not status then
    return
  end
  local _, size = status:GetFont()
  size = tonumber(size) or DB.fontSize or 13
  local lines = (tonumber(width) or status:GetWidth() or 0) < 600 and 2 or 1
  status:SetHeight(math.ceil(size * 1.3) * lines)
  if status.SetMaxLines then
    status:SetMaxLines(lines)
  end
end

local function createBottomBars()
  status = main:CreateFontString(nil, "OVERLAY")
  status:SetFontObject(chatFont)
  status:SetJustifyH("LEFT")
  status:SetJustifyV("BOTTOM")
  status:SetWordWrap(true)

  -- Durum satırının üstü: Görev ekle, Hazır sorular
  toolbar = CreateFrame("Frame", nil, main)
  toolbar:SetHeight(20)
  toolbar:SetPoint("BOTTOMLEFT", status, "TOPLEFT", -4, 4)
  toolbar:SetPoint("BOTTOMRIGHT", status, "TOPRIGHT", 4, 4)
  questButton = makeButton(toolbar, L"Ekle", 92, questMenu) -- çanta ya da görev
  questButton:SetPoint("LEFT", 0, 0)
  quickButton = makeButton(toolbar, L"Hazır sorular", 108, quickMenu)
  quickButton:SetPoint("LEFT", questButton, "RIGHT", 4, 0)
  Shot.button = makeButton(toolbar, L"Ekran ekle", 100, function(_, mouse)
    if mouse == "RightButton" then
      Shot.clear()
    else
      Shot.start()
    end
  end)
  Shot.button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  Shot.button:SetPoint("LEFT", quickButton, "RIGHT", 4, 0)
  local stopButton = makeButton(toolbar, L"Sesi durdur", 92, stopSpeech)
  stopButton:SetPoint("RIGHT", 0, 0)
  -- Durum satırının sağında: bu sohbette bekleyen soru varken "Vazgeç"
  Side.cancelButton = makeButton(main, L"Vazgeç", 70, Side.cancel)
  Side.cancelButton:SetPoint("RIGHT", status, "RIGHT", 0, 0)
  Side.cancelButton:Hide()
  -- Dar pencerede düğmeler üst üste binmesin: önce Sesi durdur, sonra Ekran ekle, en son
  -- Hazır sorular gizlenir (tuş atamaları ve /ai dur, /ai ekran kalır).
  toolbar:SetScript("OnSizeChanged", function(self, width)
    width = width or self:GetWidth()
    Feat.statusHeight(width - 8) -- araç çubuğu durum satırından 8 piksel geniş
    stopButton:SetShown(width >= 410)
    Shot.button:SetShown(width >= 314)
    quickButton:SetShown(width >= 208)
  end)

  -- Araç çubuğunun üstü: akıllı öneri şeridi (öneri yokken gizli)
  offerBar = CreateFrame("Frame", nil, main, BackdropTemplateMixin and "BackdropTemplate" or nil)
  offerBar:SetHeight(26)
  offerBar:SetPoint("BOTTOMLEFT", toolbar, "TOPLEFT", 0, 4)
  offerBar:SetPoint("BOTTOMRIGHT", toolbar, "TOPRIGHT", 0, 4)
  makeBackdrop(offerBar, 0.6)
  if offerBar.SetBackdropBorderColor then
    offerBar:SetBackdropBorderColor(1, 0.82, 0, 0.8)
  end
  local offerClose = makeButton(offerBar, "x", 24, offerDismiss)
  offerClose:SetPoint("RIGHT", -4, 0)
  local offerAskButton = makeButton(offerBar, L"Sor", 46, offerAsk)
  offerAskButton:SetPoint("RIGHT", offerClose, "LEFT", -2, 0)
  offerText = offerBar:CreateFontString(nil, "OVERLAY")
  offerText:SetFontObject(buttonFont)
  offerText:SetPoint("LEFT", 8, 0)
  offerText:SetPoint("RIGHT", offerAskButton, "LEFT", -6, 0)
  offerText:SetJustifyH("LEFT")
  offerText:SetWordWrap(false)
  offerBar:EnableMouse(true)
  offerBar:SetScript("OnEnter", function()
    if offers[1] then
      setStatus(L"Sorulacak: " .. offers[1].question, 1, 0.82, 0)
    end
  end)
  offerBar:SetScript("OnLeave", function()
    readyStatus()
  end)
  offerBar:Hide()
end

-- Orta: mesajlar ya da ayarlar; en altta yazma kutusu
local function createChatArea()
  messages = CreateFrame("ScrollingMessageFrame", nil, main)
  messages:SetPoint("TOPLEFT", titleButton, "BOTTOMLEFT", 2, -4)
  messages:SetPoint("BOTTOMRIGHT", toolbar, "TOPRIGHT", -2, 4)
  messages:SetFontObject(messageFont(DB.fontSize))
  -- Cevap altındaki bağlantılar tıklanabilsin; boş yerden sürükleyince pencere taşınır.
  messages:SetHyperlinksEnabled(true)
  messages:EnableMouse(true)
  messages:SetScript("OnHyperlinkClick", onLink)
  messages:SetScript("OnHyperlinkEnter", onLinkEnter)
  messages:SetScript("OnHyperlinkLeave", onLinkLeave)
  -- Link üstünde basıp fare biraz kayınca WoW bunu sürükleme sayar: link çalışmaz, pencere
  -- kıpırdar. Fare bir linkin üstündeyken sürükleme pencereyi taşımaz, link tıklanmış sayılır;
  -- aynı basışta asıl tık da gelirse onLink onu bir kez daha çalıştırmaz (Feat.dragLink).
  messages:RegisterForDrag("LeftButton")
  messages:SetScript("OnDragStart", function()
    local data = Feat.overLink
    if data then
      onLink(messages, data, nil, "LeftButton")
      Feat.dragLink = { data = data, at = GetTime() }
      return
    end
    Feat.chatMoving = true
    frame:StartMoving()
  end)
  messages:SetScript("OnDragStop", function()
    if not Feat.chatMoving then
      return
    end
    Feat.chatMoving = nil
    frame:StopMovingOrSizing()
    frame:SetUserPlaced(false)
    savePosition()
  end)
  messages:SetJustifyH("LEFT")
  messages:SetFading(false)
  messages:SetMaxLines(3000) -- cevaplar satır satır yazıldığı için bol tutulur
  if messages.SetIndentedWordWrap then
    messages:SetIndentedWordWrap(true)
  end
  messages:EnableMouseWheel(true)
  messages:SetScript("OnMouseWheel", function(self, delta)
    for _ = 1, 3 do
      if delta > 0 then
        self:ScrollUp()
      else
        self:ScrollDown()
      end
    end
    Feat.updateDown()
  end)
  -- Pencere boyutu değişince: en alttaysa en altta kalsın. (HookScript: çerçevenin kendi
  -- yerleşim işleyicisi bozulmasın.)
  messages:HookScript("OnSizeChanged", function()
    Feat.follow(Feat.atBottom())
  end)
  -- Yukarı kaydırılmışken: tek tıkla en alta in (yeni satır geldiyse "Yeni mesaj").
  Feat.downButton = makeButton(messages, L"En alta in", 84, function() -- ayarlar açılınca mesajlarla gizlenir
    Feat.stick()
  end)
  Feat.downButton:SetPoint("BOTTOMRIGHT", messages, "BOTTOMRIGHT", -4, 4)
  Feat.downButton:SetFrameLevel(messages:GetFrameLevel() + 5)
  Feat.downButton:Hide()

  input = CreateFrame("EditBox", "ClaudeChatInput", main, "InputBoxTemplate")
  input:SetPoint("BOTTOMLEFT", 8, 0)
  input:SetPoint("BOTTOMRIGHT", -20, 0)
  input:SetHeight(20)
  input:SetAutoFocus(false)
  input:SetMaxLetters(0)
  if input.SetMaxBytes then
    input:SetMaxBytes(0)
  end
  input:SetFontObject(chatFont)
  Feat.flatInput(input)
  input:SetScript("OnEnterPressed", onEnterPressed)
  input:SetScript("OnEscapePressed", onEscapePressed)
  input:SetScript("OnTextChanged", onTextChanged)
  input:SetScript("OnKeyDown", onKeyDown)
  -- Durum satırı yazma kutusunun hemen üstünde; kutu büyük yazıda büyür.
  status:SetPoint("BOTTOMLEFT", input, "TOPLEFT", -4, 6)
  status:SetPoint("BOTTOMRIGHT", input, "TOPRIGHT", 16, 6)

  local grip = CreateFrame("Button", nil, frame)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -4, 4)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function()
    frame:StartSizing("BOTTOMRIGHT")
  end)
  grip:SetScript("OnMouseUp", function()
    frame:StopMovingOrSizing()
    frame:SetUserPlaced(false)
    savePosition()
  end)

end

local function createUI()
  createWindow()
  createTopBar()
  createSidebar()
  createChatHeader()
  createBottomBars()
  createChatArea()
  Feat.applySidebar(true)
  titleButton:SetHeight(math.max(24, DB.fontSize + 10))
  renameBox:SetHeight(math.max(20, DB.fontSize + 8))
  input:SetHeight(math.max(20, DB.fontSize + 8))
end

function toggle()
  if frame:IsShown() then
    frame:Hide()
  else
    frame:Show()
  end
end

-- Oyunun addon bölmesi (AddonCompartment) ve tuş ataması (Bindings.xml) için.
function ClaudeChat_Toggle()
  if frame then
    toggle()
  end
end

function ClaudeChat_Focus()
  if not frame then
    return
  end
  frame:Show()
  showChat()
  -- Bir kare bekle: tuşun harfi kutuya düşmesin.
  C_Timer.After(0, function()
    input:SetFocus()
  end)
end

function ClaudeChat_StopSpeech()
  if frame then
    stopSpeech()
  end
end

-- Açık olan oyun penceresinin (yetenek ağacı, eşya, harita) görüntüsünü alıp soru yazdırır.
function ClaudeChat_Shot()
  if frame then
    Shot.start()
  end
end

-- Tuş atamaları ekranındaki adlar (oyunun varsayılan fontunda ğ, ş, ı yok).
BINDING_HEADER_CLAUDECHAT = TITLE
BINDING_NAME_CLAUDECHAT_TOGGLE = "Pencereyi aç / kapat"
BINDING_NAME_CLAUDECHAT_FOCUS = "Aç ve soru yaz"
BINDING_NAME_CLAUDECHAT_STOP = "Sesi durdur"
BINDING_NAME_CLAUDECHAT_SHOT = "Ekran görüntüsüyle sor"

---------------------------------------------------------------------------
-- Minimap simgesi
---------------------------------------------------------------------------

function placeMinimapButton()
  local angle = math.rad(DB.minimapAngle or DEFAULT_BUTTON_ANGLE)
  local radius = (Minimap:GetWidth() / 2) + 5
  minimapButton:ClearAllPoints()
  minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
  if DB.hideButton then
    minimapButton:Hide()
  else
    minimapButton:Show()
  end
end

local function followCursor()
  local mx, my = Minimap:GetCenter()
  local px, py = GetCursorPosition()
  local scale = Minimap:GetEffectiveScale()
  px, py = px / scale, py / scale
  DB.minimapAngle = math.deg(math.atan2(py - my, px - mx)) % 360
  placeMinimapButton()
end

-- GameTooltip'in fontunda Türkçe harfler olmayabilir; kendi ipucu kutumuzu
-- Türkçe destekli fontla çiziyoruz.
local function createHint()
  local hint = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  hint:SetFrameStrata("TOOLTIP")
  hint:SetClampedToScreen(true)
  makeBackdrop(hint, 0.9)
  hint.text = hint:CreateFontString(nil, "OVERLAY")
  hint.text:SetFontObject(chatFont)
  hint.text:SetJustifyH("LEFT")
  hint.text:SetWidth(230)
  hint.text:SetPoint("TOPLEFT", 10, -10)
  hint:Hide()
  return hint
end

local function createMinimapButton()
  local b = CreateFrame("Button", "ClaudeChatMinimapButton", Minimap)
  minimapButton = b
  b:SetSize(31, 31)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  local bg = b:CreateTexture(nil, "BACKGROUND")
  bg:SetSize(20, 20)
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  bg:SetPoint("TOPLEFT", 7, -5)

  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetSize(17, 17)
  icon:SetTexture(ICON)
  icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
  icon:SetPoint("TOPLEFT", 7, -6)

  local border = b:CreateTexture(nil, "OVERLAY")
  border:SetSize(53, 53)
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetPoint("TOPLEFT")

  -- Pencere kapalıyken gelen akıllı öneri: simgede sarı nokta.
  minimapDot = b:CreateTexture(nil, "OVERLAY", nil, 7)
  minimapDot:SetSize(7, 7)
  minimapDot:SetPoint("TOPLEFT", 21, -5)
  minimapDot:SetColorTexture(1, 0.82, 0, 1)
  minimapDot:Hide()

  local hint = createHint()
  Feat.hint = hint -- küçültme şeridi de kullanır

  b:SetScript("OnClick", function(_, button)
    if button == "RightButton" then
      frame:Show()
      showChat()
      input:SetFocus()
    else
      toggle()
    end
  end)
  b:SetScript("OnDragStart", function(self)
    hint:Hide()
    self:SetScript("OnUpdate", followCursor)
  end)
  b:SetScript("OnDragStop", function(self)
    self:SetScript("OnUpdate", nil)
  end)
  b:SetScript("OnEnter", function(self)
    hint.text:SetText(
      "|cffffb88c" .. TITLE .. "|r\n"
        .. L"Sol tık: pencereyi aç / kapat\n"
        .. L"Sağ tık: aç ve yazmaya başla\n"
        .. L"Sürükle: simgeyi taşı\n"
        .. (offers[1] and (L"|cffffd100Öneri: " .. offers[1].text .. "|r\n") or "")
        .. "|cffaaaaaa" .. (status:GetText() or "") .. "|r"
    )
    hint:SetSize(250, hint.text:GetStringHeight() + 20)
    hint:ClearAllPoints()
    hint:SetPoint("TOPRIGHT", self, "BOTTOMLEFT", 0, 0)
    hint:Show()
  end)
  b:SetScript("OnLeave", function()
    hint:Hide()
  end)

  placeMinimapButton()
end

---------------------------------------------------------------------------
-- Komutlar ve açılış
---------------------------------------------------------------------------

local function printStatus()
  local p = function(msg)
    print("|cffd97757" .. TITLE .. ":|r " .. msg)
  end
  p(L"sürüm " .. VERSION .. L", uygulama: " .. K:AppState())
  local voice = K:FindVoice() and L"kurulu" or L"kurulu değil (Ctrl+C yedeği kullanılır)"
  if K.voiceBroken then
    voice = voice .. L", ama bu oturumda soru ulaştırmadı (Ctrl+C kullanılıyor; /reload sıfırlar)"
  end
  p(L"görünmez ses: " .. voice)
  p(L"oyun sesi: " .. (K.soundOK and L"açık" or L"kapalı") .. L", sıradaki zil: " .. tostring(DB.nextSig) .. "/" .. K.SIGNALS)
  p(L"kullanılan posta kutusu: " .. tostring(K.usedSlots or 0) .. "/" .. K.SLOTS)
  local count = 0
  for _ in pairs(DB.pending) do
    count = count + 1
  end
  p(L"cevap bekleyen soru: " .. count)
end

-- /ai sağlayıcıdan bağımsız ana komut; /claude eski alışkanlık için, /sor doğrudan soru için.
-- Alt komutların Türkçesi ve İngilizcesi ikisi de çalışır (arayüz dili ne olursa olsun).
SLASH_CLAUDECHAT1 = "/ai"
SLASH_CLAUDECHAT2 = "/claude"
SLASH_CLAUDECHAT3 = "/sor"
SLASH_CLAUDECHAT4 = "/aisohbet" -- /ai başka bir addon'la çakışırsa yedek
SLASH_CLAUDECHAT5 = "/aichat" -- aynı yedek, İngilizce
SlashCmdList.CLAUDECHAT = function(msg)
  msg = strtrim(msg or "")
  local lower = msg:lower()
  if msg == "" then
    toggle()
    return
  end
  if lower == "yardim" or lower == "yardım" or lower == "help" then
    Feat.openHelp(true)
    return
  end
  if lower == "durum" or lower == "status" then
    printStatus()
    return
  end
  if lower == "yildiz" or lower == "yıldız" or lower == "yildizlilar" or lower == "yıldızlılar" or lower == "yildizli"
    or lower == "star" or lower == "stars" or lower == "starred" then
    Feat.openStarred(true)
    return
  end
  if lower == "ayarlar" or lower == "settings" then
    Feat.openSettings(true)
    return
  end
  if lower == "yeni" or lower == "new" then
    frame:Show()
    openNewSession()
    return
  end
  if lower == "temizle" or lower == "clear" then
    local session = currentSession()
    wipe(session.history)
    session.updated = time()
    newChatKey(session) -- temizlenen sohbet yeni bir Claude oturumuyla başlar
    frame:Show()
    showChat()
    renderSession()
    return
  end
  if lower == "sus" or lower == "dur" or lower == "stop" then
    stopSpeech()
    return
  end
  if lower == "ekran" or lower == "screen" or lower == "screenshot" then
    Shot.start()
    return
  end
  if lower == "test" or lower == "sinama" or lower == "sınama" then
    Feat.selfTest()
    return
  end
  local word, rest = msg:match("^%s*(%S+)%s*(.-)%s*$")
  word = (word or ""):lower()
  if word == "rehber" or word == "guide" then
    frame:Show()
    showChat()
    Guide.command(rest or "")
    return
  end
  if word == "hatirlat" or word == "hatırlat" or (word == "remind" and (rest == "" or rest == "delete" or rest == "clear")) then
    Remind.command(rest or "")
    return
  end
  if word == "cevir" or word == "çevir" or word == "translate" then
    Tr.toEnglish(rest or "")
    return
  end
  if (word == "cubuk" or word == "çubuk" or word == "bar") and ((rest or ""):lower():find("^geri") or (rest or ""):lower():find("^undo")) then
    Feat.undoBar() -- /ai cubuk geri: son yetenek dizilimini geri al
    return
  end
  if word == "zindan" or word == "kart" or word == "dungeon" then
    -- /ai zindan: bulunduğun zindan; /ai zindan <ad>; sona "yenile" eklenirse yeniden sorar
    local name, again = (rest or ""), false
    if name:lower():find("%s*yenile$") then
      name, again = name:gsub("%s*[Yy]enile$", ""), true
    elseif name:lower():find("%s*refresh$") then
      name, again = name:gsub("%s*[Rr]efresh$", ""), true
    end
    Feat.card(name, again)
    return
  end
  if lower == "vazgec" or lower == "vazgeç" or lower == "iptal" or lower == "cancel" then
    Side.cancel()
    return
  end
  if lower == "bilgisayarda" or lower == "pc" then
    Side.openOnPC()
    return
  end
  if lower == "oku" or lower == "read" then
    local history = currentSession().history
    for i = #history, 1, -1 do
      if history[i].k == "claude" then
        readAloud(history[i])
        return
      end
    end
    print(TITLE .. L": bu sohbette okunacak cevap yok.")
    return
  end
  if lower == "buton" or lower == "simge" or lower == "button" or lower == "icon" then
    DB.hideButton = not DB.hideButton
    placeMinimapButton()
    print(TITLE .. L": minimap simgesi " .. (DB.hideButton and L"gizlendi (/ai buton ile geri gelir)." or L"gösteriliyor."))
    return
  end
  -- Sohbet kutusu kapandıktan sonra odağı kendi kutumuza almak için bir kare bekle.
  C_Timer.After(0, function()
    ask(msg)
  end)
end

-- Dosya düzeyinde kurulan yazılar: dil belli olunca (ADDON_LOADED) bir kez çevrilir.
function Feat.localize()
  if Feat.lang() == "tr" then
    return
  end
  TITLE = L(TITLE)
  TEXT_READY, TEXT_SENT, TEXT_COPY = L(TEXT_READY), L(TEXT_SENT), L(TEXT_COPY)
  for _, v in pairs(APP_TEXT) do
    v[1] = L(v[1])
  end
  for k, v in pairs(PREFIX) do
    PREFIX[k] = L(v)
  end
  for _, q in ipairs(QUICK_QUESTIONS) do
    q[1], q[2] = L(q[1]), L(q[2])
  end
  for _, t in ipairs({ Tr.MODE_TEXT, Remind.WHEN, CHANNEL_NAMES }) do
    for k, v in pairs(t) do
      t[k] = L(v)
    end
  end
  BINDING_HEADER_CLAUDECHAT = TITLE
  BINDING_NAME_CLAUDECHAT_TOGGLE = L(BINDING_NAME_CLAUDECHAT_TOGGLE)
  BINDING_NAME_CLAUDECHAT_FOCUS = L(BINDING_NAME_CLAUDECHAT_FOCUS)
  BINDING_NAME_CLAUDECHAT_STOP = L(BINDING_NAME_CLAUDECHAT_STOP)
  BINDING_NAME_CLAUDECHAT_SHOT = L(BINDING_NAME_CLAUDECHAT_SHOT)
end

local function loadDB()
  ClaudeChatDB = ClaudeChatDB or {}
  DB = ClaudeChatDB
  Feat.resetLang() -- dil seçimi DB'de; oyun açılırken otomatiğe bakılmış olabilir
  Feat.localize()
  DB.fontSize = DB.fontSize or 13
  DB.pending = DB.pending or {}
  DB.sessions = DB.sessions or {}
  if #DB.sessions == 0 then
    newSession()
    if DB.history then -- 0.1 sürümünden kalan tek geçmiş
      DB.sessions[1].history = DB.history
    end
  end
  for _, s in ipairs(DB.sessions) do
    if not s.id then -- 0.2 öncesi sohbetler
      DB.sessionCounter = (DB.sessionCounter or 0) + 1
      s.id = DB.sessionCounter
    end
    s.updated = s.updated or 0
    if not s.cid then -- 0.3 öncesi sohbetler
      newChatKey(s)
    end
    if s.mem == nil then
      s.mem = DB.memDefault ~= false
    end
    if type(s.history) ~= "table" then
      s.history = {}
    end
    -- 0.1'den kalan bozuk satırları ayıkla: her satır { k = tür, t = metin }
    for i = #s.history, 1, -1 do
      local e = s.history[i]
      if type(e) ~= "table" or type(e.t) ~= "string" then
        table.remove(s.history, i)
      end
    end
  end
  DB.history = nil
  DB.settings = nil -- 0.2'de Claude ayarları uygulamaya taşındı
  if DB.sidebar == nil then
    DB.sidebar = true
  end
  if DB.width and DB.width < MIN_W then -- 0.1'in dar penceresi: yeni varsayılan boyut
    DB.width, DB.height = nil, nil
  end
  if not DB.current or not DB.sessions[DB.current] then
    DB.current = #DB.sessions
  end
  for id, p in pairs(DB.pending) do
    if type(p) ~= "table" or time() - (p.at or 0) > PENDING_TIMEOUT then
      DB.pending[id] = nil
    end
  end
end

-- Oyunun Ayarlar > AddOns listesinde AI Sohbet sayfası (WoWTR'nin yaptığı gibi): kısa
-- tanıtım ve addon'un kendi pencerelerini açan düğmeler. Ayarların kendisi addon'un
-- penceresinde; düğme oyunun menülerini kapatıp onu açar.
do
  local function closeGameMenus()
    for _, f in ipairs({ SettingsPanel, InterfaceOptionsFrame, GameMenuFrame }) do
      if f and f.IsShown and f:IsShown() then
        pcall(HideUIPanel, f)
      end
    end
  end

  local function panelText(parent, font, anchor, y)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFontObject(font)
    fs:SetPoint("TOPLEFT", anchor, anchor == parent and "TOPLEFT" or "BOTTOMLEFT", anchor == parent and 20 or 0, y)
    fs:SetPoint("RIGHT", parent, "RIGHT", -20, 0)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(true)
    return fs
  end

  function Feat.optionsPanel()
    local modern = Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory
    if Feat.optionsCategory or not (modern or InterfaceOptions_AddCategory) then
      return
    end
    local p = CreateFrame("Frame")
    p.name = TITLE
    p:Hide()
    local title = panelText(p, titleFont, p, -20)
    title:SetText("|cffd97757" .. TITLE .. "|r  |cff8a8a8a" .. VERSION .. "|r")
    local intro = panelText(p, chatFont, title, -12)
    intro:SetText(L"Oyunun içinden yapay zekâ asistanıyla konuş: görevler, yerler, eşyalar, zindanlar. Addon'un ayarları kendi penceresinde; model, web araması ve sesli okuma bilgisayardaki WoW AI Bridge uygulamasında.")
    local prev
    for _, b in ipairs({
      { L"Ayarları aç", 130, function() Feat.openSettings(true) end },
      { L"Sohbet penceresini aç", 170, function() showChat() end },
      { L"Yardım", 90, function() Feat.openHelp(true) end },
    }) do
      local button = makeButton(p, b[1], b[2], function()
        closeGameMenus()
        b[3]()
      end)
      button:SetHeight(26)
      if prev then
        button:SetPoint("LEFT", prev, "RIGHT", 8, 0)
      else
        button:SetPoint("TOPLEFT", intro, "BOTTOMLEFT", 0, -16)
      end
      prev = button
    end
    local hint = panelText(p, smallFont, intro, -58)
    hint:SetText(L"Kısayol: /ai ayarlar, /ai yardım. Tuş atamak için: Ayarlar > Tuş Atamaları > AddOns.")
    local credit = panelText(p, smallFont, hint, -10)
    credit:SetText("|cff8a8a8a" .. L"Geliştiren: " .. "|r" .. Feat.AUTHOR .. "  ·  " .. Feat.SITE:gsub("^https?://", ""))
    if modern then
      local category = Settings.RegisterCanvasLayoutCategory(p, TITLE)
      Settings.RegisterAddOnCategory(category)
      Feat.optionsCategory = category
    else
      InterfaceOptions_AddCategory(p)
      Feat.optionsCategory = p
    end
  end
end -- oyunun Ayarlar listesi

-- Pencere ADDON_LOADED'da kurulur; taşıma (ses ve posta kutuları) oyuna
-- girince (PLAYER_LOGIN) başlar, /reload'da da yeniden başlar.
local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function(self, event, name)
  if event == "ADDON_LOADED" then
    if name ~= ADDON_NAME then
      return
    end
    self:UnregisterEvent("ADDON_LOADED")
    loadDB()
    K.lang = Feat.lang -- uygulamaya giden komutlarda dil (sesli okuma)
    setupFont()
    createUI()
    createMinimapButton()
    safe(Feat.optionsPanel) -- Esc > Ayarlar > AddOns altında AI Sohbet
    safe(Feat.watchBlocked) -- "Interface action failed": hangi addon, hangi işlev
    renderSession()
    readyStatus()
    updateAppLabel("checking")
    -- Shift+tık linkleri (eşya, görev) kutumuza da düşsün. Yeni sürümlerde işlev ChatFrameUtil'e taşındı.
    if ChatEdit_InsertLink then
      hooksecurefunc("ChatEdit_InsertLink", insertLinkHook)
    end
    if ChatFrameUtil and ChatFrameUtil.InsertLink then
      hooksecurefunc(ChatFrameUtil, "InsertLink", insertLinkHook)
    end
    if DB.shown == false then
      Feat.restoring = true -- küçültülmüş mü kapalı mı, kayıtlı durum kalsın
      frame:Hide()
      Feat.restoring = nil
    end
    Feat.updateMini()
    return
  end

  self:UnregisterEvent("PLAYER_LOGIN")
  if not DB or not frame then
    return -- pencere kurulamadı; hata zaten oyunun hata penceresinde
  end
  K:Init(DB, hasPending, applyInbox, onTrouble)
  readyStatus()
  startOffers()
  safe(Tr.install)
  safe(Remind.start)
  safe(Death.start)
  safe(Guide.refresh)
  safe(Feat.start) -- banka/karakter kaydı, kaldığın yer
  local other = safe(Feat.slashConflict)
  if other then
    print("|cffd97757" .. TITLE .. L":|r /ai komutunu başka bir addon da kullanıyor (" .. other .. L"). Bu addon için /aisohbet ya da /claude yaz.")
  end
  C_Timer.NewTicker(2, function()
    if frame:IsShown() or DB.minimized then
      K:CheckApp(updateAppLabel)
      if hasPending() then
        readyStatus() -- "web'de arıyor" durumu
      end
    end
  end)
end)
