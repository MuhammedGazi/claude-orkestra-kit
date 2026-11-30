# Orkestra seviye profilleri (agent-model-routing eki)

> Dayanak: `docs/SEVIYELENDIRME_KARARLARI.md` §4.8 ve `docs/SEVIYE_TANIMLARI.md`.
> Bu dosya SKILL.md'nin yerini tutmaz; **yalnızca seviyeye göre değişen ayarları** listeler.
> Burada yazmayan her kural (kota, zincir, görev dosyası formatı, exit kodları) tüm seviyelerde aynıdır.

## Seviye nereden okunur

Projenin `CLAUDE.md` dosyasındaki satır: `Seviye: S2 (N-Tier) · Risk: ödeme`. Satır yoksa önce `seviyelendirme` skill'i çalıştırılır; o zamana kadar **S2** varsayılır (en sık durum ve yanlış tahminin maliyeti iki yönde de düşük).

## Değişmeyenler (her seviyede)

- **Şef her seviyede Opus 5.5'tir ve yalnızca şeftir** (SKILL.md §0): plan, görev bölme, karar, kabul/ret. Kod, düzeltme, tarama, komut çalıştırma hiçbir seviyede Opus'ta değildir.
- **Küçük diff kuralı:** Diff ≤20 satır, yalnızca belge/config ve KRİTİK değilse ayrı `consult` çağrılmaz; runner raporundaki diff --stat ve doğrulama yeterlidir.
- **Hydrogen ana işçidir** (günlük ve orta işler Hydrogen, zor backend Neon; KRİTİK dışı diff incelemesi `hydrogen-high`, KRİTİK incelemesi `carbon-high`/`neon-xhigh`, danışma `carbon-medium`; SKILL.md §3). Görev dosyası her seviyede §6 formatında, REFERANS'lı ve KABUL'lüdür (uygulayıcının isabeti seviyeye değil görev tanımına bağlıdır).
- **Yazan incelemez.** Hydrogen'in (ve her uygulayıcının) diff'i başka bir model tarafından incelenir. Seviye yalnızca incelemenin **derinliğini** belirler. Hızlı yol (SKILL.md §3a) diff'leri dalga sonunda toplu incelenir.
- **KRİTİK tanımı** (§4a: ödeme, kimlik/yetki, veri kaybı riski taşıyan migration, güvenlik düzeltmesi) seviyeden bağımsızdır. Risk etiketi taşıyan proje S1 olsa bile o yol KRİTİK zinciriyle yapılır.
- Kota ritüeli (§2-§3), doğrulama kuralı ("geçmeden tamam yok"), geri alınamaz adımın kullanıcıya sorulması.

## Seviyeye göre değişenler

| Ayar | S1 Vitrin | S2 Küçük ekip | S3 Kurum içi | S4 Ürün | S5 Ölçekli |
|---|---|---|---|---|---|
| **Durum (KB4 profili)** | tahmin — PILOT | ölçülen (KB1–KB3) | tahmin — PILOT | tahmin — PILOT | tahmin — PILOT |
| **Proje dosyaları** | Proje `CLAUDE.md` (seviye + kapsam + Yapmayacaklarımız). STATE.md yalnızca iş birden fazla oturuma yayılırsa, 10 satırı geçmez | Hafif STATE.md (HEDEF, GÖREVLER, SONRAKİ ADIM) | Tam STATE.md (§8) + PROJECT.md | S3 + KARARLAR bölümü her mimari kararda güncellenir | S4 ile aynı |
| **Plan onayı** | İşin başında tek liste, sonra onaysız devir | Dalga planı tek mesajda onay | Dalga başına onay + review bulguları ayrıca (`dotnet-sablonlar` §7 A1) | S3 ile aynı | S3 + KRİTİK görevlerde görev başına onay |
| **Planlayıcı eşiği** | yok | ≥3 M görev | ≥3 görev | ≥2 görev | ≥2 görev + insan onayı |
| **Diff incelemesi** | runner raporu + KRİTİK değilse inceleme yok; dalga sonunda tek `consult hydrogen-medium` hızlı kontrol (yoğunluk: yalnız KRİTİK) | KRİTİK + UI/concurrency diff'inde inceleme, diğerinde `consult hydrogen-high`; KRİTİK'te Neon/Hydrogen yazdıysa `consult carbon-high`, değilse `consult neon-xhigh` (§3-§4) | S2 + risk tabanlı kapı "Orta" satırı; yoğunluk: her dalga `hydrogen-high` + KRİTİK `carbon-high` | + auth/dış girdi/dosya içeren diff'te güvenlik kontrol listesi; modül bazlı inceleme; yoğunluk: her dalga `neon-medium`/`carbon-medium`, KRİTİK çapraz | + her dalgada bağımsız güvenlik incelemesi; büyük PR'da `/code-review` yalnızca kullanıcı isterse; S4 + insan onayı adımları |
| **Test (uygulayıcının KABUL'ü) ve doğrulama kapısı** | `dotnet build` + mevcut testler + değişen servise 1 birim test; kapı: build | S1 + yeni uca happy-path entegrasyon testi; kapı: build + ilgili test | S2 + negatif testler (401/403/409); kapı: build + tam test | S3 + olay/versiyon (RowVersion, domain event) testi; kapı: ölçülmedi | S4 + önbellek geçersizleştirme testi; kapı: E2E (öneri) |
| **KRİTİK zinciri** | neon-xhigh → carbon-high (yalnız Neon takılınca) → hydrogen-xhigh → sonnet-dev (yedek) | S1 ile aynı | Tam §4 zinciri | Tam §4 | Tam §4 + insan onayı gereken adımlar açıkça işaretli |
| **Başlangıç tier'ı** | `hydrogen-low` / `hydrogen-medium` | routing.tsv | routing.tsv'nin bir kademe üstü | taban `hydrogen-medium` | taban `hydrogen-medium` |
| **Orkestra zarar eşiği** | tüm S/M görevlerde tek ajan | BOYUT S + ZORLUK kolay (SKILL.md §3a) | ölçülmedi | ölçülmedi | ölçülmedi |
| **Wiki / log** | Yok; README güncel tutulur | Yok | `docs/wiki` + `log.md` dalga sonunda (Opus) | S3 + modül sayfaları | S4 + mimari karar kayıtları (ADR) |
| **İkinci görüş (consult carbon-medium)** | Kullanılmaz: kararı seviye tablosu verir | Yalnızca seviye sınırındaki kararda | Mimari yol ayrımında | aynı | aynı |
| **Opus derinliği · dalga/oturum · runner** | medium · 1-2 · her agy görevi runner'la | medium · 1-2 · runner'la | medium; mimari kararda high · 1-2 · runner'la | aynı | aynı |

**KB4 profili** (KB-rapor-2026-11-21 §8): S1–S2 aktif (ölçülen yalnız S2), S3–S5 tahmin – PILOT; S1–S2 aynı akış, fark yalnız inceleme yoğunluğudur. Ölçülmemiş hücreler kural değil **öneridir**; bu tablo yeni zorunlu adım eklemez.

## Uyarı kuralları (Opus, plan ve review sırasında)

- **Seviye üstü öneri:** Görev dosyası, plan veya review bulgusu bir üst seviyenin öğesini getiriyorsa (`SEVIYE_TANIMLARI.md` tablosu) Opus devretmeden önce kullanıcıya tek satır yazar: "Bu S{n+1} işi; müşteri istedi mi?" Onay yoksa görevden çıkarılır.
- **Taban altı kestirme:** Güvenlik tabanını (HTTPS, şifre hash, gizli anahtarlar repoda değil, girdi doğrulama, yedek) veya "sonradan değiştirmesi pahalı" maddeleri delen öneri reddedilir.
- **Reçete önceliği:** Seviye atlama, şablonun `recipes/` klasöründeki reçeteyle yapılır (REFERANS dosyalı, Hydrogen'e uygun). Aynı işi sıfırdan yazdırmak yasaktır.
