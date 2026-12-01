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

## Phase 1 manuel kabul testi (cihazda)
1. Uygulamayı aç → Ana Sayfa'da veritabanı ve Rust çekirdeği yeşil.
2. Yeni proje (9:16, 30 fps) → editör açılır.
3. Kare hızını 60 yap, Video 1'i kilitle → Kaydet → "Kaydedildi"; manifest SHA-256 değişir.
4. Uygulamayı tamamen kapat, yeniden aç → proje listede, ayarlar korunmuş.
5. Yeniden adlandır, çoğalt → iki proje.
6. Sil → onay penceresi → proje kaybolur; Ayarlar'da depolama düşer.
7. Dili İngilizce yap → uygulamayı yeniden aç → İngilizce kalır.

Test geçti demek için testin gerçekten çalıştırılmış olması gerekir.
