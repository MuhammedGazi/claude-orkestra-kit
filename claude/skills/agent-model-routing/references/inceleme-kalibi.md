# İnceleme görev dosyası kalıbı (agent-model-routing eki)

Kullanım: SKILL.md §3 "Diff incelemesi" ve §4 çapraz inceleme. `agy-run.sh consult <görev.md> <tier>` ile çalışır.
`İŞ TÜRÜ: review` ise betik satır başında `KONTROL LİSTESİ:` ve `BAĞLAM:` ister; yoksa exit 2.
İnceleme modeli: `routing.tsv` review satırları (KRİTİK dışı `hydrogen-high`; KRİTİK'te yazan incelemez: Neon/Hydrogen yazdıysa `carbon-high`, Carbon/Claude yazdıysa `neon-xhigh`, SKILL.md §4).
A/B (KB-AB, 2026-11-22 tamamlandı; Flash tier'ı 2026-11-30'da kalktı, `ab-flash`/`ab-hydrogen` yol etiketleri eski kayıtlar için durur). Review consult varsayılan 600 sn (aşım exit 1).

## Kalıp (§6 alanları; diff sona `attach-diff` ile eklenir)
```
KRİTİK: evet|hayır
DALGA: <id>
İŞ TÜRÜ: review
ZORLUK: kolay|orta|zor
BOYUT: S|M|L
HEDEF: <incelenen görevin HEDEF'i, tek cümle>
BAĞLAM: <aşağıdaki paket>
KAPSAM DIŞI: <incelenmeyecekler; stil, biçim, görev dışı dosyalar>
KONTROL LİSTESİ: <ilgili listeler aşağıdan, görevin diline çevrilmiş>
İZİNLİ KOMUTLAR: HİÇBİRİ (MCP yok, komut yok; yalnızca bu dosyayı ve read_file ile belirtilen diff'i oku)
KABUL: <incelemenin tamamlanma ölçütü: tüm kontrol listesi maddeleri bulgu ya da BULGU YOK ile kapanır>
ÇIKTI: Yalnızca bulgu satırları (biçim aşağıda).
```
Bul, düzeltme yazma; en fazla 15 bulgu, önem sırasına göre.

## BAĞLAM paketi (olmadan inceleme başlamaz; 12/12 yanlış alarm dersi, KB2 T5)
- Görevin HEDEF ve KABUL metni; sözleşme dosyasının yolu.
- PROJECT.md "ORTAK DAVRANIŞLAR" bölümünden kopya: global exception handler, BaseEntity/Id, auth/rol kuralları, ortak konvansiyonlar.
- İlgili servis ve test dosyalarının yolları; test sonuçları (build/test çıktısının son satırları).
- Kapsam dışı değişiklik listesi (runner'ın `git diff --stat` ile bulduğu, DOSYALAR dışı dosyalar).

## KONTROL LİSTESİ
- **Uygulama:** IDOR/rol kontrolü, girdi doğrulama, veri erişimi (N+1, izinsiz sorgu), hata sızıntısı, config/gizli anahtar, concurrency/çift istek.
- **Migration:** drop/rename, nullable, index/FK, `Down`, veri kaybı.
- **Test:** davranışı gerçekten doğruluyor mu (boş assert, mock'un kendini test etmesi, negatif senaryo eksik).
- **UI:** yükleniyor/boş/hata durumları, istek yarışı (eski yanıtın yenisini ezmesi), erişilebilirlik.

## Önem tanımı
- **kritik:** veri kaybı, yetki aşımı, güvenlik açığı; birleştirmeyi engeller.
- **yüksek:** yanlış davranış, yarış durumu, sözleşme ihlali.
- **orta:** eksik kenar durum, test boşluğu, hatalı hata kodu.
- **düşük:** küçük tutarsızlık (stil yazılmaz).

## Bulgu biçimi (`agy-run.sh` REPLY_FORMAT ile birebir; betik BULGU_SAYISI'nı buradan sayar)
`R<n> [kritik|yüksek|orta|düşük] dosya:satır | sorun | nasıl oluşur | etki | sözleşme maddesi ya da - | doğrulama yolu | güven: kesin|şüphe`
Her bulgu TEK satır; bulgu yoksa tek satır `BULGU YOK`. BAĞLAM'daki ortak davranışı okumadan hata ilan etme; emin değilsen `güven: şüphe`.

## Diff ekleme (runner)
```bash
git diff <base>..HEAD -- . ':(exclude)*.Designer.cs' ':(exclude)*ModelSnapshot.cs' ':(exclude)package-lock.json' \
  ':(exclude,glob)**/bin/**' ':(exclude,glob)**/obj/**' ':(exclude,glob)**/dist/**' > /tmp/agy-tasks/R1.diff
"$S/agy-run.sh" attach-diff /tmp/agy-tasks/R1.md /tmp/agy-tasks/R1.diff   # sona "## DIFF"; >15360 bayt (15 KB) exit 2
```
`>>` ya da elle birleştirme yok (başlık/içerik silinir). Parça ≤15 KB (≈1.000 satır kuralının yerine): aşan diff modül başına bölünür (her modül ayrı inceleme dosyası); bilinçli istisna `AGY_DIFF_BUYUK=1` (sınır 28000).
Dışlananlar: `*.Designer.cs`, `*ModelSnapshot.cs`, `package-lock.json`, `bin/ obj/ dist/`. Migration ve testler dışlanmaz.
