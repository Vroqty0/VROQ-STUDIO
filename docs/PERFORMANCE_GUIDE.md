# Performans kılavuzu

## Phase 1'de uygulananlar
- Dosya hash'i Rust'ta 1 MiB parçalarla akışlı (bellek sabit).
- Proje listesi manifest ayrıştırmadan SQLite indeksinden gelir.
- Rust release profili: LTO, codegen-units=1, panic=abort, strip.

## Hedefler (doküman B2.8 önerisi, Phase 7'de ölçülecek)
- 1080p önizleme 30 fps, 4 eşzamanlı video katmanı.
- 4 GB RAM'li Android cihazda 10 dakikalık proje çökmeden.
- Export hızı ≥ gerçek zamanın 1×'i (orta seviye cihaz, donanım encoder).
