# AI Sohbet (WoW Forever) + WoW AI Bridge

[![GitHub stars](https://img.shields.io/github/stars/berkegulec/wow-ai-bridge?style=flat&logo=github&label=stars)](https://github.com/berkegulec/wow-ai-bridge/stargazers)
[![Version](https://img.shields.io/badge/version-0.6.0-d97757)](https://github.com/berkegulec/wow-ai-bridge)
[![License: MIT](https://img.shields.io/badge/license-MIT-3c8dbc)](LICENSE)
![Platform](https://img.shields.io/badge/platform-Windows-0078D6?logo=windows)
![Game](https://img.shields.io/badge/World%20of%20Warcraft-Forever-f8b700)
![AI](https://img.shields.io/badge/AI-Claude%20%7C%20Codex%20%28yak%C4%B1nda%29-555)

> English: [README.md](README.md)

Oyunun içindeki bir pencereden Claude'a soru sorarsın ("Hogger nerede?", "bu görevi nasıl bitiririm?"). Cevap birkaç saniye içinde aynı pencerede belirir; kopyala-yapıştır gerekmez.

## Parçalar

| Klasör | Ne |
|---|---|
| `ClaudeChat/` | Oyun içi addon: sohbet penceresi, sohbetler, minimap simgesi, taşıma katmanı (`Kopru.lua`). |
| `uygulama/` | Windows uygulaması (C#, .NET 10, WinForms): durum, Claude ayarları, kurulum düğmeleri, etkinlik kaydı, tepsi simgesi. |
| `Whispers/` | Ayrı PM addon'u (oyunda **Fısıltılar**): Knight Online gibi fısıltı pencereleri ve sekmeler. Tek başına çalışır. |
| `ses/` | Görünmez "ClaudeChat" konuşma sesi (SAPI motoru, .NET Framework 4 ile derlenir). |

## Nasıl çalışır

WoW addon'ları internete çıkamaz ve program başlatamaz, bu yüzden bilgisayarda açık duran bir uygulama gerekir:

- **Oyun → uygulama:** Addon soruyu (ve konum, seviye, görev defteri gibi bağlamı) oyunun metin okuma özelliğiyle sessiz "ClaudeChat" sesine okutur. Ses metni `%APPDATA%\ClaudeChat\tts-inbox` klasörüne dosya olarak bırakır. Ses kurulu değilse yedek yol: oyuncu Ctrl+C'ye basar, uygulama panoyu okur.
- **Claude:** Hafızası açık sohbet bilgisayarda gerçek bir Claude Code oturumudur: ilk soruda açılır (`--session-id`), sonraki sorular aynı oturumdan devam eder (`--resume`), geçmişi Claude'un kendisi tutar. Hangi oyun sohbetinin hangi oturum olduğu `%APPDATA%\ClaudeChat\oturumlar.json` dosyasında; uygulama kapanıp açılınca da devam edilir. Oturum bulunamazsa ya da 40 soruyu geçerse yenisi açılır ve son konuşmalar aktarılır. Hafıza kapalı sohbette her soru tek seferlik bir çağrıdır, yanında son birkaç soru ve cevap gider.
- **Uygulama → oyun:** Uygulama cevabı `ClaudeChat_S01..S300` posta kutusu addon'larının `Inbox.lua` dosyasına yazar ve `sig\NNN.wav` zilini çalar (boş dosyayı sessiz WAV yapar). Addon saniyede bir sıradaki zili dener; çalınca bir posta kutusunu yükler ve cevabı gösterir.
- **Uygulama açık mı:** Uygulama `beat1.wav` / `beat2.wav` dosyalarını 3 saniyede bir sırayla açıp kapatır; addon bunu "Uygulama hazır" diye gösterir.

Oyuna tuş gönderilmez, oyunun belleği okunmaz, ekran okunmaz. Blizzard'ın bu tür araçlar hakkında resmî bir görüşü yok; kullanım sorumluluğu oyuncuda.

## Kurulum

1. `WoW AI Bridge` uygulamasını aç (masaüstü kısayolu).
2. **Addon → Kur/Güncelle.** Sonra oyunu tamamen kapatıp aç (oyun yeni dosyaları yalnız açılışta görür).
3. **Görünmez gönderim → Kur.** Bir kez Windows yönetici izni ister; sonra oyunu yeniden başlat. (Kurmazsan her soruda Ctrl+C gerekir.)
4. İstersen **Windows açılınca başlat** kutusunu işaretle.

**Türkçe harfler:** Oyunun kendi fontunda ğ, ş, ı yok. WoWTR kuruluysa uygulama addon'u kurarken WoWTR'nin Türkçe fontunu addon'un `Fonts` klasörüne kopyalar; WoWTR sonradan kapatılsa da sohbet penceresi Türkçe harfleri gösterir. Font lisanslı (ITC Friz Quadrata) olduğu için repoda ve uygulamanın içinde yok, yalnız oyuncunun kendi WoWTR'sinden kopyalanır. WoWTR yoksa addon'la gelen açık lisanslı **Noto Sans** kullanılır (SIL Open Font License, `ClaudeChat/Fonts/OFL.txt`).

## Oyunda

- Minimap'teki not simgesi (sol tık aç/kapat, sağ tık yazmaya başla) ya da `/ai`. Oyunda adı **AI Sohbet** (İngilizcede **AI Chat**): sağlayıcıdan bağımsız (bugün Claude, ileride Codex ve API'ler); iç adlar (`ClaudeChat`, `/claude`, kayıt dosyası) aynı kalır.
- **Dil (Türkçe / English):** addon da uygulama da iki dilli. Addon oyun Türkçeyse ya da WoWTR kuruluysa Türkçe, değilse İngilizce açılır; uygulama Windows'un diline bakar. İkisinde de ayarlarda **Dil / Language** ile değişir (addon arayüzü yeniden yükler, uygulama yeniden başlamayı sorar). Cevaplar addon'un dilinde gelir; İngilizce seçiliyken Claude'a giden istem ve oyun bilgisi de baştan sona İngilizcedir. Komutların Türkçesi de İngilizcesi de çalışır (`/ai yardim` = `/ai help`); `/ai` başka bir addon'la çakışırsa `/aisohbet`, `/aichat` ya da `/claude`.
- **Komut:** `/ai` (ör. `/ai ayarlar`, `/ai test`). Eski `/claude` da çalışır; `/sor <soru>` oyunun sohbetinden doğrudan sorar.
- **Yıldızlılar:** her cevabın altında **Yıldızla** ve **Etiketle** (ör. `farm, makro`). Yıldızlanan cevap sorusuyla birlikte saklanır (sohbet silinse ya da eskise de kalır, en fazla 300). Soldaki **Yıldızlılar** düğmesi (ya da `/ai yildiz`) ayrı bir pencere açar: kelime, sohbet adı ya da etiketle ara, **Etiket** menüsünden etikete göre süz, seçilenin soru ve cevabının tamamını oku; **Sohbete git**, **Etiketle**, **Kopyala**, **Yıldızı kaldır**.
- **Yardım** (üst çubuktaki **?**, `/ai yardim` ya da boş sohbetteki *Yardım* bağlantısı): sohbete yazılmaz, kendi penceresinde bölüm bölüm açılır (başlarken, sohbetler, soruya eklemek, cevap bağlantıları, kendiliğinden gelenler, pencere, komutlar, Hakkında). Pencere sürüklenir ve büyütülür.
- **Küçült:** pencerenin sağ üstündeki **-** düğmesi pencereyi ekranda küçük bir şeride çevirir (ilk seferde pencerenin başlığının yerinde durur, sürükleyip istediğin yere koyabilirsin). Şeride tık pencereyi geri açar, sağ tık açıp yazmaya başlatır. Şerit bekleyen soruyu ("düşünüyor..."), gelen cevabı ("Yeni cevap"), öneriyi ve uygulama sorununu (kırmızı nokta) gösterir; küçültülmüş pencere cevap gelince kendiliğinden açılmaz. Ayarlar'da "Kapatınca ekranda kısa yol kalsın" açıksa **x** ve Esc de pencereyi şeride çevirir. Küçültülmüş hâl `/reload` ve oyuna yeniden girişte korunur.
- Sohbetten doğrudan: `/sor Hogger nerede?`
- Soldaki listede sohbetler (en son konuşulan üstte): tıkla geç, `+ Yeni sohbet`, üstüne gelince `x` ile sil (iki tık). Cevabı bekleyen sohbette "Claude yazıyor...", başka sohbete gelen cevapta yeşil nokta görünür. Sağdaki başlığa tıklayınca sohbetin adı değişir. `Sohbetler` düğmesi listeyi gizler/açar. Pencere daraltılınca (600 pikselden dar) liste kendiliğinden kapanır, genişletince geri gelir; dar pencerede de `Sohbetler` ile açılır (Ayarlar'dan kapatılabilir). Pencere 400×260'a kadar küçülür; dar pencerede alttaki düğmeler sırayla gizlenir (Sesi durdur, Ekran ekle, Hazır sorular; tuş atamaları ve komutları kalır).
- **Hafıza (sohbet başına):** başlığın sağındaki **Hafıza: açık / kapalı** düğmesi. Açıkken o sohbet tek bir gerçek Claude oturumunda sürer ve Claude bütün konuşmayı hatırlar; kapalıyken her soru ayrı sorulur. Yeni sohbet, `/ai temizle`, son sohbeti silmek ya da düğmeye basmak yeni bir Claude oturumu başlatır. Yeni sohbetlerin hafızası Ayarlar'daki "Yeni sohbette hafıza" satırından gelir (varsayılan açık).
- **Ekle:** menüden **Çantanın tamamı** seçilince `[Çanta]` kutuya yazılır; çantadaki bütün eşyalar (aynıları birleşik; kalite, yuva ve tür, eşya seviyesi, gereken seviye, görev eşyası mı, satış fiyatı) soruyla gider. Hazır sorulardaki "Çantamda ne satayım?" ve "Çantamda giyilecek var mı?" çantayı kendiliğinden ekler. **Banka** (`[Banka]`) bankadaki eşyaları gider: banka açıkken canlı okunur, kapalıyken son açtığındaki hâli (hesabın ortak bankası da). **Karakterlerim** (`[Karakterlerim]`) addon'un gördüğü her karakterin seviyesini, parasını, çantasını ve bankasını gönderir (her karakter o karakterle oyuna girince kaydedilir; "Bu eşya hangi karakterimde?" için). Menüden bir görev seçince `[Görev: ad]` yazılır; görevin tam metni ve hedefleri gider. Takip ettiğin görevler listenin başında ve **takip ediliyor** diye işaretli; yön okunun gösterdiği görev sarı "takip ediliyor (ok bunda)" yazar. Çantadaki ya da karakter penceresindeki bir eşyaya Shift+tık yaparsan eşya kutuya düşer; özellikleri ve o yuvada giydiğin eşya kıyas için gider. NPC'nin görev penceresi açıksa o görev de bağlama eklenir.
- **Akıllı öneriler:** seviye atlayınca, görev alınca, bir görevin hedefleri bitince, ilk kez bir bölgeye ya da zindana girince ve ölünce pencerede sarı bir öneri şeridi çıkar ("Seviye 12 oldun: ne öğrenmeliyim?"). **Sor** tek tıkla sorar, **x** kapatır; kendiliğinden hiçbir şey sorulmaz. Pencere kapalıysa minimap simgesinde sarı nokta yanar. Son olaylar (aldığın/bitirdiğin görevler, girdiğin yerler, seviye, ölüm) her soruyla Claude'a gider. Ayarlar'dan kapatılabilir.
- **Kaldığın yer:** 15 dakikadan uzun aradan sonra oyuna girince öneri şeridinde "Kaldığın yer: ... Özet ister misin?" çıkar; **Sor** derse önceki oturumun son olayları ve rehberin sıradaki adımı soruyla gider. `/reload`da çıkmaz.
- **Zindan kartı:** zindana girince öneri şeridi kartı önerir; kart ekranın solunda durur (sürüklenebilir): özet, bosslar ve taktikleri, tuzaklar, sınıfına değerli ganimet, defterindeki zindan görevleri, ipucu. Kart bir kez hazırlanır ve saklanır, sonra hemen açılır; **Yenile** yeniden sorar, **Sohbette sor** ayrıntılı rehberi sohbette ister. `/ai zindan` (bulunduğun zindan), `/ai zindan <ad>`, `/ai zindan yenile`.
- **Hazır sorular:** tek tıkla sorulan hazır sorular. Kutuya yazdığın bir soruyu menüden kendi hazır sorun yapabilirsin; silmek için üstüne sağ tık.
- **Cevap altı bağlantılar** (her yer ve her görev kendi satırında; Gruba yaz / Sesli oku en altta): *Haritada göster* (Claude'un verdiği yere harita işareti ve yön oku koyar, haritayı açar; TomTom kuruluysa ona da ekler; cevap bir görevle ilgiliyse o görevi takibe alır ve haritada seçili açar), *Görevi seç* (cevabın ilgili olduğu görev: takibe alır, haritada açar, oyunun yön okunu görevin hedefine çevirir), *Makroyu oluştur* ("bana Charge + Hamstring makrosu yaz" gibi isteklerde: makroyu oluşturur ya da aynı adlısını günceller ve imlecine verir, eylem çubuğuna bırakırsın; satırları bağlantının altında görünür; dövüşte olmaz), *Çubuğa diz* ("farm için yetenekleri 1-2-3-4 diye diz" gibi sorularda: Claude'un önerdiği büyüleri, bu cevaptaki makroları ve çantadaki eşyaları ana eylem çubuğunun o an görünen sayfasındaki tuşlara yerleştirir; Savaşçı duruşu ya da Druid biçimi açıksa onun çubuğuna. Yalnız yetenek kitabında olan büyüler konur, bulunamayanlar yazılır. Önceki düzen yedeklenir: çıkan **Geri al** bağlantısı ya da `/ai cubuk geri` geri koyar. Dövüşte olmaz), *Gruba yaz* (iki tık; sol tık grup/raid, sağ tık guild), *Sesli oku* (uygulama Windows'un cevabın dilindeki sesiyle okur; `/ai oku` son cevabı okur), *Kopyala* (cevabı seçili hâlde bir kutuda açar: Ctrl+C, Esc kapatır). Okumayı durdurmak: penceredeki **Sesi durdur** düğmesi, "Sesi durdur" tuş ataması, `/ai dur`, uygulamadaki **Durdur** düğmesi ya da tepsi simgesinin menüsü.
- **Ekran görüntüsü:** **Ekran ekle** düğmesi (ya da tuş ataması, `/ai ekran`) o an ekranda açık olanın (yetenek ağacı, eşya, harita) görüntüsünü alır; Claude penceresi görüntü alınırken saydamlaşır. Sonraki soru resimle gider. Sağ tık kaldırır. Resim oyunun `Screenshots` klasöründe kalır; uygulama küçültülmüş bir kopyasını Claude'a gönderir. Görüntüde ekrandaki her şey (sohbet penceresi dahil) görünür.
- **Çeviri:** gelen fısıltı, grup, raid ve guild mesajlarının yanında **[Çevir]** çıkar; tıklayınca Türkçesi aynı sohbet penceresine yazılır (Ayarlar'dan bütün kanallar ya da kapalı seçilebilir). `/cevir <Türkçe metin>` İngilizcesini verir, yanındaki **[Sohbete yaz]** onu yazma kutusuna koyar. `/cevir` tek başına son gelen mesajı çevirir.
- **Rehber:** "Rehber: 15'e kadar plan" diye sorarsan (ya da `/ai rehber <hedef>`, Hazır sorular'daki "Rehber: 1 saatlik plan") Claude adım listesi verir; liste ekranın sağında durur (sürüklenebilir). Adıma tıklamak haritada gösterir ve görevi seçer, sağ tık yapıldı işaretler; görevli adımlar görev teslim edilince kendiliğinden işaretlenir. `/ai rehber` listeyi açar/kapatır.
- **Hatırlatıcılar:** "20 olunca bana mount almayı hatırlat", "Stormwind'e girince bankayı hatırlat", "30 dakika sonra hatırlat" gibi isteklerde Claude hatırlatma kurar; zamanı gelince ekranın ortasında, sohbet penceresinde ve sesle hatırlatılır. `/ai hatirlat` listeler, `/ai hatirlat sil` siler.
- **Ölüm analizi:** ölünce son 12 saniyede gelen hasarlar (oyunun dövüş kaydı addon'lara açıksa), son darbe ve hedefin durumu kaydedilir; "Öldün" önerisine **Sor** dersen ya da "neden öldüm?" diye sorarsan kayıt soruyla gider.
- **Vazgeç:** bekleyen soru varken durum satırının sağında **Vazgeç** düğmesi çıkar (ya da `/ai vazgec`); uygulama Claude'u durdurur. Durum satırı yalnız açık sohbeti gösterir: başka sohbet beklerken "Hazır. ("X" sohbetinde Claude düşünüyor)" yazar. Claude web'de ararken "Claude web'de arıyor..." görünür (bunun için 0.5 kurulumundan sonra oyunu bir kez tamamen kapatıp aç).
- **Bilgisayarda aç:** hafızası açık sohbetin Hafıza düğmesine sağ tık (ya da `/ai bilgisayarda`, uygulamada **Oturumlar → Bilgisayarda aç**) o sohbetin Claude oturumunun bir kopyasını bilgisayarda Claude Code'da açar; oyundaki sohbet kendi oturumunda sürer.
- **Tuş ataması:** Oyun menüsü > Ayarlar > Tuş Atamaları > AddOns > AI Sohbet ("Pencereyi aç / kapat", "Aç ve soru yaz", "Sesi durdur", "Ekran görüntüsüyle sor").
- **Ayarlar** (üst çubuktaki düğme ya da `/ai ayarlar`): kendi penceresinde açılır, sohbet arkada görünmeye devam eder. Bölümler: *Görünüm* (yazı boyutu `-` / `+`, dar pencerede sohbet listesini gizle, kapatınca ekranda kısa yol kalsın, minimap simgesi, cevap altı bağlantılar), *Cevap gelince* (ses, pencere: açılır / bildirim / hiçbiri), *Claude'a giden bilgiler* (ayrıntılı karakter bilgisi, akıllı öneriler, yeni sohbette hafıza, sohbette [Çevir]). Bir satırın üstüne gelince pencerenin altında ne işe yaradığı yazar. Altta **Kendini sına** (`/ai test`), **Yardım** ve **Pencereyi sıfırla** (sohbet penceresini varsayılan boyuta ve ortaya getirir). Pencere sürüklenir ve büyütülür; genişken iki sütun, darken tek sütun ve kaydırma. Claude'un kendi ayarları (model, web araması, cevap uzunluğu, sesli okuma, sistem istemi) bilgisayardaki uygulamada.
- Cevap 6 dakikada gelmezse sohbete yazılır; geç gelen cevap yine görünür.
- **Bildirim:** cevap geldiğinde pencere kapalı kalırsa (dövüşteysen ya da Ayarlar'da "Cevap gelince pencere: Açılmaz, bildirim çıkar" seçiliyse) minimap'in altında kısa bir bildirim çıkar; tıklayınca o sohbet açılır, sağ tık kapatır. Ayarlar'daki satır üç durumlu: Açılır (dövüşte bildirim) / Açılmaz, bildirim çıkar / Açılmaz, bildirim yok.
- `/ai test`: oyunun içinden sınama: görünmez ses, zil, uygulama, posta kutuları, bağlam, görev defteri, çanta, banka, ekran görüntüsü, harita işareti, makro, sohbet filtresi, dövüş kaydı. Sonuç pencereye yazılır ve uygulamaya gider (uygulamanın günlüğü, `%APPDATA%\ClaudeChat\oyun-sinama.txt`); pencerede ve oyunun sohbet penceresinde birer sınama bağlantısı çıkar, tıklanınca onlar da rapora eklenir.
- `/ai durum`: tanı bilgisi.
- **Posta kutuları:** oyun her cevabı bir posta kutusu addon'u yükleyerek okur ve her kutu oturumda bir kez kullanılır: bir oturumda 300 cevap (çeviri ve zindan kartı dahil). 10 kutu kalınca pencerede ve oyunun sohbet penceresinde uyarı ve **Yeniden yükle** bağlantısı çıkar; bitince de çıkar. Yeniden yüklemek (`/reload`) hepsini sıfırlar, bekleyen cevaplar kaybolmaz. Kaç kutu kullanıldığını `/ai durum` gösterir. Zil çalışırken emniyet için açılan kutular seyrek (3. ve 7. dakika) ve uygulama web'de ararken hiç açılmaz; oyun sesi kapalıysa zil duyulmaz, bir soru birkaç kutu harcayabilir. Kutu sayısı değiştiyse (0.6'da 150'den 300'e) oyunu bir kez tamamen kapatıp açmak gerekir.

## Fısıltılar (ayrı addon)

`Whispers/` klasöründeki küçük addon (oyunda **Fısıltılar**, İngilizcede **Whispers**) Knight Online'daki gibi özel mesaj pencereleri verir. Yapay zekâyla ilgisi yok; AI Sohbet'e de uygulamaya da gerek duymaz.

- **Kişi başına pencere.** Biri fısıldayınca o kişinin küçük penceresi açılır (savaştayken yalnız sekmesi çıkar, klavye elinden alınmaz). Alttaki kutuya yazıp Enter'a basınca ona fısıltı gider. Normal sohbete `/w isim ...` yazınca da pencere açılır. Battle.net fısıltıları da aynı yoldan geçer.
- **WhatsApp gibi baloncuklar.** Karşının mesajları solda koyu gri, seninkiler sağda turuncu-kahve baloncukta, her birinin saati içinde; gün değişince ortada Bugün / Dün / tarih, AFK ve çevrimdışı bildirimleri ortada. Uzun mesaj genişliğin dörtte üçünde alt satıra geçer; az mesaj varken pencerenin altında durur.
- **Sekmeler.** Küçült düğmesi pencereyi sohbet kutusunun üstündeki şeritte bir sekmeye çevirir (sekmeyi sürükleyince şerit taşınır). Yeni mesaj gelince sekme yanıp söner ve okunmamış sayısını gösterir, fısıltı sesi çalar, ekranın üstünde kısa bir bildirim çıkar. Sekmeye tık açar, sağ tık kapatır.
- **Geçmiş ve yerler.** Kişi başına son 100 satır, pencerelerin yeri ve boyu, şerit ve hangi pencerenin açık ya da küçük olduğu karakter başına saklanır (`WhispersCharDB`), `/reload` ve yeniden girişten sonra geri gelir. Pencereyi kapatınca geçmiş kalır (ayardan kapatılabilir).
- **Normal sohbet.** Fısıltılar varsayılan olarak sol alttaki sohbet kutusunda görünmez (GM fısıltıları kalır; R tuşu yine son yazana cevap verir). AFK/meşgul cevapları ve "oyuncu bulunamadı" o kişinin penceresine yazılır.
- **İsteğe bağlı çeviri.** AI Sohbet yüklüyse gelen satırların yanında [Çevir] çıkar; çeviriyi AI Sohbet yapar, cevap pencereye de yazılır.
- **Komutlar.** `/pm <isim> [mesaj]` pencere açar (mesaj yazarsan gönderir), `/fisilti` (ya da `/whispers`, `/pm`) ayarları açar: gelen fısıltı (pencere açılsın, savaşta sekme / hep açılsın / yalnız sekme), /w ile pencere, sohbette gizle, yanıp sönme, ses, bildirim, geçmiş kalsın, [Çevir], yazı boyutu, dil.

Kurulum: `Whispers` klasörünü `_forever_\Interface\AddOns` içine kopyala, oyunu tamamen kapatıp aç (yeni addon'u oyun yalnız açılışta görür). AI Sohbet gibi iki dilli: kodda yazının anahtarı İngilizcesi, Türkçesi `Whispers/Locale_tr.lua`'da. Sınama: `python tools\lua\whisperstest.py Whispers\Whispers.lua`.

## Uygulama penceresi (WoW AI Bridge)

Ana pencerede durum (oyun klasörü, addon, görünmez gönderim, Claude Code, oyun bağlantısı) ve **Etkinlik** var: her satırın başında etiket: **GELEN** (oyundan gelen soru; ses ya da pano), **GİDEN** (oyuna giden cevap; süre ve model), **TEST** (uygulamadan denenen soru, oyuna gitmez), **HATA**. Claude ayarları (model, cevap uzunluğu, web araması, harfler, sesli okuma, sistem istemi) ve uygulama ayarları (Windows açılınca başlat, tepside çalış) alttaki **Ayarlar** düğmesiyle ayrı pencerede.

## Geliştirme

```powershell
dotnet build uygulama\ClaudeWowKoprusu.csproj -c Release
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /target:library /optimize+ /codepage:65001 /out:ses\ClaudeChatSes.dll ses\ClaudeChatSes.cs
```

Sınama modları (pencere açmadan):

- `ClaudeWowKoprusu.exe --addon-kur "<_forever_ klasörü>"`: addon'u kurar.
- `ClaudeWowKoprusu.exe --sinama "<_forever_ klasörü>"`: `tts-inbox`a bırakılan tek bir soruyu cevaplar ve sonucu yazar.
- `ClaudeWowKoprusu.exe --resim <dosya.png>`: pencereyi bir resme çizer.
- `ClaudeWowKoprusu.exe --oturum-sinama`: sohbet hafızasını gerçek Claude çağrılarıyla dener (aynı sohbette iki soru, sonra kaybolmuş oturum), sonunda sınama oturumlarını siler.
- `ClaudeWowKoprusu.exe --ekran-sinama`: geçici bir klasördeki büyük sınama resmini bulup küçültür ve Claude'a okutur; resim yokken sorunun yine sorulduğunu dener.
- `ClaudeWowKoprusu.exe --yeni-sinama`: rehber/hatırlatma ayıklayıcıları, iki yönlü çeviri, rehber adımları, hatırlatma, web araması ilerlemesi ve iptal.
- `ClaudeWowKoprusu.exe --alti-sinama [--cevrimdisi]`: makro ve eylem çubuğu ayıklayıcıları, posta kutusundaki makrolar ve çubuk yuvaları; `--cevrimdisi` yoksa gerçek çağrılarla makro isteyen soru, yetenek dizilimi isteyen soru (ve dizilim sorulmayınca `@cubuk` olmadığı) ve zindan kartı.

Addon'un Lua kontrolleri (Lua 5.1 derlemesi, 200 yerel / 60 upvalue sınırı, sahte oyun API'siyle sınamalar; pencere, ayarlar penceresi ve küçültme şeridi `uitest.py`'de, eylem çubuğu `bartest.py`'de): [tools/lua](tools/lua/README.md).

Claude çağrıları `claude -p --output-format stream-json` ile yapılır: satırlar geldikçe web araması görülür (oyunda `sig\web.wav`), iptal süreci durdurur, ekran görüntüsü `--input-format stream-json` ile mesajın içinde gider.

## Künye

Geliştiren: [berkegulec](https://github.com/berkegulec) · [github.com/berkegulec/wow-ai-bridge](https://github.com/berkegulec/wow-ai-bridge) · MIT lisansı ([LICENSE](LICENSE))

Oyunda yardım penceresinin "Hakkında" bölümünde (yanında "GitHub'ı kopyala" düğmesi), uygulamada başlığın altında görünür. Yazar ve adres addon'da `ClaudeChat.toc` (`## Author`, `## X-Website`), uygulamada `uygulama/Kunye.cs`.

Uygulama verileri: `%APPDATA%\ClaudeChat` (ayarlar, sistem istemi, son cevaplar, sohbet oturumları, oyun sınaması, kayıt). Addon'un banka/karakter kayıtları ve zindan kartları oyunun `ClaudeChatDB` kayıt dosyasında.
