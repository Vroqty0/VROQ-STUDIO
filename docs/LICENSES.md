# Lisanslar

## Şu an kullanılanlar
| Bileşen | Lisans |
|---|---|
| Flutter / Dart SDK | BSD-3-Clause |
| sqflite, path_provider, path, ffi | BSD-3-Clause / BSD-2 |
| SQLite | Public domain |
| Rust std | MIT / Apache-2.0 |
| AndroidX (core), Media3 ExoPlayer, Transformer, Effect | Apache-2.0 |

## FFmpeg kararı (2026-12-01): LGPL + MediaCodec
- FFmpeg **LGPL-2.1+** yapılandırmasıyla derlenecek (`--disable-gpl --disable-nonfree`), Android'de ayrı `.so` olarak **dinamik** bağlanacak; kaynak/derleme betiği depoda tutulacak.
- GPL bileşenleri (x264, x265, fdk-aac vb.) **kullanılmaz**. H.264/HEVC/AAC kodlama cihazın donanım kodlayıcısıyla (Android `MediaCodec`) yapılır.
- Gerekçe: uygulama kapalı kaynak kalabilir ve Play Store'a uygundur; patent riskini platform kodlayıcısı taşır.
- **Güncelleme:** Phase 2'nin tamamı (önizleme, dışa aktarma, ses karışımı, Medya Araçları, GIF — kendi kodlayıcımız) FFmpeg olmadan yapıldı; FFmpeg yalnızca ileride geniş biçim desteği gerekirse, bu kurallarla eklenecek.
- Phase 2'nin ilk dilimi (içe aktarma, meta veri, küçük resim) FFmpeg'e gerek duymadan Android'in kendi `MediaMetadataRetriever`/`MediaExtractor` API'leriyle yapıldı. FFmpeg, platformun okuyamadığı biçimler (MKV/WEBM ayrıntıları, FLAC vb.) ve dönüştürme araçları için eklenecek.
