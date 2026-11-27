-- Whispers: Turkish interface. The key is the English text in Whispers.lua (L"..." and
-- the settings table), the value is what the Turkish interface shows. When an English text
-- changes, change its key here too; tools/lua/whisperstest.py checks missing and unused
-- keys and that %s/%d and |c...|r codes match.

local _, ns = ...

ns.TR = {
  ["Whispers"] = "Fısıltılar",
  ["Translate"] = "Çevir",
  ["Translating..."] = "Çevriliyor...",
  ["Translation"] = "Çeviri",
  ["Today"] = "Bugün",
  ["Yesterday"] = "Dün",
  ["AFK"] = "AFK",
  ["Do not disturb"] = "Rahatsız etmeyin",
  ["Not online, or nobody has this name."] = "Çevrimiçi değil ya da bu adda biri yok.",
  ["This Battle.net friend is not online right now."] = "Bu Battle.net arkadaşı şu an çevrimiçi değil.",
  ["Couldn't send:"] = "Gönderilemedi:",
  ["Close"] = "Kapat",
  ["Minimize to a tab"] = "Küçült: sekmeye döner",
  ["Click: open\nRight-click: close\nDrag: move the strip"] = "Tık: aç\nSağ tık: kapat\nSürükle: şeridi taşı",
  ["Click: open, right-click: close"] = "Tık: aç, sağ tık: kapat",
  ["Whispers: settings"] = "Fısıltılar: ayarlar",
  ["Commands: /pm <name> [message] opens that person's window, /whispers opens this window. Tabs: click to open, right-click to close, drag to move the strip."] = "Komutlar: /pm <isim> [mesaj] o kişinin penceresini açar, /fisilti bu pencereyi açar. Sekme: tık aç, sağ tık kapat, sürükle şeridi taşı.",
  ["Reset strip"] = "Şeridi sıfırla",
  ["Delete all history"] = "Bütün geçmişi sil",
  ["|cffff6060Sure? Click again|r"] = "|cffff6060Emin misin? Tekrar tıkla|r",
  ["All whisper history deleted."] = "Bütün fısıltı geçmişi silindi.",
  ["Auto"] = "Otomatik",
  ["/pm <name> [message]: opens that person's PM window; sends the message if you write one."] = "/pm <isim> [mesaj]: o kişinin PM penceresini açar; mesaj yazarsan gönderir.",
  ["/whispers: settings. Tabs: click to open, right-click to close, drag to move the strip."] = "/fisilti: ayarlar. Sekme: tık aç, sağ tık kapat, sürükle şeridi taşı.",

  -- Settings
  ["Language / Dil"] = "Dil / Language",
  ["Interface language. Auto: Turkish when the game is in Turkish or WoWTR is loaded, otherwise English. Changing it reloads the interface."] = "Arayüzün dili. Otomatik: oyun Türkçeyse ya da WoWTR yüklüyse Türkçe, değilse İngilizce. Değişince arayüz yeniden yüklenir.",
  ["Incoming whisper"] = "Gelen fısıltı",
  ["When someone writes to you: open their window, or only show their tab in the strip. A window you minimized stays minimized and its tab blinks."] = "Biri sana yazınca o kişinin penceresi açılsın mı, yoksa yalnız şeritte sekmesi mi çıksın. Küçülttüğün pencere küçük kalır, sekmesi yanıp söner.",
  ["Open window, tab in combat"] = "Pencere açılsın, savaşta sekme",
  ["Always open window"] = "Pencere hep açılsın",
  ["Only show a tab"] = "Yalnız sekme çıksın",
  ["Open a window for /w too"] = "/w ile yazınca da pencere açılsın",
  ["When you type /w name message in the normal chat box, that person's PM window opens too (in combat, only its tab)."] = "Normal sohbet kutusuna /w isim mesaj yazınca da o kişinin PM penceresi açılır (savaştayken yalnız sekmesi çıkar).",
  ["Hide whispers from the normal chat"] = "Fısıltılar normal sohbette görünmesin",
  ["Whispers show only in PM windows. GM whispers stay in the chat too, and the reply key (R) still answers the last person."] = "Fısıltılar yalnız PM pencerelerinde görünür. GM fısıltıları sohbette de kalır; cevap tuşu (R) yine son yazana cevap verir.",
  ["Blink the tab on new messages"] = "Yeni mesajda sekme yanıp sönsün",
  ["A message from someone whose window is minimized makes their tab blink orange; the number is the unread count."] = "Penceresi küçük olan kişiden mesaj gelince sekmesi turuncu yanıp söner; sayı okunmamış mesajlardır.",
  ["Play a sound on new messages"] = "Yeni mesajda ses çalsın",
  ["The game's whisper sound. Quiet for 5 seconds when one person sends several messages in a row."] = "Oyunun fısıltı sesi. Aynı kişi art arda yazınca 5 saniye susar.",
  ["Short notice when a message goes to a tab"] = "Sekmeye düşen mesajda kısa bildirim",
  ["A message that arrives while its window is not open (minimized or in combat) shows at the top of the screen for a few seconds: who and the first line. Click it to open the window."] = "Penceresi açık değilken (küçükken ya da savaşta) gelen mesaj ekranın üstünde birkaç saniye görünür: kimden ve ilk satır. Tıklayınca pencere açılır.",
  ["Keep history after closing"] = "Kapatınca geçmiş kalsın",
  ["Closing a window keeps the last 100 lines with that person; they show again when the window opens. When off, closing the window deletes the conversation."] = "Pencereyi kapatsan da o kişiyle son 100 satır saklanır, yeniden açınca görünür. Kapalıysa pencereyi kapatınca konuşma silinir.",
  ["[Translate] on incoming lines (AI Chat)"] = "Gelen satırda [Çevir] (AI Sohbet)",
  ["When the AI Chat addon is loaded, incoming lines get a [Translate] link and AI Chat does the translation (the WoW AI Bridge app must be running). Without AI Chat this setting does nothing."] = "AI Sohbet addon'u yüklüyse gelen satırların yanında [Çevir] çıkar, çeviriyi AI Sohbet yapar (WoW AI Bridge uygulaması açık olmalı). AI Sohbet yoksa bu ayarın etkisi yok.",
  ["Text size"] = "Yazı boyutu",
  ["Text size in PM windows. Left-click makes it bigger, right-click smaller."] = "PM pencerelerindeki yazının boyutu. Sol tık büyütür, sağ tık küçültür.",
}
