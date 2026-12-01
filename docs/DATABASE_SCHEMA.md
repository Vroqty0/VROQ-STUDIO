# SQLite şeması — v1

Dosya: `<uygulama belgeleri>/VROQ/vroq.db`. Proje içeriği burada tutulmaz; yalnızca indeks ve uygulama meta verisi.

| Tablo | Amaç |
|---|---|
| `projects` | Hızlı listeleme indeksi: id, name, created_at, modified_at, last_opened_at, width, height, fps_num, fps_den, aspect. Her açılışta diskten yeniden kurulur. |
| `preferences` | key/value tercihler (ör. `ui.language`). |
| `export_history` | Dışa aktarma ve Medya Araçları çalıştırmaları: `output_path` = yalnızca dosya adı (dosya önbellekte geçicidir), `preset` (`mp4 1080x1920`, `m4a`, `tool:gif`…), `status` (`done`/`failed`/`cancelled`), `created_at`; en yeni 200 satır tutulur. |
| `cache_entries` | Henüz kullanılmıyor: küçük resimler ve dalga formları proje klasöründe (`cache/thumbs`, `cache/waves`) tutulur ve her zaman yeniden üretilebilir; proxy dosyaları gelirse burada izlenecek. |

Zamanlar epoch milisaniye (UTC). Göçler `AppDatabase._migrations` listesinde; i. eleman v(i)→v(i+1). Var olan göç asla değiştirilmez. API anahtarları **asla** SQLite'a yazılmaz (Android Keystore, Phase 4).
