# Lisanslar

## Şu an kullanılanlar
| Bileşen | Lisans |
|---|---|
| Flutter / Dart SDK | BSD-3-Clause |
| sqflite, path_provider, path, ffi | BSD-3-Clause / BSD-2 |
| SQLite | Public domain |
| Rust std | MIT / Apache-2.0 |
| AndroidX (core), Media3 ExoPlayer, Transformer, Effect | Apache-2.0 |
| NewPipeExtractor v0.27.1 (YouTube indirme, JitPack) | **GPL-3.0-or-later** |
| ↳ Rhino, jsoup, protobuf-javalite, nanojson, jsr305 | MPL-2.0 / MIT / BSD-3 / Public domain / Apache-2.0 |
| desugar_jdk_libs_nio (yalnızca derleme, Java API desteği) | GPL-2.0 + Classpath Exception |

## Uygulama lisansı (2026-12-05): GPL-3.0
- YouTube indirme özelliği için NewPipeExtractor (GPL-3.0) eklendi. Bu yüzden **VROQ STUDIO'nun tamamı GPL-3.0-or-later** altında dağıtılır (`LICENSE`). Kaynak kodu zaten herkese açık GitHub deposunda; her APK sürümü bu depodaki bir commit'ten derlenir.
- Bundan sonra eklenecek bağımlılıklar GPL-3.0 ile uyumlu olmalı (Apache-2.0, MIT, BSD, LGPL, MPL-2.0 uyumlu; kapalı kaynak SDK'lar değil).
- Aşağıdaki "uygulama kapalı kaynak kalabilir" gerekçesi artık geçerli değil; FFmpeg için LGPL kuralı yine de geçerli (GPL bileşenleri ve patentli kodlayıcılar eklenmez).
- Google Play, YouTube'dan indirme yapan uygulamaları kabul etmiyor; dağıtım GitHub Releases (uygulama içi güncelleme) ile sürer.

## FFmpeg kararı (2026-12-01): LGPL + MediaCodec
- FFmpeg **LGPL-2.1+** yapılandırmasıyla derlenecek (`--disable-gpl --disable-nonfree`), Android'de ayrı `.so` olarak **dinamik** bağlanacak; kaynak/derleme betiği depoda tutulacak.
- GPL bileşenleri (x264, x265, fdk-aac vb.) **kullanılmaz**. H.264/HEVC/AAC kodlama cihazın donanım kodlayıcısıyla (Android `MediaCodec`) yapılır.
- Gerekçe: uygulama kapalı kaynak kalabilir ve Play Store'a uygundur; patent riskini platform kodlayıcısı taşır.
- **Güncelleme:** Phase 2'nin tamamı (önizleme, dışa aktarma, ses karışımı, Medya Araçları, GIF — kendi kodlayıcımız) FFmpeg olmadan yapıldı; FFmpeg yalnızca ileride geniş biçim desteği gerekirse, bu kurallarla eklenecek.
- Phase 2'nin ilk dilimi (içe aktarma, meta veri, küçük resim) FFmpeg'e gerek duymadan Android'in kendi `MediaMetadataRetriever`/`MediaExtractor` API'leriyle yapıldı. FFmpeg, platformun okuyamadığı biçimler (MKV/WEBM ayrıntıları, FLAC vb.) ve dönüştürme araçları için eklenecek.
