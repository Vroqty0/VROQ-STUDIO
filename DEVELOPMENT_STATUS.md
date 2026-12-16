# DEVELOPMENT_STATUS

_Son güncelleme: 2026-12-16_

## Mevcut faz
**PHASE 2 — MEDYA: kod tamam, cihazda kabul testi bekliyor (Android öncelikli).** Son dilimler: 2e (ses kanalı karışımı, M4A, arka planda dışa aktarma, geçmiş), 2f (Medya Araçları), 2g (dalga formu). Dal `phase2e-audio-tools`, PR #5 (birleştirilmedi — önce cihaz testi). 2h (YouTube'dan indir) PR #6 ile `main`'e birleştirildi, sürüm 0.1.33 yayında (uygulama içi güncelleme).
**Lisans değişti (2026-12-05):** YouTube indirme için NewPipeExtractor (GPL-3.0) eklendi → uygulama GPL-3.0-or-later (`LICENSE`, `docs/LICENSES.md`).
Phase 1 kabul kriteri cihazda doğrulandı (sürüm 0.1.3).
**FFmpeg Phase 2'den çıkarıldı** (aşağıda "FFmpeg kararı — güncelleme"): Phase 2'nin tüm araçları Media3 + MediaCodec ile çalışıyor.

## Phase 2 kabul testi (cihazda yapılacak — `docs/TESTING_GUIDE.md`)
İçe aktar → zaman çizelgesi (kırp/böl/taşı, geri al) → önizleme (müzik kanalı dahil) → MP4 ve M4A dışa aktar → başka uygulamaya geç (bildirimde ilerleme) → Cihaza kaydet / Paylaş → Medya Araçları'nın 7 aracı → YouTube'dan indir (1080p MP4, 360p MP4, M4A, iptal, galeride görünme) → Dışa aktarma geçmişi.

## Phase 2i — Instagram'dan MP4/M4A (CI'da derlendi + testler geçti, cihazda doğrulama bekliyor)
- **Ekran:** YouTube ile aynı ekran ("YouTube / Instagram'dan indir"); bağlantının türü kendiliğinden anlaşılır. Gönderi, Reels, IGTV ve `/share/` bağlantıları. Birden çok videolu gönderide 1, 2, 3… seçimi. Geçmişe `tool:instagram`.
- **Okuma:** Instagram, uygulamadan atılan çıplak HTTP isteklerine boş yanıt verdiği için herkese açık sayfa görünmeyen bir WebView'da açılır (`InstagramPageReader.kt`; hesap yok, yalnızca instagram.com'da gezinir, en fazla ~25 sn). Sayfanın veri betikleri Dart'a gelir; video adresini `instagram_download.dart` bulur (saf Dart). Gönderi sayfası boşsa herkese açık gömme (`/embed/captioned/`) sayfası denenir.
- **İndirme:** hazır MP4, `YoutubeBridge` iş kuyruğuyla iner; yalnızca `*.cdninstagram.com` ve `*.fbcdn.net` adresleri kabul edilir. M4A = MP4'ün AAC izi, yeniden kodlama yok.
- **Sınırlar:** oturum isteyen gönderiler, gizli hesaplar ve hikâyeler bilerek yok. Instagram sayfa yapısını değiştirirse ayrıştırma güncellenmeli.
- **Testler:** `instagram_download_test` (bağlantılar, kimlik, ayrıştırma, yanlış gönderi koruması, çoklu gönderi, gömme yedeği, hata kodları; 11 test). CI run 49875630298: analyze temiz (yalnızca info), 74 uygulama testi geçti, APK derlendi (55,9 MB).

## Phase 2h — YouTube'dan MP4/M4A, galeriye kaydet (CI'da derlendi + testler geçti, cihazda doğrulama bekliyor)
- **Ekran:** Araçlar → en üstte "YouTube'dan indir". Bağlantı yapıştır (pano düğmesi) → Videoyu bul → başlık/kanal/süre/küçük resim → Video (MP4, kalite çipleri; varsayılan ≤1080p'nin en iyisi) ya da Ses (M4A) → İndir → bitince otomatik **Filmler/VROQ** ya da **Müzik/VROQ** (MediaStore) → Aç / Paylaş. Geçmişe `tool:youtube`.
- **Yerel taraf:** `YoutubeBridge.kt`, kanal `vroq/youtube`. NewPipeExtractor v0.27.1 (JitPack, `HttpURLConnection` tabanlı kendi `Downloader`'ımız, OkHttp yok). Yalnızca yeniden kodlama gerektirmeyen biçimler sunulur: H.264 video-only (MP4) + en iyi AAC (orijinal ses dili öncelikli) → MediaMuxer ile birleştirme; tek dosya progresif MP4 (genelde 360p); AAC → düz M4A'ya yeniden paketleme. WebM/VP9/AV1/Opus bilerek dışarıda.
- **İndirme:** 8 MB'lık `Range` istekleri (YouTube uzun istekleri yavaşlatıyor), parça başına 3 deneme, NewPipe'ın indirici başlıkları (Firefox UA). İlerleme %95'e kadar indirme, sonra birleştirme. 403/410 → `expired`, 429/bot doğrulaması → `blocked`.
- **İş kuyruğu:** dışa aktarma/araçlarla ortak (`ExportService.active`); bildirim başlığı "İndiriliyor" (`ExportService.label`), İptal çalışır. Boş alan denetimi: tahmini boyutun 2 katı + 100 MB.
- **Galeri:** Android 10+ izinsiz MediaStore (`IS_PENDING`); Android 9 ve altı `WRITE_EXTERNAL_STORAGE` (maxSdk 28) bir kez sorulur + medya taraması.
- **Derleme:** `patch_android.py` → JitPack (yalnızca `com.github.TeamNewPipe*`), core library desugaring (`desugar_jdk_libs_nio` 2.1.5), `proguard-newpipe.pro` (Rhino, protobuf). APK 54,6 → 55,7 MB.
- **Hatalar:** canlı yayın, yaş sınırı, gizli, bölge, ücretli, kullanılamıyor, engellendi, ayrıştırma, ağ, süresi dolmuş bağlantı, galeri, izin → TR/EN mesajlar.
- **Testler:** `youtube_download_test` (5 test: 15 bağlantı biçimi, 11 geçersiz giriş, dosya adı, biçim ayrıştırma/sıralama/etiket, varsayılan kalite). CI run 47426558936: analyze temiz (yalnızca info), 63 uygulama testi geçti, APK derlendi.
- **Sınırlar:** YouTube değiştikçe NewPipeExtractor güncellemesi gerekir (sürüm `patch_android.py`'de). Yaş sınırlı videolar oturum açılmadan inmez. 1080p üstü genelde yalnızca VP9/AV1 olduğu için sunulmaz. Paylaşım menüsünden (YouTube → Paylaş → VROQ) açma henüz yok.

## Phase 2e — ses kanalı karışımı, M4A, ön plan servisi, geçmiş (CI'da derlendi + testler geçti, cihazda doğrulama bekliyor)
- **Karışım kuralı (önizleme = dışa aktarma):** görüntü ilk görünür video kanalından gelir; ses = o kanalın sesi (susturulmadıysa) + **susturulmamış tüm diğer ses kanalları**. Video varken ses kanalları görüntünün bitişinde kesilir. Görünür video kanalı yoksa zaman çizelgesi **yalnızca ses** olur: en uzun kanal bitene kadar çalar ve **M4A (AAC)** olarak dışa aktarılır.
- **Önizleme:** `PlaybackPlan.beds` (saf Dart, testli). Her ek ses kanalı ayrı bir ExoPlayer'da tek bir `ConcatenatingMediaSource2` olarak çalar (konumu = zaman çizelgesi konumu); ana oynatıcının oynat/duraklat/arama olaylarını izler, 120 ms'den fazla kayarsa yeniden konumlanır. Ek oynatıcılarda video çözümü kapalı.
- **Dışa aktarma:** Media3 çoklu dizi (her ses kanalı ayrı `EditedMediaItemSequence`, `setRemoveVideo`). Karıştırıcı tek PCM biçimi istediği için her ses girişi 44,1 kHz stereo'ya çevrilir (`ChannelMixingAudioProcessor` 1→2/2→2 + `SonicAudioProcessor`). Ses kanallarındaki boşluklar iş klasöründe üretilen tek bir sessiz WAV'dan kesilir.
- **Arka plan:** `ExportService` (ön plan servisi; Android 15+ `mediaProcessing`, 14 `dataSync`). Bildirimde ilerleme ve **İptal**; Android 13+'da bildirim izni ilk dışa aktarmada bir kez sorulur (reddedilirse iş yine sürer, yalnızca bildirim görünmez). Aynı anda tek iş (dışa aktarma ya da araç).
- **Dışa aktarma geçmişi:** `export_history` tablosu artık dolduruluyor (dosya adı, ön ayar, bitti/başarısız/iptal, zaman; en fazla 200 satır). Ekran: Daha Fazla → Dışa aktarma geçmişi, ya da Araçlar'daki saat simgesi.
- **Testler:** `export_plan_test` (+5: M4A, susturulmuş yalnızca ses reddi, karışım + kesme + susturulmuş/aralık dışı kanalların atılması, susturulmuş görüntü + müzik, çok kanallı M4A), `preview_controller_test` (+1: ek ses kanalları yükleme ve değişince gönderilir).

## Phase 2f — Medya Araçları (CI'da derlendi + testler geçti, cihazda doğrulama bekliyor)
- Sekme artık yer tutucu değil. Telefondaki herhangi bir dosyayla çalışır (sistem seçicisi, `content://`, depolama izni yok, projeye kopyalanmaz). Kanal `vroq/tools` (`ToolsBridge.kt`), istek modeli `media_tools.dart` (saf Dart, testli).
- **Medya bilgisi:** kapsayıcı, süre, çözünürlük/döndürme, bit hızı, her akış (kodek, kare hızı, örnekleme hızı, kanal, dil), etiketler (başlık/sanatçı/albüm/konum…); fotoğraflarda EXIF (kamera, pozlama, diyafram, ISO, konum).
- **Sıkıştır:** 1080p/720p/480p/orijinal × yüksek/orta/küçük (0,10/0,07/0,045 bit/piksel/kare), sesi kaldır; tahmini boyut gösterilir.
- **Kırp:** video ya da ses, aralık kaydırıcısı; yeniden kodlanır (kare hassasiyeti). Ses dosyası → M4A.
- **Birleştir:** 2–50 dosya, sürükleyerek sıralama; videolar ilkinin boyutuna sığdırılır, sesler normalize edilir. Video + ses karışımı reddedilir.
- **Sesi çıkar / dönüştür:** M4A (AAC); MP3/WAV/FLAC/OGG → M4A dönüştürme de budur.
- **GIF yap:** en fazla 15 sn, 320/480/640 px, 8/10/15 kare/sn. Kendi kodlayıcımız `GifEncoder.kt` (kare başına median-cut 256 renk + Floyd–Steinberg + LZW; bağımlılık yok). JVM'de derlenip PIL ile çözülerek doğrulandı (gürültülü karelerde bit bit aynı, LZW tablo sıfırlamaları dahil).
- **Kare kaydet:** seçilen andaki kare, JPEG %95.
- Sonuçlar `cache/tools/` içinde; dışa aktarma gibi **Cihaza kaydet** / **Paylaş**. Geçmişe `tool:<ad>` olarak yazılır.
- **Testler:** `media_tools_test` (9 test: ad temizleme, istek kanalları, kırpma aralığı, birleştirme sınırları, GIF sınırları, boyut tahmini, bilgi ayrıştırma).

## Phase 2g — zaman çizelgesinde dalga formu (CI'da derlendi + testler geçti, cihazda doğrulama bekliyor)
- `MediaBridge` "waveform": ilk ses akışı MediaCodec ile PCM'e çözülür (16 bit ya da float), her 1/50 sn için en yüksek örnek 0..255 bayt olarak `<proje>/cache/waves/<asset>.peaks` dosyasına yazılır (en fazla 4 saat). Asset silinince dosya da silinir (`ProjectStore.waveformFile`, testli).
- Editör eksik dalga formunu ilk gösterimde arka planda üretir; ses kliplerinde karekök ölçekli çizilir, kırpma ve yakınlaştırmayı izler.

## Phase 2d — MP4 dışa aktarma (CI'da derlendi + testler geçti, cihazda doğrulama bekliyor)
- **Kodlayıcı:** Media3 Transformer 1.4.1 + Media3 Effect (Apache-2.0), donanım MediaCodec; H.264 + AAC, MP4. FFmpeg gerekmez. Kanal `vroq/export` (`ExportBridge.kt`).
- **Ne aktarılır:** önizlemenin oynattığı kanal (ilk görünür video kanalı), aynı kesimlerle — taslak kaydedilmemiş olsa bile ekranda görülen. `export_plan.dart` (saf Dart, testli) `PlaybackPlan`'ı diziye çevirir: video parçaları kaynak aralığıyla, fotoğraflar ve boşluklar süreyle. Eksik dosya = siyah boşluk; sondaki boşluklar atılır; 1 ms'den kısa parçalar sonraki boşluğa katılır.
- **Fotoğraflar:** yerelde çözülür (EXIF döndürmesi uygulanır, en fazla çıktının 2 katına küçültülür) ve JPEG olarak verilir; boşluklar tek bir siyah PNG. Her öğe çıktı boyutuna sığdırılır (siyah bant). Sessiz öğelere sessizlik eklenir (`experimentalSetForceAudioTrack`); susturulmuş kanal sessiz dosya verir.
- **Ayarlar:** Tam (zaman çizelgesi boyutu, ör. 1080×1920) ya da 720p (kısa kenar 720); kare hızı zaman çizelgesinden (tam sayıya yuvarlanır); bit hızı projenin `exportSettings.videoBitrateKbps` değeri, yoksa ~0,1 bit/piksel/kare (0,5–50 Mb/sn).
- **Akış:** Editör üst çubuğunda Dışa aktar → boyut seç → ilerleme (%), İptal → bitti: **Cihaza kaydet** (sistem "Farklı kaydet" ekranı, izin gerekmez) ya da **Paylaş** (FileProvider, yalnızca `cache/exports/`). Dışa aktarma sürerken ekran açık kalır. Önceki dışa aktarma dosyası bir sonrakinde silinir.
- **Hatalar:** `no_space`, `missing`, `unsupported`, `busy`, `export` (Media3 hata adı), `cancelled` → TR/EN mesajlar.
- **Testler:** `export_plan_test` (12 test: boş/yalnızca ses/gizli kanal reddi, sıra ve kaynak aralığı, çakışma, eksik dosya, kısa parça, susturma, çift sayılı boyut, 720p, kare hızı, dosya adı, bit hızı ayarı). CI run 46722875025: analyze temiz (yalnızca eski info'lar), 44 uygulama testi geçti, APK derlendi.
- **Sınırlar:** tek görüntü kanalı (katman/üst üste bindirme yok); parça sınırları milisaniyeye yuvarlanır. (Ses kanalı karışımı ve M4A: Phase 2e.)

## Phase 2c — dokunmatik zaman çizelgesi ve klip düzenleme (CI'da derlendi + testler geçti, cihazda doğrulama bekliyor)
- **Zaman çizelgesi (`timeline_view.dart`):** oynatma çizgisi ortada sabit, kanallar altından kayar. Tek parmak = gezinme (önizlemeyi duraklatır, hızlı arama), iki parmak = yakınlaştırma (6–800 px/sn). Cetvel, video kliplerinde küçük resim şeridi, ses klipleri yeşil; gizli/susturulmuş kanallar soluk. Uzun klipler yalnızca görünen kısmı kadar çizilir.
- **Seçim + kırpma:** klibe dokun → kırmızı çerçeve ve iki tutamaç. Kırpma **ripple**: klibin başlangıcı yerinde kalır, sonraki klipler uzunluk farkı kadar kayar (boşluk/çakışma oluşmaz). Kareye yaslanır; en az 0,1 sn; kaynak süresini aşamaz (süresi bilinmeyen medya uzatılamaz); fotoğraflar 10 dk'ya kadar uzar. Sol tutamaçta sürüklerken iz parmağı takip eder, bırakınca boşluk kapanır. Sürükleme sırasında önizleme yeni kenar karesini gösterir (orijinal klip aralığı içinde); bırakınca çalma listesi bir kez yeniden yüklenir.
- **Araç çubuğu:** Böl (oynatma çizgisinden; seçili klip ya da çizginin altındaki ilk kilitsiz klip), Sola/Sağa taşı (komşuyla yer değiştirir, ikilinin kapladığı aralık korunur), Sil (ripple).
- **Geri al / Yinele:** taslak manifest anlık görüntüleri (100 adım). İçe aktarma ve medya kaldırma geçmişi temizler (diskteki dosyalarla tutarlılık için).
- **Düzen:** önizleme (ekranın ~%34'ü) + oynat/zaman kodu/geri al/yinele + zaman çizelgesi + araç çubuğu sabit; Medya, Kanallar, ayarlar altta kayar. Eski kaydırıcı kaldırıldı (zaman çizelgesi gezinmeyi üstlendi).
- **Testler:** `clip_edit_test` (kare yaslama, uç kırpma/ripple/sınırlar, baş kırpma kaynak noktası, fotoğraf uzatma, bilinmeyen süre, bölme, kilitli kanal, taşıma, `clipAt`, geri al/yinele). CI run 46709476693: analyze temiz (yalnızca eski info'lar), 32 test geçti.

## Phase 2b (dilim 1) — önizleme oynatma (CI'da derlendi + testler geçti, cihazda doğrulama bekliyor)
- **Oynatıcı:** Media3 ExoPlayer 1.4.1 (Apache-2.0), Flutter `SurfaceProducer` dokusuna çizer (Impeller uyumlu; yüzey arka planda bırakılır, dönüşte yeniden bağlanır). Kanal `vroq/player` (`PlayerBridge.kt`).
- **Zaman çizelgesi → çalma listesi:** `playback_plan.dart` (saf Dart, testli). Önizlenen kanal: ilk görünür video kanalı, yoksa ilk ses kanalı. Video/ses klipleri `ClippingMediaSource` (sourceIn..sourceIn+süre); fotoğraflar ve boşluklar `SilenceMediaSource` (resmi Flutter çizer, boşluk siyah). Tek saat tüm zaman çizelgesini sürer.
- **Editör:** önizleme çerçevesinde video dokusu (kendi en-boy oranı, platform döndürmediyse Flutter döndürür), oynat/duraklat, kaydırıcı (sürüklerken anahtar kareye hızlı arama, bırakınca tam arama), zaman kodu. Taslak değişince çalma listesi yalnızca bölümler değiştiyse yeniden yüklenir; susturma yalnızca ses düzeyini değiştirir.
- Uygulama arka plana geçince ve Editör sekmesinden çıkınca duraklar.
- **Testler:** `playback_plan_test` (boşluk, çakışma kesme, gizli kanal → ses, eksik dosya, konum eşleme), `preview_controller_test` (sahte oynatıcı ile yükleme, arama, susturma, sona gelince baştan, sürükleme).
- **Sınırlar:** tek görüntü kanalı önizlenir (katman yok). Ek ses kanalları Phase 2e'de eklendi.

## Phase 2a — tamamlandı (CI'da derlendi + testler geçti, cihazda doğrulama bekliyor)
- **Medya içe aktarma (Android):** sistem belge seçicisi (depolama izni gerekmez), çoklu seçim, video/ses/fotoğraf. Kopya `.part` dosyasına akışla yazılır, `fsync` + yeniden adlandırma; ilerleme çubuğu; boş alan denetimi (dosya + 64 MB pay).
- **Meta veri:** süre (µs), çözünürlük, döndürme, kare hızı, video/ses kodeği, örnekleme hızı, kanal, bit hızı, MIME (`MediaMetadataRetriever` + `MediaExtractor`; fotoğraflarda EXIF yönü).
- **Küçük resim:** 320 px JPEG, `cache/thumbs/` (video: ~1. saniye; ses: gömülü kapak; fotoğraf: döndürülmüş).
- **Bütünlük:** SHA-256 Rust çekirdeğinde, arka plan isolate'te. Aynı dosya ikinci kez eklenmez.
- **Tutarlılık:** önce dosyalar, sonra manifest; kayıt başarısızsa kopyalar silinir. Medya kaldırmada önce manifest, sonra dosya. Yarım `.part` dosyaları proje açılışında temizlenir.
- **Editör:** Medya kutusu (küçük resim, süre), ayrıntı sayfası, "Zaman çizelgesine ekle" (uygun kilitsiz kanalın sonuna), klip kaldırma (ripple), önizleme çerçevesinde ilk klibin küçük resmi, kaydedilmemiş değişiklik algısı klipleri de kapsar.
- **Format:** `AssetRef.name`, `AssetRef.media` (isteğe bağlı, geriye uyumlu; sürüm artırımı yok), sıkılaştırılmış göreli yol denetimi.
- **Uygulama ikonu** (kaynak: `docs/brand/app_icon.svg`).
- **FFmpeg kararı:** LGPL, dinamik `.so`, GPL bileşen yok; kodlama MediaCodec ile (`docs/LICENSES.md`).

## Phase 1 — tamamlandı
Rust çekirdeği (zaman matematiği, zaman kodu, SHA-256, C ABI), `.vroq` proje formatı (atomik kayıt, `.bak` kurtarma, göç altyapısı), SQLite indeks, 5 sekmeli mobil kabuk, TR/EN, uygulama içi güncelleme (GitHub Releases + SHA-256 + aynı imza), imzalı CI yayını.

## Bekleyen
- YouTube: paylaşım menüsünden bağlantı alma (`ACTION_SEND` text/plain), indirileni doğrudan projeye ekleme.
- Phase 2 cihaz kabul testi (2a–2g).
- Phase 3 (düzenleme derinliği): çok katmanlı görüntü (bindirme, resim içinde resim), kanal başına ses düzeyi / geçişler, metin ve altyazı kanalları, klibi sürükleyerek taşıma, fling, mıknatıs.
- İsteğe bağlı FFmpeg (LGPL) çözücü: yalnızca Android'in açamadığı biçimler gerçek bir sorun olursa (aşağıya bakın).
- Windows masaüstü (`apps/desktop`) — mobil öncelikli.

## FFmpeg kararı — güncelleme (2026-12-01)
Phase 2'nin hedefi olan içe aktarma, önizleme, düzenleme, dışa aktarma ve tüm Medya Araçları (sıkıştır, kırp, birleştir, ses, GIF, kare, meta veri) FFmpeg olmadan Media3 + MediaCodec ile yapıldı. FFmpeg'i şimdi eklemek APK'yı ~10–20 MB büyütür, CI süresini ABI başına ~10+ dk uzatır ve yalnızca platformun çözemediği nadir biçimlere (AVI/WMV, bazı MKV kodekleri, AC-3/DTS ses) yarar. Bu yüzden Phase 2 kapsamından çıkarıldı; ihtiyaç doğarsa ayrı bir "geniş biçim desteği" dilimi olarak (LGPL, yalnızca çözücüler, dinamik `.so`) eklenecek. Lisans kararı (`docs/LICENSES.md`) geçerliliğini korur.

## Bilinen hatalar / riskler
- YouTube indirme: cihazda henüz denenmedi. YouTube istemci/imza değişiklikleri indirmeyi bozabilir (çözüm: NewPipeExtractor sürümünü yükseltmek). Google Play bu özelliği kabul etmez; dağıtım GitHub Releases ile.
- Phase 2a–2g cihazda henüz denenmedi (Kotlin köprüleri ve dokunmatik hareketler yalnızca CI'da derlendi).
- Ses karışımı: Media3 1.4.1'in çoklu dizi karıştırması cihazda ilk denenecek şeylerden; 2'den fazla kanallı (5.1) ses girişleri normalize edilemez ve dışa aktarma hatası verir. Ses kanalları arasındaki boşluk için sessiz WAV geçici olarak boşluk uzunluğu kadar yer kaplar (10 dk ≈ 105 MB).
- Önizlemede ek ses kanalları ayrı oynatıcılarda çalar; video klip geçişlerindeki kısa tamponlamalarda ~120 ms'ye kadar kayma olabilir (sonra düzeltilir).
- Araçlar ve dışa aktarma tek iş kuyruğu paylaşır (aynı anda biri). Android 15 `mediaProcessing` servisine süre sınırı koyar; aşılırsa iş iptal edilir.
- GIF kareleri `MediaMetadataRetriever` ile tek tek alınır: 15 sn × 15 kare/sn uzun sürebilir (ilerleme gösterilir).
- Sıkıştırma/birleştirmede döndürülmüş (dikey telefon) videolarda çıktı yönü cihazda doğrulanmalı.
- Dışa aktarma: aynı dizide video + fotoğraf karışımı Media3 1.4.1'de cihaza/kodlayıcıya göre sorun çıkarabilir; cihazda ilk denenecek şey bu. Sorun olursa Media3 1.5+'a geçiş ya da fotoğrafları önceden kısa videoya çevirme seçenek.
- Kırpma sırasında klibin orijinal aralığı dışına uzatılan kısım, parmak kalkana kadar önizlemede görünmez.
- Zaman çizelgesinde savurma (fling) ataleti ve kanallar arası klip sürükleme yok.
- Önizlemede bir videodan sonraki videonun ilk karesi çizilene kadar kısa süre önceki kare görünebilir.
- Seçicideki dosya izni geçicidir; kopya hemen yapıldığı için sorun değil, ama "projeye kopyalamadan bağla" modu ileride kalıcı izin (`takePersistableUriPermission`) gerektirecek.
- Platformun çözemediği biçimler (AVI/WMV, bazı MKV kodekleri, AC-3/DTS) "desteklenmeyen dosya" olarak reddedilir (FFmpeg kararına bakın).
- Flutter 3.47+ `package:flutter/material.dart` için kullanımdan kaldırma bildirimi veriyor (`material_ui`'ye geçiş) — yalnızca bilgi düzeyi, derlemeyi etkilemiyor.
- En büyük mimari risk: çok katmanlı gerçek zamanlı önizleme (Rust compositing + Flutter Texture).

## Derleme durumu
| Hedef | Durum |
|---|---|
| Rust (x86_64 Linux, Android arm64/armv7/x86_64) | ✅ |
| Flutter Android APK | ✅ CI run 47426558936 (dal `phase2h-youtube`, 2e–2h): analyze temiz (yalnızca info), 63 uygulama testi + 20 project_format testi geçti, APK derlendi |
| Windows | ❌ başlanmadı |

## Test sonuçları
- Rust: 6 birim + 4 FFI testi.
- project_format: + MediaInfo gidiş-dönüş, eski asset'ler, geçersiz meta veri/yol, asset dosya yardımcıları, `.part` temizliği.
- Uygulama (63): + `youtube_download_test`, `media_tools_test`, `export_plan_test` karışım/M4A, `preview_controller_test` ek ses kanalları, `export_plan_test` (dışa aktarma dizisi, boyut, kare hızı, dosya adı), `clip_edit_test` (kırpma, bölme, taşıma, geri al), `timeline_ops` (uzantı seçimi, ardışık yerleştirme, kilitli kanal, ripple silme, asset kaldırma sonrası geçerli manifest), `ProbedMedia` ayrıştırma, süre biçimi.

## Engeller
- Bu oturumda Flutter/Dart/Android SDK yok (ağ kısıtlı) → derleme ve testler CI'da.

## Sonraki görevler
1. Cihazda Phase 2 kabul testi (`docs/TESTING_GUIDE.md` → "Phase 2 manuel kabul testi"). Öncelik: müzik kanallı MP4 dışa aktarma, M4A, arka planda dışa aktarma bildirimi, GIF, dikey video sıkıştırma.
2. Bulunan hataları düzelt, `phase2e-audio-tools` → `main` birleştir (otomatik güncelleme yayını).
3. Phase 3 planı: katmanlar, ses düzeyi/geçişler, metin/altyazı, klip sürükleme.
