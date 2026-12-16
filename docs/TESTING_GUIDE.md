# Test kılavuzu

```bash
cd engine/rust_core && cargo test && cargo clippy --all-targets -- -D warnings
cd packages/project_format && dart pub get && dart test
cd apps/mobile && flutter test
```

| Kapsam | Dosya |
|---|---|
| Zaman matematiği, bölme, SHA-256 test vektörleri (FIPS) | `engine/rust_core/src/*.rs` |
| C ABI (Dart'ın çağırdığı biçimde) | `engine/rust_core/tests/ffi_abi.rs` |
| Manifest JSON, doğrulama, göç, atomik kayıt, kurtarma, çoğaltma, path traversal | `packages/project_format/test/` |
| Dil tablolarının eşitliği, biçimlendirme | `apps/mobile/test/` |
| Oynatma planı, ses kanalı karışımı, dışa aktarma dizisi, M4A, araç istekleri | `apps/mobile/test/` (`playback_plan`, `export_plan`, `media_tools`, `preview_controller`) |
| GIF kodlayıcı (`GifEncoder.kt`) | Cihaz dışı: JVM'de derlenip PIL ile çözülerek doğrulandı (CI'da değil) |

## Phase 1 manuel kabul testi (cihazda)
1. Uygulamayı aç → Ana Sayfa'da veritabanı ve Rust çekirdeği yeşil.
2. Yeni proje (9:16, 30 fps) → editör açılır.
3. Kare hızını 60 yap, Video 1'i kilitle → Kaydet → "Kaydedildi"; manifest SHA-256 değişir.
4. Uygulamayı tamamen kapat, yeniden aç → proje listede, ayarlar korunmuş.
5. Yeniden adlandır, çoğalt → iki proje.
6. Sil → onay penceresi → proje kaybolur; Ayarlar'da depolama düşer.
7. Dili İngilizce yap → uygulamayı yeniden aç → İngilizce kalır.

## Phase 2 manuel kabul testi (cihazda)
1. Projeye video, fotoğraf ve bir müzik dosyası ekle; video ve fotoğrafı Video 1'e, müziği Audio 1'e koy. Dalga formu birkaç saniye içinde ses klibinde görünür.
2. Kırp/böl/taşı/geri al; önizlemede müzik görüntüyle birlikte çalar, ileri-geri sarınca senkron kalır.
3. Dışa aktar → Tam: özet "Ses: 2 kanal karıştırılır" der. Başlat, hemen ana ekrana dön: bildirimde ilerleme ve İptal görünür. Geri dön → bitti → Cihaza kaydet → galeride müzikli MP4 oynar.
4. Video 1'i gizle → Dışa aktar: M4A önerilir → kaydet → müzik çalarda oynar.
5. Video 1'i sustur (gizlemeden) → MP4'te yalnızca müzik duyulur.
6. Bildirimden İptal → "Dışa aktarma iptal edildi"; Daha Fazla → Dışa aktarma geçmişi'nde bitti/iptal satırları.
7. Araçlar: Medya bilgisi (video + fotoğraf), Sıkıştır 720p (dikey video yönü doğru mu), Kırp (ses dosyası → M4A), Birleştir (2 video, sıra değiştir), Sesi çıkar (MP3 → M4A), GIF (5 sn, 480 px), Kare kaydet. Her birinde Paylaş ve Cihaza kaydet.
8. Araçlar → YouTube / Instagram'dan indir (ayrıntı: 2i): herkese açık bir Reels (MP4 ve M4A), birden çok videolu gönderi, yalnızca fotoğraflı gönderi ("bu gönderide video yok"), gizli hesap gönderisi (anlaşılır hata), İptal. Ardından bir YouTube bağlantısı hâlâ inmeli.

Test geçti demek için testin gerçekten çalıştırılmış olması gerekir.
