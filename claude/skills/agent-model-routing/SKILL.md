---
name: agent-model-routing
description: Orkestra kuralları - Opus 5.5 yalnızca şef (plan, görev dosyası, karar; kod yazmaz); işin çoğu agy tarafında (Gemini 4 Carbon, Gemini 4 Neon, Gemini 4 Hydrogen), Claude tarafında Haiku 5.5 ayak işi, Sonnet 5.5 (high) yalnızca acil durum yedeği. Alt ajana iş devretmeden, `agy` çağırmadan, repo taramadan, review veya kota kararı vermeden önce MUTLAKA oku. "delege et", "agy", "Carbon", "Neon", "Hydrogen", "swarm", "Haiku", "Sonnet", "alt ajan", "kota", "limit", "ikinci görüş", "kritik", "devam" dendiğinde veya 5+ dosyalık iş, CRUD/DTO/test, concurrency, refactoring, bug analizi geldiğinde tetikle.
---

# Agent Model Routing (Orkestra)

**Kullanıcı kararı (2026-11-14):** Claude kotası çok hızlı bitiyordu; kodu Hydrogen yazsa bile Opus düzeltmeleri kendisi yapıyor, her devirde diff/build/test turunu kendisi dönüyor, kota kontrolünü her devirden önce tekrarlıyordu. Büyük bağlamda **Opus'un her araç çağrısı tüm bağlamı yeniden okur**; asıl maliyet buydu. Yeni düzen:

- **Ağırlık agy tarafında** (Google kotası bol): Hydrogen günlük işçi (Sonnet gibi), Neon karar ve ana işler (Opus gibi), Carbon en güçlü (Fable gibi; KRİTİK, danışma, çapraz inceleme).
- **Claude tarafında ayak işi Haiku 5.5**; Sonnet 5.5 (high) yalnızca acil durum yedeği (Gemini zinciri tükenince / Gemini DUR / agy'nin erişemediği proje dışı dosyalar). Opus alt ajan yok.
- **Opus 5.5 ana oturum = yalnızca şef.**

Seviye: projenin `CLAUDE.md` dosyasındaki `Seviye:` satırını oku ve `references/seviyeler.md` tablosunu uygula. Satır yoksa önce `seviyelendirme`; o zamana kadar S2 varsay.

Script'ler (`S=~/.claude/skills/agent-model-routing/scripts`, yol boşluk içerebilir: her zaman `"$S/..."` tırnaklı):
`quota-check.sh` (kota etiketleri) · `agy-run.sh` (run / consult / rollback / verdict / status / pending / split-plan / attach-diff / install-hooks / usage / permcheck) · `pulse.sh` · `pulse-report.sh` · `statusline.sh`.

## 0. Şefin sınırı (en önemli bölüm)

**Opus (ana oturum) YAPAR:** hedefi netleştirme, mimari karar, işi görevlere bölme, görev dosyası yazma (kalıptan türeterek) veya Neon plan taslağını onaylama/düzeltme (§6a), model/tier seçimi, kısa raporları okuyup kabul/ret, kullanıcıyla konuşma, STATE.md'yi güncelleme, commit.

**Opus YAPMAZ (kaç satır olursa olsun):**
- Kaynak kod, test, migration, config yazmak veya düzeltmek. "3 satırlık düzeltme" bile görev olur → hydrogen (normal) ya da neon (hassas yama); şartlar sağlanıyorsa **hızlı yol** (§3a: runner + hydrogen-medium, inceleme dalga sonunda toplu).
- Repo taramak, dosya okumak için Read/rg turu atmak → haiku-scout veya `consult hydrogen-low`.
- agy görevlerini kendisi çalıştırıp diff/build/test turunu kendisi dönmek → **runner** (§5). Tek görev bile olsa.
- Build/test/curl/`dotnet new`/`dotnet ef` komutlarını kendisi çalıştırmak → runner veya haiku-scout.
- Review çıktısını tam okuyup ayıklamak → incelemeci zaten "önem sırasına göre ≤15 madde" yazar; Opus yalnızca o listeye karar verir.
- Uzun belge (design doc, plan, README bölümü) yazmak → Opus kararları madde madde verir, metni `run hydrogen-medium` yazar.
- Context7, playwright-cli, `/code-review`'ı kendisi çalıştırmak.

**Opus'un kendine izin verilenler:** STATE.md, görev dosyaları (`/tmp/agy-tasks`, `.claude/tasks`), proje `CLAUDE.md` orkestra bölümü, şablon projesinde `docs/wiki/log.md` dalga kaydı (≤5 satır), `git status --short` / `git diff --stat` / `git log --oneline -5`, rollback, commit. Bunun dışında bir dosyaya bakması gerekiyorsa yalnızca hedefli satır aralığı ve yalnızca karar için.

**Bağlam disiplini:** Her dalga sonunda STATE.md güncellenir ve sonraki dalga yeni oturuma devredilir (§7 "Yeni oturuma devir"). Bir oturumda en fazla 1-2 dalga. Ana oturum effort'u medium; yalnızca mimari yol ayrımında high.

## 1. Kadro

| Kod | Model | Havuz | Görev |
|---|---|---|---|
| **Opus** | Opus 5.5 ana oturum | Claude | Yalnızca şef (§0) |
| **neon-xhigh/high/medium/low** | Gemini 4 Neon (Opus gibi: karar ve ana işler) | Google "Gemini Models" havuzu (Hydrogen/Carbon ile ortak; `agy /usage`'da ayrı satırı yok). Ağır görevde tüketim ölçülmedi | **Dalga planlayıcı (§6a, kalıcı); zor backend, KRİTİK yazımın ikinci adayı, ikinci görüş; orta işte Hydrogen'in yedeği.** Hydrogen'den zeki ama halüsinasyonu daha yüksek (~%14 vs ~%9): çıktısı çapraz incelenir. Exit 4 olursa zincirde sonraki. neon-xhigh yalnızca KRİTİK yazım ve (gerekirse) dalga planı (§6a planı varsayılan neon-high) |
| **carbon-high/medium/low** | Gemini 4 Carbon (**xhigh YOK**; en güçlü, Fable gibi; Google'ın Antigravity Orchestrator modeli) | Google "Gemini Models" havuzu (ortak; 2026-11-30 `agy /usage` çıktısında ayrı Carbon satırı yok, doğrulandı). **Bütçe freni yok** (kullanıcı kotayı bol kullanmak istiyor); yalnız ortak GEMINI_FREN uyarısı geçerli | **Seyrek kullanılır (kullanıcı kararı 2026-12-01): ikinci görüş/mimari danışma (carbon-medium), KRİTİK çapraz inceleme (consult carbon-high), yalnız Neon takıldığında yazım yedeği. İlk yazım adayı değildir.** `carbon-xhigh` istenirse betik exit 2 verir |
| **hydrogen-xhigh/high/medium/low** | Gemini 4 Hydrogen (Sonnet gibi: günlük işler) | Google "Gemini Models" (Neon/Carbon ile ortak, bol) | **Ana işçi.** CRUD, DTO, validator, unit test, Angular iskelet, tarama/harita (low/medium), mekanik değişiklik, uzun belge · KRİTİK yedeği: xhigh · zor backend: yükseltmede (xhigh yalnız `XHIGH NEDENİ:` ile) · düzeltme turları |
| **runner** | `wave-runner`: Haiku 5.5 alt ajan (low) | Claude (en ucuz) | agy görevlerini çalıştırır, diff --stat + build/test, görev başına ≤6 satır rapor (§5). Karar vermez |
| **haiku-scout** | Haiku 5.5 alt ajan (low) | Claude (ucuz) | Tarama, log/hata özeti, Context7 özeti, playwright, mekanik düzenleme, komut çalıştırma |
| **sonnet-dev** | Sonnet 5.5 alt ajan (**high**) | Claude | **Acil durum yedeği:** yalnızca tüm Gemini (agy) adayları başarısız olunca, Gemini havuzu DUR iken veya iş agy'nin erişemeyeceği proje dışı dosyalardaysa. Hiçbir zincirde sonnet-dev'den sonra başka Claude ajanı yoktur |

- **agy:sonnet / agy:opus / gpt-oss zincirlerde yoktur** (Google'ın "Claude and GPT" kovası çok düşük). Kullanıcı açıkça isterse istisna.
- **agy `/swarm` kullanılmaz** (kota ağır, ikinci şef yaratır, DOSYALAR/rollback düzenini atlar). İstisna: yalnızca kalibrasyon projesinde (OrkestraKalibrasyon) Yol C ölçümü için, `agy-run.sh swarm` üzerinden. Gerçek projelerde yasak sürer; KB4 sonucuna göre yeniden değerlendirilir.
- **Tarihçe (2026-11-30):** Argon ve Gemini 3.8 Flash Antigravity'den kalktı; `agy-run.sh` bu tier'ları exit 2 ile reddeder (argon→carbon-high, flash-high/medium→hydrogen-medium, flash-low→hydrogen-low). AA indeksi (tek kaynak): Neon 61, Carbon 60, Hydrogen 54. Antigravity'de AI Credit Overages = Never.
- **Claude havuzu tek:** Opus, sonnet-dev, haiku-scout, runner ve claude.ai sohbeti aynı limiti paylaşır. Maliyet: Opus > Sonnet > Haiku.

## 2. Kota kontrolü (seyrek)

Yalnızca şu anlarda (her devirden önce DEĞİL):
1. Oturum başında: `"$S/quota-check.sh" --session-start` (+ bir kez `"$S/agy-run.sh" permcheck`). Masaüstünde önce `mcp__ccd_session_mgmt__get_usage` → `--set-claude <5s_%> <5s_resetsAt> <7g_%> <7g_resetsAt>`.
2. Her **dalga** başında bir kez (aynı yöntem).
3. Exit 4 (kota) sonrası: `--refresh`.

Etiketler (her havuz ayrı; STALE/UNKNOWN/ERROR olan havuz en fazla NORMAL sayılır):

| Etiket | Koşul | Davranış |
|---|---|---|
| **DUR** | 5s ≥ %90 veya 7g ≥ %97 | Havuzu kullanma. Claude ise §7 duraklat |
| **KIT** | 5s ≥ %75 veya tempo > +10 | Claude KIT: sonnet-dev çağrılmaz, mümkün olan her şey agy'ye. Gemini KIT: xhigh/Carbon yalnızca KRİTİK |
| **NORMAL** | diğer | §3 zincirleri |
| **BOL** | tempo < −15 veya hafta < 24 saatte bitiyor ve 7g < %70 | Claude BOL bile olsa **Opus kod yazmaz** |
| **GEMINI_FREN** | Günlük bütçe: kullanıcının 2 Gemini hesabı dönüşümlü, hesap başı 3 gün, günde Gemini Models havuzu için ~%33 (kalan % üzerinden gün başından harcanan; Carbon/Neon/Hydrogen aynı havuz). Harcanan ≥ %28 (`GEMINI_DAILY_WARN`) → GEMINI_GUN_UYARI (fren); ≥ %33 (`GEMINI_DAILY_BUDGET`) → bütçe aşıldı uyarısı. Sert DUR yok, karar şefte. Hesap değişince `quota-check.sh --hesap <n>`; durum ~/.claude/orchestra/gemini-gun.tsv (`quota-check.sh` basar; değer okunamazsa ? ve fren devre dışı, uyarı verir) | xhigh yalnızca KRİTİK; diğer işler en fazla medium (hydrogen/neon/carbon) |

Tempo = haftalık kullanılan % − haftanın geçen %'si (yalnız bilgi). Claude 5s penceresinin son %15'i şefliğe ayrılmıştır: alt ajanlar %75'te durur.

## 3. Yönlendirme zincirleri

Soldan sağa, DUR/KIT olmayan ve son 5 saatte exit 4 vermemiş ilk aday. **Hiçbir zincirin sonunda "Opus kendisi yapar" yoktur**; zincir tükenirse görev bölünür veya §7'ye göre durulur.

Başlangıç tier'ı `~/.claude/orchestra/routing.tsv`'den (İŞ TÜRÜ × ZORLUK) seçilir; §3 zincirleri yükseltme sırasıdır. Başlangıç ucuzdan seçildiği için zincirin ilk elemanından düşük olabilir (ör. orta backend hydrogen-medium'dan başlar, neon-medium yükseltmedir). Hücre yoksa aynı iş türünün en yakın zorluğu, o da yoksa §3. `PILOT KB4` notlu hücreler n=1–3 ölçüme dayanır; gerçek projede ilk denemede kalırsa `verdict --sinif` ile kaydedilir ve pulse-report ile yeniden değerlendirilir.
**xhigh tavanı:** run'da `*-xhigh` yalnız KRİTİK ya da görevde `XHIGH NEDENİ:` ile (betik zorlar); neon-xhigh ayrıca yalnız KRİTİK yazım/plan; Carbon'da xhigh yok (`carbon-xhigh` exit 2). Tek seferlik analiz/tarama consult'unda AGY_CONSULT_FULL kullanılmaz (yalnızca §6a plan).

| İş türü | Zincir |
|---|---|
| **Hızlı yol** (§3a: KRİTİK değil, BOYUT S, kolay, net; Gemini DUR değil) | runner + hydrogen-medium; inceleme dalga sonunda toplu; ilk ret → normal yol |
| Mimari, karar, hedef | Opus (metni gerekiyorsa hydrogen-medium yazar) |
| Görev bölme + görev dosyası taslağı (dalgada ≥3 görev veya ADIMLAR için repo bilgisi gerekiyorsa) | consult neon-high → consult carbon-medium → Opus kalıptan yazar (§6a) |
| **KRİTİK** (§4) | neon-xhigh → carbon-high (yalnız Neon takılınca) → hydrogen-xhigh → sonnet-dev (yedek) |
| Zor backend: concurrency, EF transaction, algoritma, derin bug, zor refactor | neon-high → carbon-medium → carbon-high → hydrogen-xhigh (yalnız `XHIGH NEDENİ:`) → sonnet-dev (yedek) |
| Orta: çok dosyalı özellik (servis + controller + test) | hydrogen-high → neon-medium → neon-high → sonnet-dev (yedek) |
| Basit: CRUD, DTO, validator, unit test, Angular form/servis iskeleti | hydrogen-medium → hydrogen-high → sonnet-dev (yedek) |
| Çok mekanik: rename, yorum, boilerplate | hydrogen-low → haiku-scout |
| Tarama/özet/harita, "nerede kullanılıyor", log, build hatası analizi | consult hydrogen-low → consult hydrogen-medium → haiku-scout (orta: neon-low başlangıcı, PILOT KB4) |
| Canlı site/DOM içerik analizi (agy erişemiyor) | haiku-scout → sonnet-dev (yedek) |
| Hassas yama, agy çıktısını düzeltme, review bulgusunu uygulama | hydrogen-medium (düzeltme görevi) → neon-medium → sonnet-dev (yedek) |
| İkinci görüş / mimari danışma | consult carbon-medium → consult neon-high |
| Diff incelemesi (her dalga) | KRİTİK dışı: **consult hydrogen-high** (KB-AB 5/5, 2026-11-22; GEMINI_FREN'de hydrogen-medium) → consult neon-medium. KRİTİK/auth/concurrency/veri bütünlüğü/ödeme/yıkıcı migration: §4 (Neon/Hydrogen yazdıysa consult carbon-high; Carbon veya Claude yazdıysa consult neon-xhigh). 600 sn aşımı (exit 1) → yazan Hydrogen değilse consult hydrogen-medium, Hydrogen ise consult neon-medium. KB-AB tamamlandı (2026-11-22). Kalıp: `references/inceleme-kalibi.md` |
| Düzeltme turu incelemesi | consult hydrogen-medium (yazan değilse) → consult neon-medium. 600 sn aşımı (exit 1) → yazan Hydrogen değilse consult hydrogen-medium, Hydrogen ise consult neon-medium |
| Uzun belge (design doc, plan metni, README) | run hydrogen-medium (Opus'un karar maddeleriyle) |
| UI/tasarım uygulaması: Angular bileşen/sayfa tasarımı (Impeccable uygulama komutları, Stitch) | hydrogen-medium (2026-11-22 kullanıcı onayı; U2: hydrogen-low 2/2 kusurlu; inceleme zorunlu) → hydrogen-high → neon-medium → sonnet-dev (2026-11-19 testi: Hydrogen-high tasarımda Neon-medium ile aynı düzeyde ve ~2 kat hızlı) |
| Tarayıcı/E2E (playwright-cli) | hydrogen-low (§5b) → haiku-scout |
| Komut çalıştırma | build/test/curl: runner · dosya üreten komut (`dotnet new`, `dotnet ef migrations add`): haiku-scout |

**Başarısızlık analizi (kör tekrar yok):** her ret `verdict ret --sinif <sınıf>` ile kaydedilir (betik sınıfsız ret'i reddeder). Sınıfa göre:
- kod/mimari → rollback, zincirde sonraki tier (Hydrogen iki kez kaldıysa Neon, Neon da kalırsa Carbon, en son sonnet-dev). test → test mi kod mu ayrılır, ona göre.
- brief/plan/gereksinim → görev dosyası düzeltilir (ADIMLAR/KABUL + `ÖNCEKİ DENEME:` notu), aynı tier bir kez. kapsam → rollback + DOSYALAR netleştirilir.
- izin/ortam/bagimlilik → altyapı düzeltilir, tier değişmez.
- Aynı görev dosyası aynı tier'a tekrar gönderilemez (betik exit 2; `AGY_TEKRAR=1` yalnız bilinçli istisna). İkinci başarısızlıkta Opus yeniden analiz eder (iki denemenin nedeni tek satır görev dosyasına) ve tier yükseltir.
- xhigh: yalnız KRİTİK ya da `XHIGH NEDENİ:` satırıyla (betik zorlar).
- **Claude alt ajanları (sonnet-dev, haiku-scout) tek denemeden sonra yükselir** (Claude kotası kıt; agy tarafındaki "aynı tier bir kez daha" kuralı değişmez). Ajan içinde en fazla 1 düzeltme turu (ajan dosyası kuralı). Sonra: ajan bir dosyayı atladıysa, testi çalıştırmadıysa ya da görev dosyası eksikse → **aynı ajan bir kez daha**, görev dosyası düzeltilmiş olarak; bağlam tamamdı ve sonuç yine yanlışsa → aynı ajanla tekrar yok, zincirde sonraki basamak (sonnet-dev'den sonra Claude ajanı yoktur). Aynı görevde Claude tarafında toplam en fazla 2 deneme; sonra görev bölünür, kullanıcıya sorulur ya da §7 uygulanır.

### 3a. Kolay hızlı yol (PILOT KB4)
BOYUT S + ZORLUK kolay + KRİTİK hayır + İŞ TÜRÜ ∉ {ui, migration, kritik} + proje risk etiketli yollarına (ödeme/auth/migration/hassas veri) dokunmuyor + yeni kavram/mimari karar yok → planlayıcı ve görev başına inceleme yok; Opus kısa görev dosyası yazar (HEDEF, DOSYALAR, KABUL, DOĞRULAMA; REFERANS varsa), runner hydrogen-medium + build/test çalıştırır (2026-11-30 kullanıcı kararı: hydrogen-low yerine; Claude kotası harcanmaz). Stop hook (`check.sh`) güvenlik ağıdır.
**İnceleme dalga sonunda toplu** ("yazan incelemez" dalga düzeyinde korunur): dalgadaki tüm hızlı yol diff'leri tek `consult hydrogen-high` incelemesinde (GEMINI_FREN'de hydrogen-medium; §3 diff incelemesi satırı), runner üzerinden. Opus toplu kabul eder (verdict her görev için ayrı yazılır); ilk ret'te görev normal yola döner (ROTA DERSLERİ'ne satır, §7).

## 4. Kritik görevler

**Kritik:** ödeme, yetkilendirme/kimlik doğrulama, veri kaybı riski taşıyan migration veya toplu veri işlemi, karmaşık concurrency, güvenlik açığı düzeltmesi, geri alınması zor her şey. Görev dosyasının başına `KRİTİK: evet`.

1. **Zincir:** neon-xhigh → carbon-high (yalnız Neon takılınca; kullanıcı kararı 2026-12-01) → hydrogen-xhigh → sonnet-dev (yedek). Claude KIT/DUR iken sonnet-dev atlanır; zincir tükenirse görev bölünür veya §7.
2. **Çapraz inceleme zorunlu, yazan incelemez:** Neon veya Hydrogen yazdıysa → `consult carbon-high`; Carbon veya Claude ajanı yazdıysa → `consult neon-xhigh`. Düzeltme turunun incelemesi: `consult hydrogen-medium` (yazan değilse) veya `consult neon-medium`.
3. İnceleme görev dosyası `references/inceleme-kalibi.md` ile yazılır (diff `attach-diff` ile eklenir; parça ≤15 KB: aşan diff modül başına bölünür, 1.000 satırı aşan zaten bölünür; bilinçli istisna `AGY_DIFF_BUYUK=1`). KRİTİK kabulünü `--bulgu b/k/r` olmadan betik reddeder.
4. Bulgular kullanıcıya kısa özetlenir, onaylananlar **düzeltme görevi** olarak Hydrogen'e gider (Opus düzeltmez).
5. Geri alınamaz adım (migration uygulama, veri silme) yalnızca kullanıcı onayıyla; komutu runner/haiku-scout çalıştırır.
6. Hydrogen-low/medium'a kritik iş verilmez, alt parçası bile.

## 5. Yürütme döngüsü: runner

Opus agy'yi kendisi çalıştırmaz. Bir dalgadaki agy görevleri (tek görev dahil) **runner**'a verilir:

- **Çağrı:** Agent `wave-runner` (Haiku). Prompt: sıralı liste `<görev dosyası> <tier> [--worktree]`, DOĞRULAMA komutları, "hepsi geçerse devam et" ya da "her görevden sonra dur". Bağımsız consult'lar (inceleme) aynı çağrıda listelenebilir.
- **Runner yapar:** `agy-run.sh run/consult`, `git diff --stat`, DOSYALAR dışı dosya kontrolü, build/test (`| tail -n 15`), görev başına ≤6 satır rapor. Sonucu `AGY_SONUC` satırından, consult bulgularını betiğin `BULGU_SAYISI` + bulgu satırlarından AYNEN taşır (grep/özet yok; bulgu satırları ≤6 sınırına dahil değil). `BULGU_SAYISI=?` + `BICIM_DISI=1` = biçim dışı çıktı: runner "bulgu yok" demez, "biçim dışı, şefe tam çıktı yolu (`TAM_CIKTI`)" diye raporlar. Arka plan iş yalnız `agy-run.sh status <görev>` `DURUM=bitti` görülünce biter; dalga sonunda `pulse.sh wave end` verdict'siz run'ları listeler (`agy-run.sh pending`).
- **Runner yapmaz:** kabul/ret, rollback, tier değiştirme, dosya düzenleme, commit. exit ≠ 0, doğrulama hatası veya plan dışı durumda durur ve raporlar.
- **Nabız:** runner kendi `claude` satırını yazar: her `agy-run.sh` dizisinin sonunda `pulse.sh claude wave-runner <dalga> ? ? ? ? ? --not "gorev=n rapor_satir=m"` (§9); Opus yalnız runner DIŞI alt ajanlar için yazar; rapor kuralı (görev başına ≤6 satır) aynen kalır.
- **Opus raporu okur ve karar verir:** kabul → commit (proje kuralına göre) · ret → `"$S/agy-run.sh" rollback <görev>` (kuru) → `--yes` → zincirde sonraki tier ile runner'a yeniden verir. Opus diff'in kendisine yalnızca rapordaki "riskli hunk" satırları için hedefli bakar.
- Alt ajan (sonnet-dev / haiku-scout) görevlerini Opus doğrudan Agent ile çağırır (runner alt ajan açamaz). Alt ajanlar için de önce temiz ağaç; başarısızlıkta körlemesine `git reset --hard`/`git clean` yok, yalnızca görevin dosyaları `git restore --source=<base>` ile.

### 5a. agy çağrısı (runner ve Opus için başvuru)

```bash
S=~/.claude/skills/agent-model-routing/scripts
"$S/agy-run.sh" run hydrogen-xhigh /tmp/agy-tasks/T1.md
"$S/agy-run.sh" run --worktree hydrogen-medium /tmp/agy-tasks/T4.md   # paralel iş varken (aynı görev dosyasıyla paralel --worktree desteklenmez)
"$S/agy-run.sh" consult /tmp/agy-tasks/R1.md carbon-medium           # salt okuma: inceleme/danışma
"$S/agy-run.sh" rollback /tmp/agy-tasks/T1.md                     # kuru; sonra --yes
AGY_TIMEOUT=1500 "$S/agy-run.sh" run hydrogen-xhigh ...           # uzun iş
AGY_CONSULT_FULL=1 "$S/agy-run.sh" consult /tmp/agy-tasks/W1-brief.md neon-high  # §6a plan: yanıt sınırı yok
"$S/agy-run.sh" status T1                                         # son satır DURUM=calisiyor | bitti exit=<n> | yok
"$S/agy-run.sh" pending [--since YYYY-MM-DD] [--dalga d]           # verdict'siz run'lar; son satır VERDICTSIZ=<n>
"$S/agy-run.sh" split-plan W1-plan.md --brief W1-brief.md          # §6a; PLAN_GECERLI=1 şart, TIER/MODEL satırları atılır
"$S/agy-run.sh" attach-diff R1.md R1.diff                          # inceleme dosyasının SONUNA ## DIFF (>15 KB exit 2; AGY_DIFF_BUYUK=1 → 28000)
"$S/agy-run.sh" install-hooks [repo]                               # atıfsız commit kancası (şablon projesi; kullanıcı onayıyla)
```
Tier'lar: `carbon-high|medium|low` (xhigh YOK; kısayol `carbon`=carbon-high), `neon-xhigh|high|medium|low` (kısayol `neon`=neon-high), `hydrogen-xhigh|high|medium|low` (kısayol `hydrogen`=high). `argon*`/`flash*` kaldırıldı (exit 2 + yönlendirme).

| Çıkış | Anlam | Yapılacak |
|---|---|---|
| 0 | Başarılı | diff --stat → doğrulama → Opus kabul/ret |
| 1 | Hata/timeout | rollback, zincirde sonraki (timeout bir kez uzun `AGY_TIMEOUT` ile denenebilir) |
| 2 | Ön koşul (kirli ağaç, geçersiz tier) | düzelt, tekrar |
| 3 | Belirsiz (boş çıktı, worktree yaması uygulanamadı) | `git status`/diff; izin reddiyse görev dosyasına izinli komut bloğu; sınıf PERMISSION ise: `~/.claude/orchestra/permission-denials.log`a bak, izin eklemeyi kullanıcıya sor |
| 4 | Kota | aynı tier'ı TEKRARLAMA; rollback → `quota-check.sh --refresh` → sonraki |

agy kuralları (öğrenilmiş tuzaklar):
- `--dangerously-skip-permissions` YOK. İzinler dar: salt okuma + build/test; silme ve proje dışı okuma kapalı. İzin listesine ekleme kullanıcıya sorulur.
- **Göreli yol zorunlu:** Her agy görev dosyasının KISITLAR'ında "Dosya yollarını HER ZAMAN proje köküne göre GÖRELİ yaz; mutlak yol (C:/... veya /c/...) kullanma." bulunur. (2026-11-19: Hydrogen uzun mutlak yolu bozup proje dışına düştü, read_file izni reddedildi; göreli yol kuralıyla çözüldü.)
- Her agy görev dosyasında **İZİNLİ KOMUTLAR** bloğu: "Yalnızca dotnet build/test, npx ng build/test, git status/diff/grep; zincirleme (`&&`, `;`, `|`) yok, `git ls-files` yok, MCP yok. Dosya silme yok: silinecekleri ÇIKTI'da listele."
- agy görevlerinde `SKILL:` satırı yazılmaz ve görev metninde skill adı (ör. "security-review") geçmez: headless agy `~/.gemini/skills` okuyamaz, okumaya çalışıp boş döner. Kontrol listesini görev dosyasına yaz. REFERANS dosyaları proje içinde olmalı.
- consult dosyası ~30 KB'ı aşarsa rc 126: diff'i `.claude/tasks/<id>.diff` dosyasına yaz, görevde "read_file ile oku" de.
- Devirden önce temiz ağaç (script zorlar). Paralel yazma: `--worktree` (Angular'da worktree'de `npm ci` gerekir; yalnızca gerçekten paralelken). Aynı anda en fazla 3 agy görevi, 1 yazan Claude alt ajanı; DOSYALAR kesişen görevler sıraya. Devirdeki görevler STATE.md'de `[~]`.
- Windows Git Bash: betiklerde `python` yok (node/awk). `/tmp/agy-tasks` = `C:\Users\<KISA~1>\AppData\Local\Temp\agy-tasks`; alt ajanlara Windows yolunu ver.
- Consult sürerken depoya hiçbir ajan/Opus yazmaz; betik değişen dosya görürse exit 3 verir (2026-11-20). Kilit: consult ve `--worktree`'siz run kilitlidir, ikinci çağrı exit 2 (paralel açma; bekle, tekrar dene).
- Harita, plan gibi uzun çıktı beklenen consult'ta `AGY_CONSULT_FULL=1` kullanılır; yoksa yanıt 12 satıra kırpılır (2026-11-20).

### 5b. agy ile E2E (playwright-cli)
Headless agy kendi açtığı tarayıcıyı korumaz. runner/haiku-scout önce `playwright-cli -s=<ad> open http://localhost:<port>` açar; agy görevi yalnızca `playwright-cli -s=<ad> <komut>` kullanır (open/close yok, `goto` adresi tırnaksız, ekran görüntüsü `--filename=.playwright-cli/<ad>/x.png`, komutlar tek tek, şifre yalnızca proje içi seed dosyasından ve ÇIKTI'ya yazılmaz); sonda runner `close` eder. `eval/upload/state-*/cookie-*/localstorage-*` kapalı.

## 6. Görev dosyası (isabet buna bağlı)

Repo dışında: `/tmp/agy-tasks/<id>.md`. Benzer görevler kalıptan `sed` ile türetilir; Opus uzun görev dosyasını bağlamda tekrar tekrar yazmaz.

```
KRİTİK: evet|hayır
DALGA: <id>
İŞ TÜRÜ: crud|dto|test|ui|backend|kritik|migration|belge|review|plan|tarama|e2e|mekanik
ZORLUK: kolay|orta|zor
BOYUT: S|M|L
XHIGH NEDENİ: <yalnız *-xhigh run'da ve KRİTİK değilse>
HEDEF: <tek cümle>
BAĞLAM: <neden; ilgili karar 1-3 satır>
KAPSAM DIŞI: <dokunulmayacaklar>
REFERANS: <taklit edilecek proje içi dosya>
DOSYALAR: <dokunulabilecek yollar; yeni dosyaların tam yolu>
BAĞIMLILIK: <önce bitmesi gereken görev ya da yok>
ADIMLAR: 1. <sınıf/metot/alan adlarıyla somut adım> 2. ...
SÖZLEŞME EŞLEMESİ: <S3→2,4; S5→3 ya da yok>
KISITLAR: <proje kuralları, yasak paketler, public API değiştirme yok>. Dosya yollarını proje köküne göre göreli yaz, mutlak yol kullanma.
İZİNLİ KOMUTLAR: <§5a bloğu>
KABUL: <gözlemlenebilir kriterler; KRİTİK'te hata/yarış senaryoları>
DOĞRULAMA: <komutlar>
ÇIKTI: En fazla 15 satır: değişen dosyalar, doğrulama sonucu, açık riskler, silinecek dosyalar. Kod yapıştırma.
```
- HEDEF=amaç, KABUL=tamamlanma, KRİTİK=risk. DALGA/İŞ TÜRÜ/ZORLUK/BOYUT nabız içindir (`agy-run.sh` görev dosyasından okur, yoksa `?`). BOYUT: S ≤2 dosya ve ≤50 satır, M ≤5 dosya ve ≤300 satır, L üstü.
- Hydrogen-low/medium: ≤5 dosya, ≤1 yeni kavram, REFERANS şart, ADIMLAR eksiksiz.
- Hydrogen-high/xhigh, Neon, Carbon: daha geniş olabilir; HEDEF ve KABUL kesin, ADIMLAR yerine yaklaşım yeterli.
- Alt ajan görevlerinde `SKILL:` satırı yazılabilir (Claude skill'lerini okuyabilirler).
- Şablon projelerinde (`AGENTS.md` + `docs/AI_WORKFLOW.md`): `dotnet-sablonlar` §6 ekleri (REFERANS, KISITLAR, KABUL); doğrulama `dotnet build/test <Ad>.slnx`.

**Danışma:** gerçek mimari yol ayrımında sorun + seçenekler ≤20 satır → `consult carbon-medium`. Görüş bağlayıcı değil; kararı Opus verir, STATE.md KARARLAR'a tek satır.

## 6a. Dalga planlayıcı: Neon alt şef (KALICI, KB1–KB3)

Amaç: Opus'un görev bölme ve görev dosyası yazma yükünü (repo anlama turları + uzun çıktı) Neon'a devretmek. **Neon yalnızca plan yazar** (salt okuma consult): kod yazmaz, dosya değiştirmez, test çalıştırmaz, kabul/retry kararı vermez. **Tier/model önermez:** ÖZET sütunları `Tn | tek satır | KRİTİK | DOSYALAR | bağımlılık | sözleşme maddeleri`; tier daima routing.tsv + Opus'tan (split-plan TIER/MODEL satırlarını atar). `/swarm` yasağı sürer.

Ne zaman: dalgada ≥3 görev varsa veya ADIMLAR için repo bilgisi gerekiyorsa. 1-2 görevlik dalgada Opus görev dosyasını kalıptan yazar.

Akış:
1. Opus `/tmp/agy-tasks/<dalga>-brief.md` yazar (≤25 satır; alanlar ve ÇIKTI BİÇİMİ: `references/plan-brief-kalibi.md`). Brief'e `SÖZLEŞME MADDELERİ: S1,S2,...` girer (her davranış: başlangıç, kenar durum, hata, negatif senaryo ayrı madde).
2. runner: `AGY_CONSULT_FULL=1 "$S/agy-run.sh" consult /tmp/agy-tasks/<dalga>-brief.md neon-high` (exit 4/1 → carbon-medium; o da olmazsa Opus kalıptan yazar). Bulgu süzme YOK: `TAM_CIKTI` dosyası `<dalga>-plan.md` olarak kopyalanır; runner raporunda yalnızca görev sayısı + dosya yolu + ÖZET tablosu.
3. runner `agy-run.sh split-plan <plan> --brief <brief>` çalıştırır; `PLAN_GECERLI=1` değilse plan reddedilir (bir kez tekrar, ikinci ret → Opus kalıptan yazar).
4. Opus yalnızca ÖZET tablosunu okur; KRİTİK ve şüpheli görevlerin gövdesine hedefli bakar, düzeltmeyi doğrudan plan dosyasında yapar. Tier/zincir kararı Opus'undur (routing.tsv; planın önerisi ne olursa olsun).
5. Onay → runner `<dalga>-Tn.md` dosyalarını §5 döngüsüyle yürütür. Ret (plan baştan yanlış): brief'e tek satır düzeltme, bir kez tekrar; ikinci ret → Opus kalıptan.

Ölçüm: her planlayıcılı dalga sonunda STATE.md'ye tek satır `PLANLAYICI: <dalga> | görev n | Opus düzeltmesi k | ilk denemede kalan m | Claude 5s Δ%`.

## 7. STATE.md, duraklatma, devam

`.claude/orchestra/STATE.md` (`.git/info/exclude` içinde; ağırlığı seviyeye göre, `references/seviyeler.md`). Opus her dalga sonunda günceller:
```
# STATE — <proje> — <tarih saat>
HEDEF: ...
KARARLAR: <karar, tek satır gerekçe>
ROTA DERSLERİ (en fazla 10 satır, sıkıştırılmaz):
- <görev deseni> → <ilk tier> kaldı (<bağlam|yetenek|görev belirsiz>) → <işe yarayan tier>
  (örnek: EF transaction içeren servis → hydrogen-high kaldı (yetenek) → neon-high)
GÖREVLER:
- [x] <id> <özet> (tier, exit, tur n, inceleme: <model> b/k/r, commit)
  (b=bulgu, k=kabul edilen, r=reddedilen; bilinmeyen alan ? yazılır, alan atlanmaz.)
- [~] T2 <özet> (hydrogen-xhigh, devirde) görev: /tmp/agy-tasks/T2.md
- [ ] T3 <özet> → önerilen: hydrogen-medium
SONRAKİ ADIM: <tek cümle>
KOTA: Claude 5s %.. / 7g %.. | Gemini .. (saat)
```
`/tmp` silinebilir: devirdeki görevi STATE.md'de kısaca özetle. STATE.md 80 satırı aşarsa tamamlanan dalgalar tek satıra sıkıştırılır (her oturum bunu baştan okur); bu sıkıştırma ROTA DERSLERİ'ni **kapsamaz**.

**ROTA DERSLERİ:** Her rollback, tier yükseltmesi ya da hızlı yoldan normal zincire düşüşte Opus dalga sonunda tek satır ekler; desen zaten kayıtlıysa mevcut satırı günceller. Dalga planlanırken, tier seçmeden önce okunur: desen eşleşirse doğrudan işe yarayan tier'dan başlanır (routing.tsv ve §3'ten önce gelir). 10 satırı aşınca en eski ya da en genel satırlar birleştirilir.

**Claude DUR (5s ≥ %90 veya 7g ≥ %97):** yeni devir yok; süren agy işini bekle; commit veya rollback; STATE.md; kullanıcıya "Duruyorum. Claude kotası HH:MM'de yenileniyor. Devam için yeni oturumda `devam` yaz." (saat kullanıcının diliminde).
**Tüm agy havuzları DUR:** sonnet-dev (acil yedek) + haiku-scout ile devam, kullanıcıya bir satır.
**Yeni oturuma devir (kullanıcı kararı 2026-11-23):** Masaüstü uygulamasında (`mcp__ccd_session__start_session` varsa) kullanıcıya "yeni oturum açıp `devam` yaz" DENMEZ. Dalga sonunda STATE.md güncellenir, kullanıcıya tek soru sorulur ("Sonraki dalgaya yeni oturumda mı başlayalım?", butonlar: Yeni oturumda / Burada devam). Kullanıcı onaylarsa şef oturumu kendisi açar: `initiation: user_asked`, `context: fresh`, `use_worktree: false`; prompt `devam <dalga>` + "önce STATE.md'yi oku, agent-model-routing'i oku, kotayı o an ölç" + bitti ölçütü; background'a STATE.md'de olmayan kararlar ve kısıtlar (≥80 karakter). Yeni oturum aynı klasörü paylaştığı için devreden oturumda ağaca yazan iş kalmaz. **Açtıktan hemen sonra `mcp__ccd_session_mgmt__detach_session` ile bağı kopar** (yoksa yeni oturumun her turu eski, büyük bağlamlı oturumu uyandırır ve Claude kotası boşa gider; 2026-11-23 dersi); kullanıcıya yeni oturumun linkini ver ve eski oturumun arşivlenebileceğini söyle. Claude DUR'da da aynı yol izlenir, ama yeni oturum ancak kota yenilendikten sonra açılır; o zamana kadar eski mesaj ("HH:MM'de yenileniyor") kullanılır. CLI'da (araç yoksa) eski öneri geçerli.
**Devam:** STATE.md → quota-check → `git status` + `git log --oneline -3` → SONRAKİ ADIM.

Doğrulama geçmeden iş "tamam" sayılmaz; çalıştırılamadıysa "DOĞRULANAMADI". Sessizce iş atlama yok.

**Doğrulama kapısı:** Stop hook (`scripts/check.sh`, `~/.claude/settings.json` Stop) commitlenmemiş değişiklik varken projenin `.claude/orchestra/verify.sh` dosyasını çalıştırır: yalnızca `~/.claude/orchestra/verify-onay.tsv`'de yolu + SHA-256'sı onaylı verify.sh çalışır (`check.sh --onayla`); onaysız/değişmiş dosya atlanır ve uyarı verilir. check.sh izin listesine eklenmez. Kırmızıyken iş tamam sayılmaz (hook durmayı bir kez engeller; Opus düzeltmez: üst basamağa görev, rollback ya da STATE.md'ye DOĞRULANAMADI/BEKLİYOR). `verify.sh` yoksa hook devre dışıdır. Düşük risk: build + hedefli test + diff --stat. Orta: build + ilgili test paketi + bağımsız model incelemesi (§3). KRİTİK: build + tam test + §4 çapraz inceleme + insan onayı gereken adımlar işaretli.
**Build + test PASS tek başına kabul değildir.** Kabul: build, ilgili test, DOSYALAR dışı değişiklik yok/gerekçeli, sözleşme eşlemesi karşılandı (KABUL), inceleme (orta ve üstü; KRİTİK'te çapraz) bulguları karara bağlandı, `AGY_SONUC` exit gerçek, verdict yazıldı.

## 8. Skill, plugin, MCP dağılımı

Temel kural: **token yiyen araç, onu en ucuza çalıştırabilecek ajana.** Bu skill'in kuralları Superpowers'tan önceliklidir.

| Araç | Kimde |
|---|---|
| Superpowers `brainstorming`, `writing-plans` | Opus, yalnızca yeni büyük özellikte; çıktı = karar maddeleri, metni hydrogen-medium yazar. Küçük işte atlanır |
| Superpowers `subagent-driven-development`, `dispatching-parallel-agents`, `executing-plans`, `requesting-code-review` | **KULLANILMAZ** (kota bilmeden Claude alt ajanı açar) |
| Superpowers `systematic-debugging` / `test-driven-development` | Hydrogen-xhigh / Hydrogen-medium görevine kontrol listesi olarak yazılır |
| `/code-review` (5 paralel Sonnet) | Yalnızca kullanıcı isterse. Normal inceleme §3 |
| `security-review` | Kontrol listesi inceleme görev dosyasına yazılır (agy'ye skill adıyla değil) |
| Context7, playwright-cli | haiku-scout veya agy uygulayıcı; Opus yalnızca ≤15 satır özet okur |
| Impeccable `shape`, `init`, `document` | Opus karar verir; dosya metnini hydrogen-medium yazar |
| Impeccable uygulama komutları, Stitch | hydrogen-medium → hydrogen-high |
| `dotnet-sablonlar` | Opus (hafif) |
| ECC `dotnet-patterns`, `angular-developer` | Uygulayıcı; şablon projelerinde `dotnet-patterns` yüklenmez |
| hookify | Yalnızca kullanıcı isteyince |

Claude tarafına yeni skill kurulunca `"$S/sync-gemini-skills.sh"`.

## 9. Orkestra nabzı

- **Ne kaydedilir:** her agy çağrısı (`agy-run.sh`: süre, exit, dosya/satır, token `girdi/çıktı/düşünme` JSON modundan, havuz önce/sonra %, DALGA/İŞ TÜRÜ/ZORLUK/BOYUT görev dosyasından, seviye proje `CLAUDE.md`'den), Claude alt ajan çağrıları, kota anları ve dalga başı/sonu → `~/.claude/orchestra/pulse.tsv` (şema: `pulse.sh` başlığı; bilinmeyen `?`). `usage-log.tsv` geriye uyum için sürer.
- **Opus'un görevi:** (1) kabul/ret anında `"$S/agy-run.sh" verdict <görev> kabul|ret|duzeltme [--tur n] [--bulgu b/k/r] [--yol ..] [--tier ..] [--sinif ..] [--kacak n] [--dogrulandi ".."]` (ret için `--sinif` şart; yol yazılmazsa `yol=orkestra`; yol/sinif/kacak/dogrulandi verdict `not` içinde key=value, `--tier` verdict satırının tier sütununda, `xhigh_neden` agy satırının `not`'unda; sonradan bulunan hata `--kacak n` ile ilgili göreve eklenir); (2) runner DIŞI her alt ajan (sonnet-dev, haiku-scout) bildiriminde (runner kendi satırını yazar, çift kayıt yok) `"$S/pulse.sh" claude <ajan> <görev> <token> <sure_ms> [is_turu zorluk boyut]` (usage'dan; bilinmeyen `?`); (3) dalga başında/sonunda `get_usage` ile `"$S/pulse.sh" wave start|end <dalga> <5s%> <7g%> <opus_ctx_token> [gemini7g_kalan%]`.
- **Ne zaman bakılır:** dalga sonunda DEĞİL; kural önerisi vermeden önce, haftalık ya da kullanıcı isteyince: `"$S/pulse-report.sh" --since YYYY-MM-DD [--proje ad] [--seviye Sx] [--kisa] --out ~/.claude/orchestra-analiz/nabiz-<tarih>.md`. Rapor Bölüm 8 = yönlendirme önerileri; yalnızca öneri yazar, `routing.tsv` kullanıcı onayıyla değişir. Bölüm 10–12: yol bazında kabul, inceleme isabeti, yükseltme ve başarısızlık dağılımı (`--yol <ad>` süzgeci).
- **Okuma notları:** havuz Δ yalnızca sıralı çağrılarda anlamlıdır (Neon/Carbon/Hydrogen aynı havuz); token kaynağı `agy --output-format json` (`AGY_JSON=0` kapatır); `quota` satırında `c5/c7` = Claude kullanılan %, `g5/g7` = agy kalan % (`argon7`/`argon_oturum` alanları şema için duruyor, hep `?`). Eski kayıtlar `pulse-report.sh --import-usage-log` ile bir kez aktarıldı (not=import). Deneme satırları `not=test` ile işaretlenir, rapor süzer.
- **Başlangıç tier'ı:** `routing.tsv` (`seviye is_turu zorluk baslangic_tier yukseltme_zinciri not`; `*` = tüm seviyeler, proje seviyesine özel satır önceliklidir).
- **swarm (deneysel):** `"$S/agy-run.sh" swarm --worktree <neon|carbon> <brief>` yalnızca kalibrasyon projesinde (§1); temiz ağaç + `--worktree` zorunlu, varsayılan zaman aşımı 5400 sn, `agy` satırı `cmd=swarm`.
