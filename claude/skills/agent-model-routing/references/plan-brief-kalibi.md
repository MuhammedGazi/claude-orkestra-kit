# Dalga planlayıcı brief kalıbı (SKILL.md §6a eki)

Brief: `/tmp/agy-tasks/<dalga>-brief.md`, ≤25 satır + aşağıdaki ÇIKTI BİÇİMİ bloğu. Çalıştırma: `AGY_CONSULT_FULL=1 "$S/agy-run.sh" consult <brief> neon-high`.

## Brief alanları
```
HEDEF: <tek cümle>
KARARLAR: <madde madde; Opus'un mimari kararları>
KAPSAM DIŞI: <dokunulmayacaklar>
KRİTİK alanlar: <ödeme/auth/migration yolları; buralara dokunan görev KRİTİK: evet>
Seviye: <Sx>
DOĞRULAMA: <build/test komutları>
SÖZLEŞME MADDELERİ: S1,S2,...   (her davranış: başlangıç, kenar durum, hata, negatif senaryo ayrı madde)
ÇIKTI BİÇİMİ: <aşağıdaki blok, aynen>
```

## ÇIKTI BİÇİMİ (brief'e aynen eklenir)
```
Önce `## ÖZET` tablosu: `Tn | tek satır | KRİTİK | DOSYALAR | bağımlılık | sözleşme maddeleri`.
Tier ya da model YAZMA (tier'ı Opus ve routing.tsv belirler).
Sonra her görev `### Tn` başlığıyla, düz `ALAN: değer` satırlarıyla şu alanların TAMAMI:
KRİTİK, DALGA, İŞ TÜRÜ, ZORLUK, BOYUT, HEDEF, BAĞLAM, KAPSAM DIŞI, REFERANS, DOSYALAR, BAĞIMLILIK, ADIMLAR, SÖZLEŞME EŞLEMESİ, KISITLAR, İZİNLİ KOMUTLAR, KABUL, DOĞRULAMA, ÇIKTI.
- Alan adı satır başında, süs ve tablo yok. DOSYALAR tek satır, virgülle ayrılmış. Yollar proje köküne göre göreli.
- İŞ TÜRÜ: crud|dto|test|ui|backend|kritik|migration|belge|review|plan|tarama|e2e|mekanik; ZORLUK: kolay|orta|zor; BOYUT: S|M|L; KRİTİK: evet|hayır.
- ADIMLAR numaralı (1. 2. ...), sınıf/metot/alan adlarıyla somut. SÖZLEŞME EŞLEMESİ: `S3→2,4; S5→3` ya da `yok`; brief'teki her sözleşme maddesi en az bir görevde eşlenir ve ADIMLAR'da karşılığı olur.
- REFERANS proje içinde gerçekten var olan dosya olmalı (uydurma yol yok). DOSYALAR'ı kesişen görevler BAĞIMLILIK'ta işaretlenir (yoksa `yok`).
- Hydrogen-low/medium'a uygun görev ≤5 dosya, ≤1 yeni kavram; KRİTİK görev Hydrogen-low/medium'a uygun sayılmaz.
- Kod yazma, dosya değiştirme, komut çalıştırma; yalnızca plan.
```

## Doğrulama
runner: `"$S/agy-run.sh" split-plan <dalga>-plan.md --brief <dalga>-brief.md`; `PLAN_GECERLI=1` değilse plan reddedilir (alan/enum/REFERANS/sözleşme eşlemesi denetlenir).
