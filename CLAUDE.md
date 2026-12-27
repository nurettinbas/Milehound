# Milehound — Claude Code kuralları

## Testler (her sohbette geçerli)

Test çalıştıran her istekte `.claude/skills/test-dongusu/SKILL.md` akışını izle:

1. `scripts/test_focus.py` arka planda koşar, çıktısı `build/test-focus/progress.log` dosyasına gider. Canlı özet `build/test-focus/status.txt` içindedir.
   - Aynı komut `.claude/skills/test-dongusu/live.py` ile tarayıcıda canlı ekranı açar: bütün adımların toplamı tek çubukta (yüzde, geçen/kalan süre, hata), altında adım detayları; bekleyen adımlar kuyruk sırası, ne yapacağı, tahmini süre ve başlama saatiyle görünür. Test dışındaki uzun işler de `live.py set` ile aynı ekrana yazar. Her koşuda zorunludur (`--only`, `--failed`, `--resume` dahil).
2. Monitor + `.claude/skills/test-dongusu/watch.sh` ile ilerleme her %5'te sohbete yazılır. Bu, sonuç ne olursa olsun yapılır.
   - Başta toplam test sayısı ve tahmini süre yazılır (`▸ Toplam:` satırı).
   - Her satır **tüm koşunun** toplamını gösterir (bütün cihaz geçişleri: iPhone + iPad + legacy), tek geçişin veya `1/3` derleme adımının değil. Zorunlu alanlar: yüzde, biten/toplam, çalışan adet, ✓/✗, geçen süre, kalan süre. Örnek: `Testler: %45 · 754/1675 test · çalışan 1 · ✓750 ✗2 ↷2 · 12:40 geçti · ~07:10 kaldı · iPhone`
   - `1/3`, `2/3`, `iPhone 1/2` ilerleme sayılmaz; sohbete yazılmaz.
3. Geçmeyen test varsa hatayı bul ve düzelt, sonra **yalnız düşenleri** yeniden koştur (`--failed`). Tam suite baştan çalıştırılmaz. Koşu yarıda kaldıysa `--resume` ile kaldığı yerden devam edilir (bitmemiş + düşen testler). Düşenler yeşil olana kadar tekrarla.
4. Snapshot yeniden kaydı, SwiftData sıfırlama ya da istenmemiş davranış değişikliği için önce kullanıcıya sor.
