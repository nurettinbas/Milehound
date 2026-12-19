---
name: test-dongusu
description: >-
  Milehound testlerini her çalıştırışta zorunlu akış: test arka planda koşar,
  ilerleme yüzdesi her %5'te sohbete yazılır (ne olursa olsun), geçmeyen test
  olursa hata çözülür ve yalnız düşen testler yeniden çalıştırılır (suite baştan alınmaz); yeşil olana kadar
  döngü sürer. Testleri çalıştırma, yeniden çalıştırma, doğrulama isteklerinde
  kullan: "testleri çalıştır", "run tests", ./scripts/run_tests.sh,
  scripts/test_focus.py, xcodebuild test, unit / snapshot / UI test, XCUITest,
  main-feature-gate test adımı, bir değişiklikten sonra testle doğrulama,
  yüzde, kalan süre.
---

# Test döngüsü: yüzde sohbette, kırmızı → düzelt → düşenleri yeniden koş

Bu akış her test çalıştırmasında uygulanır. Kullanıcı açıkça başka bir yol istemedikçe atlanmaz.

Cursor sohbetinde testler `.cursor/skills/run-tests-subagent/SKILL.md` ile Grok 4.7 Medium Fast subagent’ta koşar. Bu dosya Claude Code içindir. İlerleme cümlesi her iki yerde aynıdır.

## 1. Başlat (arka planda, log dosyasına)

Komutu kullanıcının isteğine göre seç:

| İstek | Runner argümanları |
|-------|--------------------|
| Tam suite / belirtilmemiş | `--suite all --target all` |
| Yalnız unit + snapshot | `--suite all --target unit` |
| Yalnız UI | `--suite all --target ui` |
| Tek sınıf / metot | `--only <Class[/testName]> --target all` |

Bash ile, `run_in_background: true`, `dangerouslyDisableSandbox: true` (xcodebuild ve Simülatör gerekir):

```bash
cd /Users/nurettin/Carinho && mkdir -p build/test-focus && rm -f build/test-focus/progress.log && \
{ PYTHONUNBUFFERED=1 python3 scripts/test_focus.py <argümanlar> ; echo "TEST_EXIT=$?" ; } \
  > build/test-focus/progress.log 2>&1
```

Kullanıcının verdiği `DESTINATION`, `PAD_DESTINATION`, `LEGACY_DESTINATION` değerlerini komutun başına ekle.

## 2. Yüzdeyi sohbete aktar (zorunlu)

Hemen ardından Monitor aracını aç (ToolSearch ile `select:Monitor` yükle):

- `command`: `cd /Users/nurettin/Carinho && .claude/skills/test-dongusu/watch.sh`
- `description`: `Milehound test ilerlemesi`
- `timeout_ms`: `1800000`

Kurallar:

- Koşu başlarken runner `▸ Toplam: N test (iPhone X + iPad Y) · tahmini test süresi ~MM:SS` satırını basar. Bu satırı sohbete aynen aktar: kullanıcı en başta toplam test sayısını ve tahmini süreyi görmeli.
- Monitor'dan gelen **her ilerleme olayında** sohbete tek satır yaz. Satır her zaman **tüm koşunun** toplamını gösterir, tek cihaz geçişinin değil. `build/test-focus/status.txt` aynı cümleyi tutar. Alanların hepsi zorunlu, hiçbiri atlanmaz:

  `Testler: %45 · 754/1675 test · çalışan 1 · ✓750 ✗2 ↷2 · 12:40 geçti · ~07:10 kaldı · iPhone`

  | Alan | Kaynak (runner satırı) |
  |------|------------------------|
  | Yüzde | `%45`, tüm cihaz geçişleri dahil |
  | Biten / toplam | `754/1675 test`, toplam = test sayısı × cihaz geçişi |
  | Çalışan | `çalışan 1` |
  | Geçen / düşen / atlanan | `✓750 ✗2 ↷2` |
  | Geçen süre | `12:40 geçti`, runner başladığından beri (derleme dahil) |
  | Kalan süre | `~07:10 kaldı`, bundan sonraki cihaz geçişleri dahil |

  Runner satırındaki sayıları kendin yeniden hesaplama, olduğu gibi aktar. Hiçbir olayı sessiz geçme; başarısızlık olsa da yüzdeyi yazmaya devam et.
- `1/3`, `2/3`, `3/3`, `iPhone 1/2` ilerleme değildir. Sohbete yazma.
- ✗ / ⏱ / 💥 / ⚠ satırı gelirse yüzdeyle birlikte hangi testin düştüğünü de yaz.
- Monitor 30 dakikada sona erer. `TEST_EXIT=` gelmediyse aynı komutla **hemen yeniden kur**. `tail -n +1` sayesinde son yüzde yeniden gelir; tekrarlayan satırları yazma, sadece son yüzdeyi bir kez belirt.
- Log 10 dakikadan uzun süre hiç ilerlemezse bunu sohbette söyle ve [§3](#3-sonuç) içindeki takılma yolunu izle.
- Sonuç gelmeden "geçti" deme. Yeşil sonucu uydurma.

## 3. Sonuç

`TEST_EXIT=0` ve özette `Başarısız 0`, `Çalışmayan 0` → **yeşil.** Sohbette kısa tablo ver: geçen, atlanan, süre, result bundle. Döngü biter.

Başka her durum (derleme hatası, başarısız test, süre aşımı, çökme, takılma, sıfır olmayan çıkış) → **kırmızı.** 4. adıma geç.

## 4. Kırmızı → düzelt → düşenleri yeniden çalıştır

1. Sohbette sade bir dille söyle: ne kırıldı, hangi test ya da derleme adımı, suite yüzde kaçta kaldı.
2. Nedeni bul: `build/test-focus/progress.log`, `build/test-focus/status.txt`, `build/test-focus/run.log`, `build/test-focus/last-run.json` (her testin mesajları, snapshot görüntü yolları), varsa `hang-*.txt`.
3. Kök nedeni düzelt: uygulama ya da test kaynağı. Testi atlamak, `XCTSkip` eklemek, beklentiyi gevşetmek ya da testi silmek düzeltme sayılmaz.
4. Hızlı kontrol: `python3 scripts/test_focus.py --failed` ile yalnız düşenleri aynı şekilde (arka plan + Monitor + yüzde) çalıştır. Hâlâ kırmızıysa 2. adıma dön.
5. Düşenler geçince döngü biter. **Tam suite'i baştan çalıştırma** (kullanıcı kararı: her düzeltmeden sonra 40 dakikalık koşu beklenmez). Koşu yarıda kaldıysa (iptal, çökme, takılma) `python3 scripts/test_focus.py --resume` ile kaldığı yerden devam et: yalnız bitmemiş ve düşen testler koşar.
6. Yeşil olana kadar tekrarla.

Yeni test dosyası eklediysen çalıştırmadan önce `python3 scripts/sync_xcode_test_sources.py` çalıştır.

### Kullanıcıya sormadan yapma

- Snapshot referansını yeniden kaydetmek (önce farkın gerçekten beklendiğini göster).
- SwiftData store'u sıfırlamak.
- Kullanıcının istemediği bir ürün davranışını değiştirmek.

### Dur ve kullanıcıya dön

- Aynı test 3 düzeltme turundan sonra hâlâ düşüyorsa: ne denendiğini ve kalan seçenekleri anlatıp karar iste.
- Xcode, Simülatör ya da runtime eksikse: durumu söyle, bekle.

## Kısa özet

| Adım | Ne |
|------|----|
| Başlat | `test_focus.py` arka planda → `progress.log` + `status.txt` |
| İzle | Monitor + `watch.sh` → her %5'te sohbete tek satır (`%`, biten/toplam, geçen, kalan) |
| Yeşil | Tablo ver, bitir |
| Kırmızı | Nedeni bul → düzelt → `--failed` (yarıda kaldıysa `--resume`) → düşenler yeşil olana kadar tekrarla |
