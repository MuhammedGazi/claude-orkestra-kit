#!/usr/bin/env bash
# test-agy-run.sh: agy-run.sh için betik testleri (gerçek agy ÇAĞIRMAZ, gerçek nabza YAZMAZ).
# Geçici dizinde git repo + sahte AGY_BIN (FAKE_RC / FAKE_TEXT / FAKE_OUT / FAKE_ERR / FAKE_EMPTY / FAKE_SLEEP ile yönetilir) + geçici ORCH_STATE_DIR.
# Test başında/sonunda gerçek ~/.claude/orchestra altında pulse.tsv, usage-log.tsv, permission-denials.log, attempts.tsv, agy.lock ve runs/ (dosya listesi) karşılaştırılır.
# Yollar (görev, durum, plan, kanca, repo) bilerek boşluk ve "ç" içerir.
# Çıktı: her senaryo için PASS/FAIL satırı; sonda `TOPLAM pass=n fail=m`; fail>0 ise exit 1.
# Kullanım: bash scripts/tests/test-agy-run.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
AGY_RUN="$HERE/../agy-run.sh"
REAL_STATE="$HOME/.claude/orchestra"
real_sha() {
  local f
  for f in pulse.tsv usage-log.tsv permission-denials.log attempts.tsv; do
    if [ -f "$REAL_STATE/$f" ]; then sha256sum "$REAL_STATE/$f"; else echo "yok $f"; fi
  done
  if [ -e "$REAL_STATE/agy.lock" ]; then echo "var agy.lock"; else echo "yok agy.lock"; fi
  if [ -d "$REAL_STATE/runs" ]; then (cd "$REAL_STATE/runs" && find . -type f | sort | sha256sum); else echo "yok runs"; fi
}
SHA_BEFORE="$(real_sha)"

pass=0; fail=0
check() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then echo "PASS: $name"; pass=$((pass+1)); else echo "FAIL: $name"; fail=$((fail+1)); fi; }
has() { printf '%s' "$1" | grep -qF -- "$2"; }
hasnt() { ! printf '%s' "$1" | grep -qF -- "$2"; }
eq() { [ "$1" = "$2" ]; }

T="$(mktemp -d)" || { echo "mktemp başarısız"; exit 1; }
AT_EXISTED=0; [ -d /tmp/agy-tasks ] && AT_EXISTED=1
AT_SUB="/tmp/agy-tasks/test-guard-$$"; AT_EVIL="/tmp/agy-tasks-evil-$$"
BGPIDS=()
cleanup() { local p; for p in ${BGPIDS[@]+"${BGPIDS[@]}"}; do kill "$p" 2>/dev/null; done; chmod -R u+w "$T" 2>/dev/null; rm -rf "$T" "$AT_SUB" "$AT_EVIL"; [ "$AT_EXISTED" -eq 1 ] || rmdir /tmp/agy-tasks 2>/dev/null; }
trap 'exit 130' INT; trap 'exit 143' TERM; trap cleanup EXIT

REPO="$T/proje ç"; TASKS="$REPO/.claude/tasks/görev dosyaları ç"; STATE="$T/durum ç"
mkdir -p "$REPO" "$TASKS" "$STATE"
git -C "$REPO" init -q 2>/dev/null
echo "readme" > "$REPO/README.md"
git -C "$REPO" add README.md
git -C "$REPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m init

FAKE="$T/fake-agy.sh"
cat > "$FAKE" <<'EOF'
#!/usr/bin/env bash
# sahte agy: tüm argümanları yok sayar
[ -z "${FAKE_SLEEP:-}" ] || sleep "$FAKE_SLEEP"
if [ -n "${FAKE_OUT:-}" ] && [ -f "$FAKE_OUT" ]; then cat "$FAKE_OUT"
elif [ "${FAKE_EMPTY:-}" = "1" ]; then :
else printf '%s\n' "${FAKE_TEXT:-tamam}"; fi
[ -z "${FAKE_ERR:-}" ] || echo "$FAKE_ERR" >&2
exit "${FAKE_RC:-0}"
EOF
chmod +x "$FAKE"

unset PULSE_FILE AGY_TEKRAR AGY_XHIGH_NEDEN AGY_CONSULT_FULL FAKE_SLEEP
export ORCH_STATE_DIR="$STATE" AGY_BIN="$FAKE" AGY_POOL=0 AGY_JSON=0 AGY_TIMEOUT=60
PULSE="$STATE/pulse.tsv"

fake() { export FAKE_RC="${1:-0}"; export FAKE_TEXT="${2:-tamam}"; unset FAKE_OUT FAKE_ERR FAKE_EMPTY; }
fakeout() { export FAKE_OUT="$1" FAKE_RC="${2:-0}"; unset FAKE_ERR FAKE_EMPTY; }
# ar: repoda agy-run.sh çalıştır; OUT=stdout, ERR=stderr, RC=exit kodu
ar() { OUT="$(cd "$REPO" && bash "$AGY_RUN" "$@" 2>"$T/err.txt")"; RC=$?; ERR="$(cat "$T/err.txt")"; LAST="$(printf '%s\n' "$OUT" | tail -n 1)"; }
# mk <ad> <içerik>: her görev dosyasına benzersiz içerik (aynı sha'lı kopyalar kör tekrar testlerini karıştırmasın)
mk() { printf '%s\nUNIQ: %s %s%s\n' "$2" "$1" "$RANDOM" "$RANDOM" > "$TASKS/$1"; }
BASE='KRİTİK: hayır
DALGA: TD   İŞ TÜRÜ: mekanik   ZORLUK: kolay   BOYUT: S
HEDEF: deneme'
latest_rc() { ls -t "$STATE/runs/$1"/*.rc 2>/dev/null | head -n 1; }
nolock() { [ ! -e "$STATE/agy.lock" ]; }
wait_running() { local i; for i in $(seq 1 100); do ls "$STATE/runs/$1"/*.running >/dev/null 2>&1 && return 0; sleep 0.05; done; return 1; }   # üst sınır ~5 sn
wait_lock() { local i; for i in $(seq 1 100); do [ -s "$STATE/agy.lock/info" ] && return 0; sleep 0.2; done; return 1; }
note_of() { awk -F'\t' -v k="$1" -v g="$2" '$2==k && $6==g{print $25}' "$PULSE" | tail -n 1; }   # note_of agy|verdict <görev.md>
# 25 sütunlu elle nabız satırı: ts kaynak dalga gorev tier cmd exit not (proje: "proje ç")
mkrow() { printf '%s\t%s\t%s\t?\t%s\t%s\t?\t%s\t%s\t?\t?\t?\t1\t%s\t-\t-\t-\t-\t?\t?\t?\t?\t?\t?\t%s\n' "$1" "$2" "proje ç" "$3" "$4" "$5" "$6" "$7" "$8"; }

echo "== agy-run.sh testleri ($T)"

# (a) run exit 0 → .rc=0 ve AGY_SONUC exit=0 (son satır); eski yollar kopya olarak durur; exit≠0 de .rc yazar; çıkış sonrası kilit serbest
mk a.md "$BASE"; fake 0 "gorev tamam"
ar run hydrogen-low "$TASKS/a.md"
check "a1 run exit 0" eq "$RC" 0
check "a2 son satır AGY_SONUC exit=0" has "$LAST" "AGY_SONUC exit=0 sinif=- sure="
check "a3 .rc dosyası 0" eq "$(cat "$(latest_rc a)" 2>/dev/null | tr -d '[:space:]')" 0
check "a4 .running silinmiş" eq "$(ls "$STATE/runs/a"/*.running 2>/dev/null | wc -l | tr -d '[:space:]')" 0
check "a5 eski yol a.md.out.txt duruyor" test -s "$TASKS/a.md.out.txt"
check "a6 arşiv out.txt AGY_SONUC'ta" test -s "${LAST##*out=}"
mk a2.md "$BASE"; fake 1 "kısmi"
ar run hydrogen-low "$TASKS/a2.md"
check "a7 run rc=1 → süreç exit kodu 1" eq "$RC" 1
check "a7b AGY_SONUC exit=1" has "$LAST" "AGY_SONUC exit=1 "
check "a7c exit 1 sonrası kilit serbest" nolock
check "a8 .rc dosyası 1" eq "$(cat "$(latest_rc a2)" 2>/dev/null | tr -d '[:space:]')" 1
fake 1 "x"; export FAKE_ERR="RESOURCE_EXHAUSTED quota"
mk a3.md "$BASE"; ar run hydrogen-low "$TASKS/a3.md"
check "a9 kota → süreç exit kodu 4" eq "$RC" 4
check "a9b kota → AGY_SONUC exit=4" has "$LAST" "AGY_SONUC exit=4 "
check "a9c kota → .rc dosyası 4" eq "$(cat "$(latest_rc a3)" 2>/dev/null | tr -d '[:space:]')" 4
check "a9d exit 4 sonrası kilit serbest" nolock
fake 0; export FAKE_EMPTY=1
mk a4.md "$BASE"; ar run hydrogen-low "$TASKS/a4.md"
check "a10 boş çıktı → exit 3, sinif=EMPTY_NO_DIFF" has "$LAST" "AGY_SONUC exit=3 sinif=EMPTY_NO_DIFF"
check "a11 AGY_SONUC exit süreç çıkış koduyla aynı" eq "$RC" 3
check "a12 exit 3 sonrası kilit serbest" nolock

# (b) iki ardışık consult ayrı arşiv dosyası; ilki ezilmez
mk b.md "$BASE"
fake 0 "birinci yanit"; ar consult "$TASKS/b.md" hydrogen-low
check "b1 ilk consult exit 0" eq "$RC" 0
fake 0 "ikinci yanit"; ar consult "$TASKS/b.md" hydrogen-low
check "b2 ikinci consult exit 0" eq "$RC" 0
check "b3 iki ayrı out.txt arşivi" eq "$(ls "$STATE/runs/b"/*.out.txt 2>/dev/null | wc -l | tr -d '[:space:]')" 2
check "b4 ilk arşiv ezilmedi: 'birinci' tam 1, 'ikinci' tam 1 dosyada" eq "$(grep -l birinci "$STATE/runs/b"/*.out.txt | wc -l | tr -d '[:space:]')$(grep -l ikinci "$STATE/runs/b"/*.out.txt | wc -l | tr -d '[:space:]')" 11
check "b4b 'birinci' ve 'ikinci' farklı dosyalarda" test "$(grep -l birinci "$STATE/runs/b"/*.out.txt)" != "$(grep -l ikinci "$STATE/runs/b"/*.out.txt)"
check "b5 iki ayrı .rc" eq "$(ls "$STATE/runs/b"/*.rc 2>/dev/null | wc -l | tr -d '[:space:]')" 2

# (c) kilit
mk c.md "$BASE"; fake 0 "ok"
sleep 300 & LIVE=$!; BGPIDS+=("$LIVE")
mkdir -p "$STATE/agy.lock"; echo "$LIVE consult $(date +%s)" > "$STATE/agy.lock/info"
ar consult "$TASKS/c.md" hydrogen-low
check "c1 canlı pid kilidi → exit 2" eq "$RC" 2
check "c2 mesaj: başka agy çağrısı sürüyor" has "$ERR" "başka agy çağrısı sürüyor: consult ($LIVE)"
check "c3 kilit bozulmadı" test -d "$STATE/agy.lock"
check "c4 reddedilen çağrıda da AGY_SONUC son satır" has "$LAST" "AGY_SONUC exit=2 "
kill "$LIVE" 2>/dev/null
sleep 1 & DP=$!; wait "$DP" 2>/dev/null   # kesin ölü pid
echo "$DP consult $(date +%s)" > "$STATE/agy.lock/info"
ar consult "$TASKS/c.md" hydrogen-low
check "c5 ölü pid'li TAZE kilit yaşa bakılmadan temizlenir (exit 0)" eq "$RC" 0
check "c5b temizleme notu stderr'de" has "$ERR" "kilit temizlendi"
check "c5c çağrı sonunda kilit serbest" nolock
mkdir -p "$STATE/agy.lock"; : > "$STATE/agy.lock/info"
ar consult "$TASKS/c.md" hydrogen-low
check "c5d pid okunamayan taze kilit → exit 2 (yaş kuralı)" eq "$RC" 2
check "c5e pid'siz taze kilit bozulmadı" test -d "$STATE/agy.lock"
touch -d '2020-01-01 00:00:00' "$STATE/agy.lock"
ar consult "$TASKS/c.md" hydrogen-low
check "c6 pid'siz ve eski kilit temizlenir (exit 0)" eq "$RC" 0
check "c7 temizleme notu stderr'de" has "$ERR" "kilit temizlendi"
check "c8 kilit çağrı sonunda serbest" nolock
mkdir -p "$STATE/agy.lock"; echo "$DP consult 1000" > "$STATE/agy.lock/info"
ar consult "$TASKS/c.md" hydrogen-low
check "c6b ölü+eski kilit temizlenir, çağrı geçer" eq "$RC" 0
rm -rf "$STATE/agy.lock"; echo x > "$STATE/agy.lock"
ar consult "$TASKS/c.md" hydrogen-low
check "c9 agy.lock dosyaysa (mkdir olmaz, okunamaz) → exit 2, sonsuz döngü yok" eq "$RC" 2
check "c9b mesaj: kilit oluşturulamadı" has "$ERR" "kilit oluşturulamadı"
rm -f "$STATE/agy.lock"
# gerçek arka plan tutucu: consult, run kilide takılır; --worktree muaf; tutucu bitince kilit serbest
mk c2.md "$BASE"; mk c3.md "$BASE"; mk c4.md "$BASE"; fake 0 "ok"
( cd "$REPO" && FAKE_SLEEP=7 exec bash "$AGY_RUN" consult "$TASKS/c2.md" hydrogen-low >"$T/bg.out" 2>&1 ) & BG=$!; BGPIDS+=("$BG")
check "c10 arka plan tutucu kilidi aldı" wait_lock
ar consult "$TASKS/c3.md" hydrogen-low
check "c11 tutucu varken consult → exit 2 (pid'li mesaj)" eq "$RC$(has "$ERR" 'başka agy çağrısı sürüyor: consult (' && echo ok)" 2ok
ar run hydrogen-low "$TASKS/c3.md"
check "c12 tutucu varken --worktree'siz run → exit 2" eq "$RC" 2
ar run --worktree hydrogen-low "$TASKS/c4.md"
check "c13 --worktree run kilitten muaf (exit 0)" eq "$RC" 0
check "c13b muaf run tutucunun kilidine dokunmadı" test -d "$STATE/agy.lock"
wait "$BG" 2>/dev/null
check "c14 tutucu bitince kilit serbest" nolock
# kirli ağaçta run: kilit alındıktan sonra exit 2 → kilit yine serbest
echo x > "$REPO/kirli.txt"; mk c5.md "$BASE"
ar run hydrogen-low "$TASKS/c5.md"
check "c15 kirli ağaç → exit 2" eq "$RC" 2
check "c15b mesaj: çalışma ağacı kirli" has "$ERR" "kirli"
check "c15c exit 2 sonrası kilit serbest" nolock
rm -f "$REPO/kirli.txt"
# TERM sinyali: trap on_exit exit 143, kilit serbest, .rc=143, son satır AGY_SONUC
mk c6.md "$BASE"
( cd "$REPO" && FAKE_SLEEP=3 exec bash "$AGY_RUN" consult "$TASKS/c6.md" hydrogen-low >"$T/sig.out" 2>&1 ) & SG=$!; BGPIDS+=("$SG")
wait_lock; wait_running c6   # run oturum/.running işaretçisini başlatmadan TERM gönderilirse .rc yazılamaz (yarış)
kill -TERM "$SG" 2>/dev/null; wait "$SG" 2>/dev/null; SRC=$?
check "c16 TERM → süreç exit 143" eq "$SRC" 143
check "c16b TERM sonrası kilit serbest" nolock
check "c16c TERM sonrası .rc=143" eq "$(cat "$(latest_rc c6)" 2>/dev/null | tr -d '[:space:]')" 143
check "c16d TERM sonrası son satır AGY_SONUC exit=143" has "$(tail -n 1 "$T/sig.out")" "AGY_SONUC exit=143 "
check "c17 on_exit başında INT/TERM/HUP yok sayılır" has "$(sed -n '/^on_exit() {/,/^}/p' "$AGY_RUN" | head -n 3)" "trap '' INT TERM HUP"
# atomik ölü kilit temizliği: iki eşzamanlı çağrı, tam biri kilidi alır
mkdir -p "$STATE/agy.lock"; echo "$DP consult $(date +%s)" > "$STATE/agy.lock/info"
mk c7.md "$BASE"; fake 0 "ok"; RP=()
for n in 1 2; do ( cd "$REPO" && FAKE_SLEEP=6 bash "$AGY_RUN" consult "$TASKS/c7.md" hydrogen-low >/dev/null 2>&1; echo $? > "$T/race$n.rc" ) & RP+=("$!"); BGPIDS+=("$!"); done
wait "${RP[@]}" 2>/dev/null
R1C="$(cat "$T/race1.rc" 2>/dev/null)"; R2C="$(cat "$T/race2.rc" 2>/dev/null)"
check "c18 ölü kilit yarışında tam bir çağrı alır (0+2)" eq "$(( ${R1C:-99} + ${R2C:-99} ))$(printf '%s\n%s\n' "${R1C:-99}" "${R2C:-99}" | sort | tr '\n' ' ')" "20 2 "
check "c18b yarış sonrası kilit serbest" nolock

# (d) consult bulgu ayıklama
mk d.md "$BASE"
{ echo 'R1 [kritik] A.cs:10 | IDOR | id istemciden gelir | veri sızar | S2 | rg id | güven: kesin'
  echo 'R2 [yüksek] B.cs:5 | null | x | y | - | z | güven: şüphe'
  echo '  R3 [düşük] C.cs:1 | ad | x | y | - | z | güven: kesin'
  for i in $(seq 1 120); do echo "dolgu satırı $i ................................................"; done; } > "$T/d1.txt"
fakeout "$T/d1.txt"; ar consult "$TASKS/d.md" hydrogen-low
check "d1 yeni biçim: BULGU_SAYISI=3" has "$OUT" "BULGU_SAYISI=3"
check "d2 3 bulgu satırının hepsi konsolda" eq "$(printf '%s\n' "$OUT" | grep -c -E '^[[:space:]]*R[0-9] \[')" 3
check "d3 dolgu konsola basılmadı" hasnt "$OUT" "dolgu satırı 50"
check "d4 TAM_CIKTI yolu var ve dosya dolu" test -s "$(printf '%s\n' "$OUT" | sed -n 's/^TAM_CIKTI=//p' | tail -n 1)"
check "d5 tam çıktı dosyada (5KB+ baştan kırpılmadı)" has "$(cat "${LAST##*out=}")" "dolgu satırı 120"
printf '%s\n' '[yüksek] A.cs:3 - sorun bir' '[orta] B.cs:9 - sorun iki' > "$T/d2.txt"
fakeout "$T/d2.txt"; ar consult "$TASKS/d.md" hydrogen-low
check "d6 eski biçim sayılır: BULGU_SAYISI=2" has "$OUT" "BULGU_SAYISI=2"
fake 0 "BULGU YOK"; ar consult "$TASKS/d.md" hydrogen-low
check "d7 BULGU YOK → 0" has "$OUT" "BULGU_SAYISI=0"
check "d8 BULGU YOK → BICIM_DISI yok" hasnt "$OUT" "BICIM_DISI"
fake 0 "Genel olarak her şey iyi görünüyor."; ar consult "$TASKS/d.md" hydrogen-low
check "d9 biçim dışı → BICIM_DISI=1" has "$OUT" "BICIM_DISI=1"
check "d10 biçim dışı → BULGU_SAYISI=? (0 değil) ve metin gösterilir" eq "$(has "$OUT" 'BULGU_SAYISI=?' && hasnt "$OUT" 'BULGU_SAYISI=0' && has "$OUT" 'her şey iyi' && echo ok)" ok
for i in $(seq 1 100); do echo "satir $i serbest metin"; done > "$T/d4.txt"
fakeout "$T/d4.txt"; ar consult "$TASKS/d.md" hydrogen-low
check "d13 biçim dışı: ilk 80 satır gösterilir (80 var, 81 yok)" eq "$(has "$OUT" 'satir 80 serbest' && hasnt "$OUT" 'satir 81 serbest' && echo ok)" ok
{ echo 'R1 [yüksek] A.cs:1 | gerçek | x | y | - | z | güven: kesin'
  printf '%s\n' '```' 'R9 [kritik] sahte örnek' '[düşük] sahte iki' '```'
  echo '- R2 [orta] B.cs:2 | madde işaretli | x | y | - | z | güven: kesin'
  echo '**R3 [düşük] C.cs:3 | kalın | x | y | - | z | güven: kesin**'
  echo '> R4 [orta] D.cs:4 | alıntı | x | y | - | z | güven: şüphe'; } > "$T/d5.txt"
fakeout "$T/d5.txt"; ar consult "$TASKS/d.md" hydrogen-low
check "d14 kod çiti içi sayılmaz; -, ** ve > öneki kabul: BULGU_SAYISI=4" has "$OUT" "BULGU_SAYISI=4"
check "d14b çit içi sahte satırlar konsolda yok" hasnt "$OUT" "sahte"
fake 0 '**BULGU YOK**'; ar consult "$TASKS/d.md" hydrogen-low
check "d15 **BULGU YOK** → 0, BICIM_DISI yok" eq "$(has "$OUT" 'BULGU_SAYISI=0' && hasnt "$OUT" 'BICIM_DISI' && echo ok)" ok
fake 0 'BULGU YOK.'; ar consult "$TASKS/d.md" hydrogen-low
check "d15b 'BULGU YOK.' → 0" has "$OUT" "BULGU_SAYISI=0"
printf '%s\n' 'Not: incelendi.' 'BULGU YOK' > "$T/d6.txt"
fakeout "$T/d6.txt"; ar consult "$TASKS/d.md" hydrogen-low
check "d15c yanında bilgi satırı olsa da BULGU YOK → 0" eq "$(has "$OUT" 'BULGU_SAYISI=0' && hasnt "$OUT" 'BICIM_DISI' && echo ok)" ok
printf '%s\n' '## ÖZET' '| T1 | x |' '### T1 Başlık' 'gövde' '# Sonuç' 'dışarıda' > "$T/d3.txt"
fakeout "$T/d3.txt"; AGY_CONSULT_FULL=1 ar consult "$TASKS/d.md" hydrogen-low
check "d11 FULL: SATIR=6" has "$OUT" "SATIR=6"
check "d12 FULL: ## ÖZET içeriği ve ### alt başlığı dahil, # üst başlıkta biter" eq "$(has "$OUT" '| T1 | x |' && has "$OUT" 'gövde' && hasnt "$OUT" 'dışarıda' && echo ok)" ok
printf '%s\n' '# ÖZET' 'içerik' '## Alt' 'alt içerik' '# Diğer' 'dışarıda' > "$T/d7.txt"
fakeout "$T/d7.txt"; AGY_CONSULT_FULL=1 ar consult "$TASKS/d.md" hydrogen-low
check "d16 FULL: tek # ÖZET başlığı yakalanır, alt başlık dahil, # Diğer'de biter" eq "$(has "$OUT" 'alt içerik' && hasnt "$OUT" 'dışarıda' && hasnt "$OUT" 'OZET_YOK' && echo ok)" ok
printf '%s\n' '### ÖZET' 'a' '#### alt' 'b' '## Üst' 'dışarıda' > "$T/d8.txt"
fakeout "$T/d8.txt"; AGY_CONSULT_FULL=1 ar consult "$TASKS/d.md" hydrogen-low
check "d17 FULL: ### ÖZET: #### alt dahil, ## üst başlıkta biter" eq "$(has "$OUT" '#### alt' && hasnt "$OUT" 'dışarıda' && echo ok)" ok
printf '%s\n' '## ÖZET' '```' '## çit içi başlık' '```' 'devam' '## Bitti' 'dışarıda' > "$T/d9.txt"
fakeout "$T/d9.txt"; AGY_CONSULT_FULL=1 ar consult "$TASKS/d.md" hydrogen-low
check "d18 FULL: kod çiti içindeki başlık bölümü bitirmez" eq "$(has "$OUT" 'çit içi başlık' && has "$OUT" 'devam' && hasnt "$OUT" 'dışarıda' && echo ok)" ok
fake 0 "özet yok"; AGY_CONSULT_FULL=1 ar consult "$TASKS/d.md" hydrogen-low
check "d19 FULL: ÖZET yoksa OZET_YOK=1" has "$OUT" "OZET_YOK=1"

# (e) inceleme ön kontrolü
printf '%s\n' 'DALGA: TE   İŞ TÜRÜ: review   ZORLUK: orta   BOYUT: S' 'HEDEF: incele' > "$TASKS/e1.md"
fake 0 "BULGU YOK"; ar consult "$TASKS/e1.md" carbon-high
check "e1 review + KONTROL LİSTESİ/BAĞLAM yok → exit 2" eq "$RC" 2
check "e2 mesaj" has "$ERR" "KONTROL LİSTESİ/BAĞLAM yok"
printf '%s\n' 'DALGA: TE   İŞ TÜRÜ: review   ZORLUK: orta   BOYUT: S' 'BAĞLAM: ortak davranış' 'KONTROL LİSTESİ: idor' > "$TASKS/e2.md"
ar consult "$TASKS/e2.md" carbon-high
check "e3 review + ikisi de var → exit 0" eq "$RC" 0
printf '%s\n' 'DALGA: TE   İŞ TÜRÜ: review   ZORLUK: orta   BOYUT: S' 'BAĞLAM: yalnız bağlam' > "$TASKS/e5.md"
ar consult "$TASKS/e5.md" carbon-high
check "e5 review + yalnız BAĞLAM var (KONTROL LİSTESİ yok) → exit 2" eq "$RC" 2
printf '%s\n' 'DALGA: TE   İŞ TÜRÜ: review   ZORLUK: orta   BOYUT: S' 'KONTROL LİSTESİ: yalnız liste' > "$TASKS/e6.md"
ar consult "$TASKS/e6.md" carbon-high
check "e6 review + yalnız KONTROL LİSTESİ var (BAĞLAM yok) → exit 2" eq "$RC" 2
mk e3.md "$BASE"; ar consult "$TASKS/e3.md" carbon-high
check "e4 review olmayan consult etkilenmez (başlıksız bile exit 0)" eq "$RC" 0

# (f) attach-diff
FTASKS="$REPO/.claude/tasks/görev ç"
mkdir -p "$FTASKS" "$T/fark ç"
printf '%s\n' 'KONTROL LİSTESİ: x' 'BAĞLAM: y' 'HEDEF: z' > "$FTASKS/f.md"
printf '%s\n' 'diff --git a/x b/x' '+yeni satır' > "$T/fark ç/f.diff"
OLD_SZ="$(wc -c < "$FTASKS/f.md" | tr -d '[:space:]')"; OLD_SHA="$(sha256sum < "$FTASKS/f.md" | cut -d' ' -f1)"
cp "$FTASKS/f.md" "$FTASKS/fro.md"
ar attach-diff "$FTASKS/f.md" "$T/fark ç/f.diff"
check "f1 attach-diff exit 0" eq "$RC" 0
check "f2 başlık/ilk bayt dizisi korunur" eq "$(head -c "$OLD_SZ" "$FTASKS/f.md" | sha256sum | cut -d' ' -f1)" "$OLD_SHA"
check "f3 ## DIFF + diff eklendi" eq "$(grep -c -E '^## DIFF$|^\+yeni satır$' "$FTASKS/f.md")" 2
check "f4 KONTROL LİSTESİ/BAĞLAM hâlâ var" eq "$(grep -c -E '^KONTROL LİSTESİ:|^BAĞLAM:' "$FTASKS/f.md")" 2
head -c 30000 /dev/zero | tr '\0' 'a' > "$T/fark ç/big.diff"
SHA2="$(sha256sum < "$FTASKS/f.md" | cut -d' ' -f1)"
ar attach-diff "$FTASKS/f.md" "$T/fark ç/big.diff"
check "f5 büyük diff → exit 2" eq "$RC" 2
check "f6 büyük diffte dosya değişmedi" eq "$(sha256sum < "$FTASKS/f.md" | cut -d' ' -f1)" "$SHA2"
chmod a-w "$FTASKS/fro.md"; ROSHA="$(sha256sum < "$FTASKS/fro.md" | cut -d' ' -f1)"
ar attach-diff "$FTASKS/fro.md" "$T/fark ç/f.diff"
check "f7 yazılamayan görev dosyasına ekleme başarısız → exit 1" eq "$RC" 1
check "f7b hata mesajı: eklenemedi" has "$ERR" "eklenemedi"
check "f7c salt-okunur dosya değişmedi" eq "$(sha256sum < "$FTASKS/fro.md" | cut -d' ' -f1)" "$ROSHA"
chmod u+w "$FTASKS/fro.md"
# f8-f13: attach-diff varsayılan 15 KB (15360) sınırı; AGY_DIFF_BUYUK=1 → 28000
printf '%s\n' 'KONTROL LİSTESİ: x' 'BAĞLAM: y' 'HEDEF: z' > "$FTASKS/f15a.md"; cp "$FTASKS/f15a.md" "$FTASKS/f15b.md"; cp "$FTASKS/f15a.md" "$FTASKS/f15c.md"; cp "$FTASKS/f15a.md" "$FTASKS/f15d.md"
F15_OLD="$(wc -c < "$FTASKS/f15a.md" | tr -d '[:space:]')"; F15_N=$(( 15360 - F15_OLD - 9 ))   # 9 = "\n## DIFF\n"
head -c "$F15_N" /dev/zero | tr '\0' 'a' > "$T/fark ç/s15ok.diff"; head -c $(( F15_N + 1 )) /dev/zero | tr '\0' 'a' > "$T/fark ç/s15big.diff"
ar attach-diff "$FTASKS/f15a.md" "$T/fark ç/s15ok.diff"
check "f8 attach-diff tam 15360 bayt → exit 0" eq "$RC" 0
check "f8b sonuç dosya 15360 bayt" eq "$(wc -c < "$FTASKS/f15a.md" | tr -d '[:space:]')" 15360
ar attach-diff "$FTASKS/f15b.md" "$T/fark ç/s15big.diff"
check "f9 attach-diff 15361 bayt → exit 2" eq "$RC" 2
check "f9b mesaj 15360 sınırı + modül başına böl" has "$ERR" "> 15360"
check "f9c mesaj AGY_DIFF_BUYUK istisnası" has "$ERR" "AGY_DIFF_BUYUK"
head -c 20000 /dev/zero | tr '\0' 'a' > "$T/fark ç/s20k.diff"
AGY_DIFF_BUYUK=1 ar attach-diff "$FTASKS/f15c.md" "$T/fark ç/s20k.diff"
check "f10 AGY_DIFF_BUYUK=1 ile 20000 baytlık diff → exit 0" eq "$RC" 0
AGY_DIFF_BUYUK=1 ar attach-diff "$FTASKS/f15d.md" "$T/fark ç/big.diff"
check "f11 AGY_DIFF_BUYUK=1 ile 30000 baytlık diff yine → exit 2" eq "$RC" 2

# f12-f14: review consult varsayılan 600 sn (FAKE_RC=124 → "ZAMAN AŞIMI (<n>s)" mesajı; gerçek bekleme yok)
printf '%s\n' 'DALGA: TE   İŞ TÜRÜ: review   ZORLUK: orta   BOYUT: S' 'BAĞLAM: ortak davranış' 'KONTROL LİSTESİ: idor' > "$TASKS/f12.md"
printf '%s\n' 'DALGA: TE   İŞ TÜRÜ: mekanik   ZORLUK: kolay   BOYUT: S' 'HEDEF: deneme' > "$TASKS/f13.md"
unset AGY_TIMEOUT; fake 124 "zaman"
ar consult "$TASKS/f12.md" carbon-high
check "f12 review consult, AGY_TIMEOUT yok → 600 sn" has "$OUT" "ZAMAN AŞIMI (600s)"
check "f12b review consult zaman aşımı exit 1" eq "$RC" 1
ar consult "$TASKS/f13.md" carbon-high
check "f13 review olmayan consult varsayılanı 900 sn (değişmedi)" has "$OUT" "ZAMAN AŞIMI (900s)"
export AGY_TIMEOUT=77
ar consult "$TASKS/f12.md" carbon-high
check "f14 review consult açık AGY_TIMEOUT'a saygı duyar" has "$OUT" "ZAMAN AŞIMI (77s)"
export AGY_TIMEOUT=60; fake 0 "tamam"

# f15: verdict --yol ab-flash / ab-hydrogen kabul edilir
mk f16.md "$BASE"; fake 0 "ok"; ar run hydrogen-low "$TASKS/f16.md"
ar verdict "$TASKS/f16.md" kabul --yol ab-flash
check "f15 verdict --yol ab-flash kabul" eq "$RC" 0
ar verdict "$TASKS/f16.md" kabul --yol ab-hydrogen
check "f15b verdict --yol ab-hydrogen kabul" eq "$RC" 0

# (g) xhigh tavanı
mk g1.md "$BASE"; fake 0 "ok"
ar run hydrogen-xhigh "$TASKS/g1.md"
check "g1 xhigh nedensiz → exit 2" eq "$RC" 2
check "g2 mesaj XHIGH NEDENİ" has "$ERR" "XHIGH NEDENİ"
printf '%s\n' 'KRİTİK: evet' 'DALGA: TG   İŞ TÜRÜ: kritik   ZORLUK: zor   BOYUT: M' > "$TASKS/g2.md"
ar run hydrogen-xhigh "$TASKS/g2.md"
check "g3 KRİTİK: evet ile xhigh geçer" eq "$RC" 0
check "g4 pulse not'ta xhigh_neden=kritik" has "$(awk -F'\t' '$2=="agy" && $8=="hydrogen-xhigh"{print $25}' "$PULSE" | tail -n 1)" "xhigh_neden=kritik"
printf '%s\n' "$BASE" 'XHIGH NEDENİ: veri bütünlüğü; geri dönüşsüz' > "$TASKS/g3.md"
ar run hydrogen-xhigh "$TASKS/g3.md"
check "g5 XHIGH NEDENİ satırı ile geçer" eq "$RC" 0
check "g6 neden pulse'a (; → ,) yazılır" has "$(awk -F'\t' '$2=="agy" && $6=="g3.md"{print $25}' "$PULSE" | tail -n 1)" "xhigh_neden=veri bütünlüğü, geri dönüşsüz"
mk g4.md "$BASE"; AGY_XHIGH_NEDEN="elle verildi" ar run hydrogen-xhigh "$TASKS/g4.md"
check "g7 AGY_XHIGH_NEDEN ile geçer" eq "$RC" 0
ar consult "$TASKS/g1.md" neon-xhigh
check "g8 consult xhigh'tan muaf" eq "$RC" 0
mk g5.md "$BASE"; AGY_XHIGH_NEDEN="   " ar run hydrogen-xhigh "$TASKS/g5.md"
check "g9 yalnız boşluktan ibaret AGY_XHIGH_NEDEN geçersiz → exit 2" eq "$RC" 2
mk g6.md "$BASE"; AGY_XHIGH_NEDEN=$'iki\nsatır\tneden' ar run hydrogen-xhigh "$TASKS/g6.md"
check "g10 çok satırlı AGY_XHIGH_NEDEN geçer (exit 0)" eq "$RC" 0
check "g10b not tek satır: xhigh_neden=iki satır neden" has "$(note_of agy g6.md)" "xhigh_neden=iki satır neden"
check "g10c pulse.tsv tüm satırlar 25 sütun" eq "$(awk -F'\t' 'NF!=25' "$PULSE" | wc -l | tr -d '[:space:]')" 0
NED="$(printf 'ğüşiöçĞÜŞİÖÇ%.0s' 1 2 3 4 5 6 7)"   # 77 karakter
EXP="$(node -e 'process.stdout.write([...process.argv[1]].slice(0,60).join(""))' "$NED")"
mk g7.md "$BASE"; AGY_XHIGH_NEDEN="$NED" ar run hydrogen-xhigh "$TASKS/g7.md"
GOT="$(note_of agy g7.md)"; GOT="${GOT#xhigh_neden=}"
check "g11 uzun Türkçe neden 60 KARAKTERE kısaltılır (bayt ortasında kesilmez)" eq "$GOT" "$EXP"
check "g11b kısaltılmış neden geçerli UTF-8" eq "$(printf '%s' "$GOT" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1; echo $?)" 0

# (h) kör tekrar koruması
mk h.md "$BASE"; fake 1 "hata"
ar run hydrogen-low "$TASKS/h.md"
check "h1 ilk deneme exit 1" eq "$RC" 1
ar run hydrogen-low "$TASKS/h.md"
check "h2 aynı sha+tier tekrar → exit 2" eq "$RC" 2
check "h3 mesaj: başarısız oldu" has "$ERR" "başarısız oldu"
ar run hydrogen-medium "$TASKS/h.md"
check "h4 tier değişince engellenmez (gerçek çağrı: exit 1)" eq "$RC" 1
echo "ÖNCEKİ DENEME: hydrogen-low hata verdi" >> "$TASKS/h.md"; fake 0 "düzeldi"
ar run hydrogen-low "$TASKS/h.md"
check "h5 görev dosyası değişince geçer" eq "$RC" 0
mk h2.md "$BASE"; fake 1 "hata"; ar run hydrogen-low "$TASKS/h2.md"; ar run hydrogen-low "$TASKS/h2.md"
check "h6 (ön koşul) h2 engellendi" eq "$RC" 2
AGY_TEKRAR=1 ar run hydrogen-low "$TASKS/h2.md"
check "h7 AGY_TEKRAR=1 ile geçer (exit 1: gerçek çağrı yapıldı)" eq "$RC" 1
check "h8 AGY_TEKRAR=1 pulse not'ta tekrar=1" has "$(awk -F'\t' '$2=="agy" && $6=="h2.md"{print $25}' "$PULSE" | tail -n 1)" "tekrar=1"
mk h3.md "$BASE"; fake 1 "x"; export FAKE_ERR="RESOURCE_EXHAUSTED quota"
ar run hydrogen-low "$TASKS/h3.md"; check "h9 kota: ilk deneme exit 4" eq "$RC" 4
ar run hydrogen-low "$TASKS/h3.md"; check "h9b exit 4 sonrası aynı sha+tier engellenmez (tekrar exit 4)" eq "$RC" 4
mk h5.md "$BASE"; fake 0; export FAKE_EMPTY=1
ar run hydrogen-low "$TASKS/h5.md"; check "h10 belirsiz: ilk deneme exit 3" eq "$RC" 3
ar run hydrogen-low "$TASKS/h5.md"; check "h10b exit 3 sonrası aynı sha+tier engellenmez (tekrar exit 3)" eq "$RC" 3
check "h10c exit 3/4 attempts.tsv'ye kaydedilir (h3: 4,4; h5: 3,3)" eq "$(awk -F'\t' '($2 ~ /h3\.md$/ || $2 ~ /h5\.md$/) && ($6=="3" || $6=="4")' "$STATE/attempts.tsv" | wc -l | tr -d '[:space:]')" 4
mk h4.md "$BASE"; fake 1 "hata"
ar run hydrogen-low "$TASKS/h4.md"; check "h11 ilk deneme exit 1" eq "$RC" 1
ar run hydrogen-low ".claude/tasks/görev dosyaları ç/h4.md"
check "h11b göreli yol ile tekrar → kanonik eşleşme, exit 2 'başarısız oldu'" eq "$RC$(has "$ERR" 'başarısız oldu' && echo ok)" 2ok
ar run hydrogen-low "$TASKS/./h4.md"
check "h11c ./ ile yazılmış yol → exit 2 'başarısız oldu'" eq "$RC$(has "$ERR" 'başarısız oldu' && echo ok)" 2ok
if command -v cygpath >/dev/null 2>&1; then
  WP="$(cygpath -w "$TASKS/h4.md")"
  ar run hydrogen-low "$WP"
  check "h11d ters eğik çizgili Windows yolu → exit 2 'başarısız oldu'" eq "$RC$(has "$ERR" 'başarısız oldu' && echo ok)" 2ok
fi
cp "$TASKS/h4.md" "$TASKS/h4-kopya.md"
ar run hydrogen-low "$TASKS/h4-kopya.md"
check "h12 yeniden adlandırılmış aynı içerikli kopya yol eşlemesiyle engellenmez (gerçek çağrı: exit 1)" eq "$RC" 1

# (i) verdict
ar verdict "$TASKS/a.md" bogus
check "i1 geçersiz sonuç → exit 2" eq "$RC" 2
ar verdict "$TASKS/a.md" ret --tur 1
check "i2 ret + --sinif yok → exit 2" eq "$RC" 2
ar verdict "$TASKS/a.md" kabul --tur x
check "i3 --tur sayı değil → exit 2" eq "$RC" 2
ar verdict "$TASKS/a.md" kabul --bulgu 1-2-3
check "i4 --bulgu biçimi → exit 2" eq "$RC" 2
ar verdict "$TASKS/a.md" kabul --yol yanlis
check "i5 --yol geçersiz → exit 2" eq "$RC" 2
ar verdict "$TASKS/g2.md" kabul --tur 1
check "i6 KRİTİK kabul --bulgu yok → exit 2" eq "$RC" 2
check "i7 mesaj KRİTİK kabul inceleme olmadan olmaz" has "$ERR" "KRİTİK kabul inceleme olmadan olmaz"
ar verdict "$TASKS/g2.md" kabul --tur 1 --bulgu 1/0/0
check "i8 KRİTİK kabul --bulgu ile geçer" eq "$RC" 0
ar verdict "$TASKS/h2.md" kabul --tur 1
check "i9 son agy exit≠0 → kabul --dogrulandi ister (exit 2)" eq "$RC" 2
ar verdict "$TASKS/h2.md" kabul --tur 1 --dogrulandi "build+test elle çalıştırıldı"
check "i10 --dogrulandi ile geçer" eq "$RC" 0
check "i11 not'ta dogrulandi=" has "$(awk -F'\t' '$2=="verdict" && $6=="h2.md"{print $25}' "$PULSE" | tail -n 1)" "dogrulandi=build+test elle çalıştırıldı"
ar verdict "$TASKS/a.md" kabul --tur 1 --bulgu 2/1/1 --not "x" --yol inceleme --tier hydrogen-high --kacak 1
check "i12 geçerli verdict exit 0" eq "$RC" 0
VROW="$(awk -F'\t' '$2=="verdict" && $6=="a.md"' "$PULSE" | tail -n 1)"
check "i13 --tier model/tier sütunlarını ezer" eq "$(printf '%s' "$VROW" | awk -F'\t' '{print $8 " " $7}')" "hydrogen-high gemini-4-hydrogen-high"
check "i14 not: yol=inceleme;kacak=1 ve kullanıcı notu" eq "$(printf '%s' "$VROW" | awk -F'\t' '{print $25}')" "x;yol=inceleme;kacak=1"
ar verdict "$TASKS/a.md" duzeltme --tur 1 --not "yol=merdiven;ek"
check "i15 not'ta yol= varsa o kullanılır (eklenmez)" eq "$(awk -F'\t' '$2=="verdict" && $6=="a.md"{print $25}' "$PULSE" | tail -n 1)" "yol=merdiven;ek"
ar verdict "$TASKS/a.md" kabul
check "i16 yol yoksa verdict exit 0" eq "$RC" 0
check "i16b yol yoksa yol=orkestra stderr notu" has "$ERR" "yol=orkestra"
check "i17 not'ta yol=orkestra" has "$(awk -F'\t' '$2=="verdict" && $6=="a.md"{print $25}' "$PULSE" | tail -n 1)" "yol=orkestra"
mk r.md "$BASE"; fake 0 "ok"; ar run hydrogen-low "$TASKS/r.md"
check "i18a (ön koşul) r.md ilk run exit 0" eq "$RC" 0
ar verdict "$TASKS/r.md" ret --sinif kod --tur 1
check "i18 ret --sinif kod geçer" eq "$RC" 0
check "i19 not'ta sinif=kod" has "$(awk -F'\t' '$2=="verdict" && $6=="r.md"{print $25}' "$PULSE" | tail -n 1)" "sinif=kod"
ar run hydrogen-low "$TASKS/r.md"
check "i20 ret sonrası aynı sha+tier run → exit 2 (kör tekrar)" eq "$RC$(has "$ERR" 'başarısız oldu' && echo ok)" 2ok
ar verdict "$TASKS/r.md" ret --sinif "?" --tur 2
check "i21 --sinif ? kabul edilir" eq "$RC" 0
ar verdict "$TASKS/a.md" kabul --tur 1 --yol hizli
check "i22 --yol hizli kabul edilir" eq "$RC" 0
check "i22b not'ta yol=hizli" eq "$(note_of verdict a.md)" "yol=hizli"
ar verdict "$TASKS/a.md" kabul --tur 1 --not "x;yol=merdiven;y" --yol hizli
check "i23 açık --yol not içindeki yol=<..>'u ezer (ikisi birden yazılmaz)" eq "$(note_of verdict a.md)" "x;y;yol=hizli"
ar verdict "$TASKS/a.md" kabul --tur 1 --not ""
check "i24 boş --not başa ';' koymaz" eq "$(note_of verdict a.md)" "yol=orkestra"
ar verdict "$TASKS/a.md" kabul --tur 1 --not $'a\tb\nc;d' --dogrulandi $'x\ty;z'
check "i25 --not/--dogrulandi içinde tab/newline/';': exit 0" eq "$RC" 0
check "i25b not tab/LF boşluğa çevrilir, ';' korunur, dogrulandi ';'→','" eq "$(note_of verdict a.md)" "a b c;d;yol=orkestra;dogrulandi=x y,z"
check "i25c pulse.tsv tüm satırlar 25 sütun (TSV kaçış)" eq "$(awk -F'\t' 'NF!=25' "$PULSE" | wc -l | tr -d '[:space:]')" 0
ar verdict "$TASKS/a.md" ret --sinif $'kod\tx' --tur 1
check "i25d --sinif içinde tab → enum dışı exit 2" eq "$RC" 2
# kanonik yol eşlemesi: aynı ada sahip farklı dizindeki iki görev (izinli kök altında)
mkdir -p "$TASKS/projA" "$TASKS/projB"
printf '%s\n' 'KRİTİK: evet' 'HEDEF: A içeriği' > "$TASKS/projA/T1.md"; printf '%s\n' 'KRİTİK: hayır' 'HEDEF: B içeriği' > "$TASKS/projB/T1.md"
fake 1 "hata"; ar run hydrogen-low "$TASKS/projA/T1.md"
ar verdict "$TASKS/projB/T1.md" ret --sinif kod --tur 1
ALAST="$(tail -n 1 "$STATE/attempts.tsv")"
check "i26 ret kaydı verdict'e verilen dosyanın yolu (projB)" has "$(printf '%s' "$ALAST" | cut -f2)" "projB/T1.md"
check "i26b ret kaydı projB'nin güncel sha'sı" eq "$(printf '%s' "$ALAST" | cut -f3)" "$(sha256sum < "$TASKS/projB/T1.md" | cut -d' ' -f1)"
check "i26c ret kaydı cmd=verdict sonuc=ret" eq "$(printf '%s' "$ALAST" | cut -f5,6 | tr '\t' ' ')" "verdict ret"
ar verdict T1.md ret --sinif kod --tur 2
check "i27 yalnız ad verilirse attempts.tsv'deki son kayıttan çözülür (exit 0)" eq "$RC" 0
check "i27b ad ile verilen ret kaydı yine tam yolla yazılır" has "$(tail -n 1 "$STATE/attempts.tsv" | cut -f2)" "projB/T1.md"
# yalnız ad + attempts.tsv'de ters bölülü (Windows) yol: awk adı doğru ayıklar (canon_file başarısız dalı; gawk 5.4'te eski regex "unterminated regexp" idi)
mk w1.md "$BASE"; WBS="$(cd "$TASKS" && pwd -W | tr '/' '\\')\\w1.md"
printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(date +%s)" "$WBS" "$(sha256sum < "$TASKS/w1.md" | cut -d' ' -f1)" hydrogen-low run 1 >> "$STATE/attempts.tsv"
ar verdict w1.md ret --sinif kod --tur 1
check "i27c ters bölülü attempts yolu: awk hatasız (exit 0), ret kaydı aynı yolla yazıldı" eq "$RC$(has "$ERR" 'awk' && echo awkhata)$(tail -n 1 "$STATE/attempts.tsv" | cut -f2,5,6 | tr '\t' ' ')" "0$WBS verdict ret"
# ret sonrası görev düzeltilirse düzeltilmiş dosya kör tekrar sayılmaz (attempts'e RUN anındaki sha yazılır, güncel sha değil)
mk r3.md "$BASE"; fake 1 "x"; ar run hydrogen-low "$TASKS/r3.md"
printf 'DÜZELTME: yeni adım\n' >> "$TASKS/r3.md"
ar verdict "$TASKS/r3.md" ret --sinif kod --tur 1
ar run hydrogen-low "$TASKS/r3.md"
check "i27d run → dosyayı düzelt → verdict ret → aynı tier run ENGELLENMEZ (gerçek çağrı: exit 1, kör tekrar mesajı yok)" eq "$RC$(has "$ERR" 'başarısız oldu' && echo engel)" 1
mk r3b.md "$BASE"; fake 1 "x"; ar run hydrogen-low "$TASKS/r3b.md"
ar verdict "$TASKS/r3b.md" ret --sinif kod --tur 1
ar run hydrogen-low "$TASKS/r3b.md"
check "i27e kontrol: dosya değişmediyse ret sonrası aynı tier run engellenir (exit 2)" eq "$RC$(has "$ERR" 'başarısız oldu' && echo engel)" 2engel
# --yol verilince not'tan yol= silinir; kalan boşluk kırpılır
mk r5.md "$BASE"; fake 0 "ok"; ar run hydrogen-low "$TASKS/r5.md"
ar verdict "$TASKS/r5.md" kabul --tur 1 --yol hizli --not "bar  yol=merdiven"
check "i27f --yol ile not'taki yol= silinir, baştaki/sondaki boşluk kalmaz" eq "$(note_of verdict r5.md)" "bar;yol=hizli"
# ölü kilit temizliğinde araya giren yeni kilit geri mv ile İÇ İÇE taşınmaz (stale kopya silinir)
check "c19 acquire_lock stale kopyayı yeni kilidin içine geri taşımaz" eq "$(grep -c 'mv "\$stale" "\$LOCK_DIR"' "$AGY_RUN")" 0
# "son agy satırı": run|swarm öncelikli, test işaretsiz; yoksa consult
mk v1.md "$BASE"; fake 1 "hata"; ar run hydrogen-low "$TASKS/v1.md"
fake 0 "BULGU YOK"; ar consult "$TASKS/v1.md" carbon-high
ar verdict "$TASKS/v1.md" kabul --tur 1
check "i28 run(exit 1) sonrası consult(exit 0) olsa da run seçilir → --dogrulandi ister (exit 2)" eq "$RC$(has "$ERR" 'exit=1' && echo ok)" 2ok
ar verdict "$TASKS/e2.md" kabul --tur 1
check "i29 consult-yalnız görev: verdict consult satırına düşer (exit 0)" eq "$RC" 0
check "i29b consult satırından tier=carbon-high alınır" eq "$(awk -F'\t' '$2=="verdict" && $6=="e2.md"{print $8}' "$PULSE" | tail -n 1)" "carbon-high"
mk v2.md "$BASE"; fake 0 "ok"; ar run hydrogen-low "$TASKS/v2.md"
mkrow "$(( $(date +%s) + 5 ))" agy TD v2.md hydrogen-low run 1 "not=test" >> "$PULSE"
ar verdict "$TASKS/v2.md" kabul --tur 1
check "i30 test işaretli (not=test) agy satırı atlanır: exit 0'lı gerçek run seçilir" eq "$RC" 0
# Kontrol: AYNI sentetik satır (exit 1, daha yeni) test işaretsiz olsaydı seçilir ve --dogrulandi isterdi (exit 2); yani i30'u geçiren şey proje/ad eşleşmesi değil, filtredir.
mk v3.md "$BASE"; fake 0 "ok"; ar run hydrogen-low "$TASKS/v3.md"
mkrow "$(( $(date +%s) + 5 ))" agy TD v3.md hydrogen-low run 1 "-" >> "$PULSE"
ar verdict "$TASKS/v3.md" kabul --tur 1
check "i30b kontrol: işaretsiz exit=1'li daha yeni satır seçilir → kabul exit 2 (filtre gerçekten ayırıyor)" eq "$RC$(has "$ERR" 'exit=1' && echo ok)" 2ok

# (j) status
SJ="$STATE/runs/jtask"; mkdir -p "$SJ"
sleep 300 & LIVE2=$!; BGPIDS+=("$LIVE2")
echo "$LIVE2 run" > "$SJ/20260101-000000-run-hydrogen-low.running"
ar status jtask.md
check "j1 çalışıyor (exit 0)" eq "$RC$LAST" "0DURUM=calisiyor"
rm -f "$SJ/20260101-000000-run-hydrogen-low.running"; echo 0 > "$SJ/20260101-000000-run-hydrogen-low.rc"
ar status "$TASKS/jtask.md"
check "j2 bitti exit=0 out= (exit 0)" eq "$RC$(has "$LAST" 'DURUM=bitti exit=0 out=' && echo ok)" 0ok
ar status yok-gorev.md
check "j3 kayıt yok (exit 0)" eq "$RC$LAST" "0DURUM=yok"
ar status a.md
check "j4 gerçek run sonrası: DURUM=bitti exit=0 out= (exit 0)" eq "$RC$(has "$LAST" 'DURUM=bitti exit=0 out=' && echo ok)" 0ok
kill "$LIVE2" 2>/dev/null

# (k) pending
printf '%s\n' 'KRİTİK: hayır' 'DALGA: DK   İŞ TÜRÜ: mekanik   ZORLUK: kolay   BOYUT: S' > "$TASKS/k.md"
fake 0 "ok"; ar run hydrogen-low "$TASKS/k.md"
ar pending --dalga DK
check "k1 verdict'siz run listelenir" has "$OUT" "gorev=k.md"
check "k2 VERDICTSIZ=1" has "$LAST" "VERDICTSIZ=1"
ar verdict "$TASKS/k.md" kabul --tur 1
ar pending --dalga DK
check "k3 verdict sonrası VERDICTSIZ=0" eq "$LAST" "VERDICTSIZ=0"
ar pending
check "k3b (ön koşul) filtresiz pending > 0" test "${LAST#VERDICTSIZ=}" -gt 0
ar pending --since 2099-01-01
check "k4 --since süzgeci (filtresiz > 0 iken 0)" eq "$LAST" "VERDICTSIZ=0"
ar pending --since yanlis
check "k5 geçersiz --since → exit 2" eq "$RC" 2
# aynı saniye: sıra pulse.tsv satır sırasına göredir
mkrow 100 agy DS1 s1.md hydrogen-low run 0 - >> "$PULSE"; mkrow 100 verdict DS1 s1.md ? verdict 0 yol=orkestra >> "$PULSE"
mkrow 100 verdict DS2 s2.md ? verdict 0 yol=orkestra >> "$PULSE"; mkrow 100 agy DS2 s2.md hydrogen-low run 0 - >> "$PULSE"
check "k6a elle satırlar 25 sütun" eq "$(awk -F'\t' 'NF!=25' "$PULSE" | wc -l | tr -d '[:space:]')" 0
ar pending --dalga DS1
check "k6 aynı saniye: run'dan SONRAKİ verdict → bekleyen yok" eq "$LAST" "VERDICTSIZ=0"
ar pending --dalga DS2
check "k7 aynı saniye: verdict'ten SONRAKİ yeni run → bekliyor (VERDICTSIZ=1)" eq "$LAST" "VERDICTSIZ=1"

# (l) split-plan
PD="$REPO/.claude/tasks/plan ç"; mkdir -p "$PD"
mkplan_block() { # $1=id $2=stil(bold|plain|multi) $3=referans $4=eşleme
  local id="$1" st="$2"
  echo "### $id Başlık"
  if [ "$st" = bold ]; then
    echo '- **KRİTİK:** hayır'; echo '- **DALGA:** DX'; echo '- **İŞ TÜRÜ:** backend'; echo '- **ZORLUK:** orta'; echo '- **BOYUT:** M'
    echo '- **TIER:** flash-high'; echo '- **ÖNERİLEN TIER:** hydrogen-low'
  else
    echo 'KRİTİK: hayır (altyapı; notlu)'; echo 'DALGA: DX   İŞ TÜRÜ: test   ZORLUK: kolay   BOYUT: S'
    echo 'MODEL: foo'
  fi
  echo 'HEDEF: bir şey yap'; echo 'KAPSAM DIŞI: yok'; echo "REFERANS: $3"; echo 'DOSYALAR: a.cs, b.cs'; echo 'BAĞIMLILIK: yok'
  echo "SÖZLEŞME EŞLEMESİ: $4"
  echo 'ADIMLAR:'; echo '1. birinci'; echo '2. ikinci'; echo '3. üçüncü'
  echo 'KISITLAR:'; echo '- dokunma'; echo 'İZİNLİ KOMUTLAR: dotnet build'; echo 'KABUL:'; echo '- derlenir'; echo 'DOĞRULAMA: dotnet test'; echo 'ÇIKTI: kısa'
}
std_tail() { # $1=fence|sub (ADIMLAR içine eklenecek özel içerik)
  echo 'HEDEF: bir şey yap'; echo 'KAPSAM DIŞI: yok'; echo 'REFERANS: README.md'; echo 'DOSYALAR: a.cs'; echo 'BAĞIMLILIK: yok'; echo 'SÖZLEŞME EŞLEMESİ: yok'
  echo 'ADIMLAR:'; echo '1. birinci'
  if [ "${1:-}" = fence ]; then printf '%s\n' '```bash' '# yorum satırı' '### T9 sahte' 'KABUL: sahte' '```'; fi
  if [ "${1:-}" = sub ]; then printf '%s\n' '   - Çıktı: JSON' '   - Tier: hydrogen' '   - TIER: hydrogen' '   - Model: x' '	- Kabul: girintili'; fi
  echo '2. ikinci'; echo 'KISITLAR:'; echo '- dokunma'; echo 'İZİNLİ KOMUTLAR: dotnet build'; echo 'KABUL:'; echo '- derlenir'; echo 'DOĞRULAMA: dotnet test'; echo 'ÇIKTI: kısa'
}
heads() { # $1=stil v1|v2|v3 (kalın değerli kısa alanlar)
  local kv k v
  for kv in 'KRİTİK|hayır' 'DALGA|D2' 'İŞ TÜRÜ|backend' 'ZORLUK|orta' 'BOYUT|M'; do
    k="${kv%%|*}"; v="${kv##*|}"
    case "$1" in v1) echo "$k: **$v**" ;; v2) echo "- **$k**: **$v**" ;; v3) echo "**$k:** **$v**" ;; esac
  done
}
{ echo '# Plan'; echo '## ÖZET'; echo '| T1 | a |'; mkplan_block T1 bold "README.md" "S1→1,2; S2->2"; mkplan_block T2 plain "README.md (satır 1)" "S3→3"; } > "$PD/ornek-plan.md"
printf '%s\n' 'HEDEF: x' 'SÖZLEŞME MADDELERİ: S1, S2, S3' > "$PD/brief.md"
ar split-plan "$PD/ornek-plan.md" --brief "$PD/brief.md" --out "$PD/cikti"
check "l1 geçerli plan exit 0" eq "$RC" 0
check "l2 PLAN_GECERLI=1, 2 dosya" eq "$(has "$OUT" 'PLAN_GECERLI=1' && has "$OUT" 'DOSYA_SAYISI=2' && echo ok)" ok
check "l3 ornek-T1.md ve ornek-T2.md yazıldı" eq "$(ls "$PD/cikti"/ornek-T1.md "$PD/cikti"/ornek-T2.md 2>/dev/null | wc -l | tr -d '[:space:]')" 2
check "l4 TIER/MODEL satırları atıldı ve sayıldı (3)" has "$OUT" "TIER_ATILDI=3"
check "l5 çıktı dosyasında TIER/MODEL satırı yok (kalın dahil)" eq "$(cat "$PD/cikti"/ornek-T*.md | grep -c -E '^([-*][[:space:]]+)?(\*\*|__)?[[:space:]]*((ÖNERİLEN |ONERILEN )?TIER|MODEL|TIER ÖNERİSİ)[*_ ]*:')" 0
check "l6 düz ALAN: değer biçimi (bold normalize edildi)" has "$(cat "$PD/cikti/ornek-T1.md")" "KRİTİK: hayır"
check "l7 aynı satırdaki çoklu alan ayrıldı" eq "$(grep -c -E '^(DALGA|İŞ TÜRÜ|ZORLUK|BOYUT): ' "$PD/cikti/ornek-T2.md")" 4
check "l8 ADIMLAR numaraları korunur" eq "$(grep -c -E '^[0-9]+\. ' "$PD/cikti/ornek-T1.md")" 3
printf '%s\n' 'SÖZLEŞME MADDELERİ: S1, S2, S3, S4' > "$PD/brief2.md"
ar split-plan "$PD/ornek-plan.md" --brief "$PD/brief2.md" --out "$PD/cikti2"
check "l9 eşlenmemiş sözleşme maddesi → exit 1" eq "$RC" 1
check "l10 S4 listelenir" has "$OUT" "S4"
check "l11 dosya yazılmadı" eq "$(ls "$PD/cikti2"/*.md 2>/dev/null | wc -l | tr -d '[:space:]')" 0
{ echo '## ÖZET'; mkplan_block T1 plain "yok/olmayan.cs" "yok"; } > "$PD/kotu-plan.md"
ar split-plan "$PD/kotu-plan.md" --out "$PD/cikti3"
check "l12 olmayan REFERANS → exit 1" eq "$RC" 1
check "l13 mesaj REFERANS yok" has "$OUT" "REFERANS yok: yok/olmayan.cs"
check "l14 dosya yazılmadı" eq "$(ls "$PD/cikti3"/*.md 2>/dev/null | wc -l | tr -d '[:space:]')" 0
{ mkplan_block T1 plain "README.md" "S1→9"; } | sed 's/   ZORLUK: kolay//' > "$PD/kotu2-plan.md"
ar split-plan "$PD/kotu2-plan.md" --out "$PD/cikti4"
check "l15 eşlemede olmayan adım + eksik alan → exit 1" eq "$RC" 1
check "l16 gerekçeler listelendi" eq "$(has "$OUT" 'adım 9 ADIMLAR' && has "$OUT" 'ZORLUK' && echo ok)" ok
# kalın kısa alanlar (tek satırda ve ayrı satırlarda), kalın değerler
{ echo '## ÖZET'; echo '### T1 satır içi'; echo '**KRİTİK:** hayır | **DALGA:** D1 | **İŞ TÜRÜ:** backend | **ZORLUK:** orta | **BOYUT:** M'; std_tail; } > "$PD/in1-plan.md"
ar split-plan "$PD/in1-plan.md" --out "$PD/o1"
check "l17 '**ALAN:** değer | **ALAN:** değer' tek satırı geçerli (exit 0)" eq "$RC" 0
check "l17b DALGA/İŞ TÜRÜ/BOYUT değerleri temiz" eq "$(grep -c -E '^(DALGA: D1|İŞ TÜRÜ: backend|BOYUT: M|ZORLUK: orta|KRİTİK: hayır)$' "$PD/o1/in1-T1.md")" 5
{ echo '## ÖZET'; echo '### T1 v1'; heads v1; std_tail; echo '### T2 v2'; heads v2; std_tail; echo '### T3 v3'; heads v3; std_tail; } > "$PD/in2-plan.md"
ar split-plan "$PD/in2-plan.md" --out "$PD/o2"
check "l18 'ALAN: **değer**', '- **ALAN**: **değer**', '**ALAN:** **değer**' geçerli (exit 0, 3 dosya)" eq "$RC$(has "$OUT" 'DOSYA_SAYISI=3' && echo ok)" 0ok
check "l18b üç dosyada da kalın işaretsiz değerler" eq "$(cat "$PD/o2"/in2-T*.md | grep -c -E '^(KRİTİK: hayır|DALGA: D2|İŞ TÜRÜ: backend|ZORLUK: orta|BOYUT: M)$')" 15
{ printf '\xEF\xBB\xBF'; echo '### T1 bom'; heads v1; std_tail; } > "$PD/bom-plan.md"
ar split-plan "$PD/bom-plan.md" --out "$PD/o3"
check "l19 BOM'lu planda ilk T1 bloğu düşmez (exit 0, 1 dosya)" eq "$RC$(has "$OUT" 'DOSYA_SAYISI=1' && echo ok)" 0ok
{ echo '### T1 çit'; heads v1; std_tail fence; } > "$PD/fence-plan.md"
ar split-plan "$PD/fence-plan.md" --out "$PD/o4"
check "l20 kod çiti içinde ###/KABUL: başlık sayılmaz (exit 0, 1 dosya)" eq "$RC$(has "$OUT" 'DOSYA_SAYISI=1' && echo ok)" 0ok
check "l20b çit içeriği ADIMLAR'da aynen korunur" eq "$(grep -c -E '^(# yorum satırı|### T9 sahte|KABUL: sahte)$' "$PD/o4/fence-T1.md")" 3
{ echo '### T1 alt'; heads v1; std_tail sub; } > "$PD/sub-plan.md"
ar split-plan "$PD/sub-plan.md" --out "$PD/o5"
check "l21 girintili '- Çıktı:/- Kabul:' alt maddeleri alan başlığı sayılmaz (exit 0)" eq "$RC" 0
check "l21b girintili '- Tier:/- Model:' atılmaz (TIER_ATILDI=0) ve içerikte kalır" eq "$(has "$OUT" 'TIER_ATILDI=0' && echo ok)$(grep -c -E 'Tier: hydrogen|TIER: hydrogen|Model: x' "$PD/o5/sub-T1.md" 2>/dev/null)" ok3
printf '%s\n' 'HEDEF: x' 'Sözleşme Maddeleri:' '- S1 birinci madde' '- S2 ikinci madde' 'S3: üçüncü' '' > "$PD/brief3.md"
ar split-plan "$PD/ornek-plan.md" --brief "$PD/brief3.md" --out "$PD/cikti5"
check "l22 harf duyarsız başlık + '- S1 ...' / 'S3: ...' maddeleri okunur (eşlenmişler: exit 0)" eq "$RC" 0
check "l22b eşleme denetimi atlanmadı" hasnt "$OUT" "denetimi atlandı"
printf '%s\n' 'sözleşme maddeleri:' '- S1 birinci' '- S9 eşlenmemiş' > "$PD/brief4.md"
ar split-plan "$PD/ornek-plan.md" --brief "$PD/brief4.md" --out "$PD/cikti6"
check "l23 liste maddesi S9 eşlenmediği için exit 1 ve S9 listelenir" eq "$RC$(has "$OUT" 'S9' && echo ok)" 1ok
check "l24 geçersiz plan exit 1 (kullanım hatası 2 değil)" eq "$(ar split-plan "$PD/kotu-plan.md" --out "$PD/cikti3b" >/dev/null 2>&1; echo $RC)" 1
check "l24b geçersiz planda çıktı dizininde dosya oluşmadı" eq "$(ls -A "$PD/cikti3b" 2>/dev/null | wc -l | tr -d '[:space:]')" 0

# (m) install-hooks
R2="$T/repo ç 2"; mkdir -p "$R2"; git -C "$R2" init -q 2>/dev/null
ar install-hooks "$R2"
check "m1 şablon olmayan repoda reddeder (exit 2)" eq "$RC" 2
check "m2 kanca kurulmadı" test ! -f "$R2/.git/hooks/commit-msg"
ar install-hooks "$R2" --force
check "m3 --force ile kurar" eq "$RC" 0
check "m4 kanca dosyası var" test -f "$R2/.git/hooks/commit-msg"
printf '%s\n' 'feat: x' '' 'Co-Authored-By: Foo <a@b.c>' > "$T/msg1"
printf '%s\n' 'feat: x' '' 'Generated with [Claude Code]' > "$T/msg2"
printf '%s\n' 'feat: x' '' '# co-authored-by: yorum satırı' 'Türkçe açıklama' > "$T/msg3"
printf '%s\n' 'fix: y' '' 'co-authored-by: Bar <b@c.d>' > "$T/msg4"
printf '%s\n' 'feat: z' '' 'Türkçe gövde' '# ------------------------ >8 ------------------------' 'diff --git a/x b/x' '+Generated with [Claude Code]' '+Co-Authored-By: X <x@y.z>' > "$T/msg5"
printf '%s\n' 'feat: w' 'Co-Authored-By: Foo <a@b.c>' '# ------------------------ >8 ------------------------' 'diff --git a/x b/x' > "$T/msg6"
printf '%s\n' 'fix: bir şey (Generated with [Claude Code])' > "$T/msg7"
bash "$R2/.git/hooks/commit-msg" "$T/msg1" >/dev/null 2>&1; check "m5 kanca Co-Authored-By'lı mesajı reddeder" eq "$?" 1
bash "$R2/.git/hooks/commit-msg" "$T/msg2" >/dev/null 2>&1; check "m6 kanca Generated with [Claude Code] mesajını reddeder" eq "$?" 1
bash "$R2/.git/hooks/commit-msg" "$T/msg4" >/dev/null 2>&1; check "m7 küçük harf co-authored-by de reddedilir" eq "$?" 1
bash "$R2/.git/hooks/commit-msg" "$T/msg3" >/dev/null 2>&1; check "m8 temiz mesaj (yorum satırı dahil) kabul" eq "$?" 0
git -C "$R2" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m "temiz commit" >/dev/null 2>&1
check "m9 git commit temiz mesajla geçer" eq "$?" 0
git -C "$R2" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m "kötü commit

Co-Authored-By: X <x@y.z>" >/dev/null 2>&1
check "m10 git commit Co-Authored-By ile reddedilir" test "$?" -ne 0
bash "$R2/.git/hooks/commit-msg" "$T/msg5" >/dev/null 2>&1; check "m10b makas satırından sonraki diff'te Generated with/Co-Authored-By → kabul (git commit -v)" eq "$?" 0
bash "$R2/.git/hooks/commit-msg" "$T/msg6" >/dev/null 2>&1; check "m10c makas satırından ÖNCEKİ Co-Authored-By hâlâ reddedilir" eq "$?" 1
bash "$R2/.git/hooks/commit-msg" "$T/msg7" >/dev/null 2>&1; check "m10d satır içinde Generated with [Claude Code] reddedilir" eq "$?" 1
R3="$T/repo ç 3"; mkdir -p "$R3/docs"; git -C "$R3" init -q 2>/dev/null; echo a > "$R3/AGENTS.md"; echo b > "$R3/docs/AI_WORKFLOW.md"
ar install-hooks "$R3"
check "m11 şablon projesine --force'suz kurar" eq "$RC" 0
check "m11b kanca dosyası gerçekten yazıldı" test -f "$R3/.git/hooks/commit-msg"
bash "$R3/.git/hooks/commit-msg" "$T/msg1" >/dev/null 2>&1; check "m11c kurulan kanca Co-Authored-By'yi reddeder" eq "$?" 1
R4="$T/repo ç 4"; mkdir -p "$R4"; git -C "$R4" init -q 2>/dev/null; printf '#!/bin/sh\nexit 0\n' > "$R4/.git/hooks/commit-msg"
R4SHA="$(sha256sum < "$R4/.git/hooks/commit-msg" | cut -d' ' -f1)"
ar install-hooks "$R4" --force
check "m12 işaretsiz mevcut kancanın üzerine yazmaz (exit 2)" eq "$RC" 2
check "m13 mevcut kanca olduğu gibi (tam sha256)" eq "$(sha256sum < "$R4/.git/hooks/commit-msg" | cut -d' ' -f1)" "$R4SHA"
ar install-hooks "$R3"
check "m14 kendi kancasının üzerine yazar (yeniden kurulum)" eq "$RC" 0
check "m14b yeniden kurulumdan sonra kanca var ve işaretli" eq "$(test -f "$R3/.git/hooks/commit-msg" && grep -q '# orkestra-commit-msg' "$R3/.git/hooks/commit-msg" && echo ok)" ok
bash "$R3/.git/hooks/commit-msg" "$T/msg2" >/dev/null 2>&1; check "m14c yeniden kurulan kanca reddediyor" eq "$?" 1
# worktree: kanca ortak .git/hooks altına kurulur
R5="$T/repo ç 5"; mkdir -p "$R5"; git -C "$R5" init -q 2>/dev/null
git -C "$R5" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m init >/dev/null 2>&1
git -C "$R5" worktree add -q "$T/wt ç 5" -b wtb >/dev/null 2>&1
ar install-hooks "$T/wt ç 5" --force
check "m15 worktree içinde install-hooks exit 0" eq "$RC" 0
check "m15b kanca ORTAK .git/hooks altında" test -f "$R5/.git/hooks/commit-msg"
check "m15c worktrees/<ad>/hooks altına yazılmadı" eq "$(ls "$R5/.git/worktrees"/*/hooks/commit-msg 2>/dev/null | wc -l | tr -d '[:space:]')" 0
# core.hooksPath ayarlıysa kurulum reddedilir (mutlak ve göreli)
R6="$T/repo ç 6"; mkdir -p "$R6"; git -C "$R6" init -q 2>/dev/null
HP="$(cd "$T" && pwd -W)/hp ç"; git -C "$R6" config core.hooksPath "$HP"
ar install-hooks "$R6" --force
check "m16 core.hooksPath (mutlak) reddedilir (exit 2, dışarıda dosya yok)" eq "$RC$(has "$ERR" 'HATA: core.hooksPath ayarlı; kanca kurulmadı' && echo ok)$([ ! -e "$HP/commit-msg" ] && echo ok)" 2okok
check "m16b varsayılan .git/hooks'a yazılmadı" test ! -f "$R6/.git/hooks/commit-msg"
R7="$T/repo ç 7"; mkdir -p "$R7"; git -C "$R7" init -q 2>/dev/null; git -C "$R7" config core.hooksPath .githooks
ar install-hooks "$R7" --force
check "m17 core.hooksPath (göreli) reddedilir (exit 2, dosya yok)" eq "$RC$(has "$ERR" 'HATA: core.hooksPath ayarlı; kanca kurulmadı' && echo ok)$([ ! -e "$R7/.githooks/commit-msg" ] && echo ok)" 2okok
# kopyalama/mkdir hatası → exit 2 (başarı mesajı yok)
R8="$T/repo ç 8"; mkdir -p "$R8"; git -C "$R8" init -q 2>/dev/null; rm -rf "$R8/.git/hooks"; echo x > "$R8/.git/hooks"
ar install-hooks "$R8" --force
check "m18 kancalar dizini oluşturulamazsa exit 2" eq "$RC" 2
check "m18b başarı mesajı basılmadı" hasnt "$OUT" "kancası kuruldu"

# (n) eski kullanım biçimleri
mk n.md "$BASE"; fake 0 "tamam"
ar run hydrogen-low "$TASKS/n.md"; check "n1 eski: run <tier> <görev>" eq "$RC" 0
ar consult "$TASKS/n.md" carbon-high; check "n2 eski: consult <görev> <tier>" eq "$RC" 0
ar consult "$TASKS/n.md"; check "n3 eski: consult <görev> (varsayılan tier)" eq "$RC" 0
ar verdict "$TASKS/n.md" kabul --tur 1 --bulgu 2/1/1 --not "x"; check "n4 eski: verdict kabul --tur --bulgu --not" eq "$RC" 0
check "n5 eski kullanım not'u: x;yol=orkestra" eq "$(awk -F'\t' '$2=="verdict" && $6=="n.md"{print $25}' "$PULSE" | tail -n 1)" "x;yol=orkestra"
ar run bilinmeyen-tier "$TASKS/n.md"; check "n6 geçersiz tier hâlâ exit 2" eq "$RC" 2
ar run hydrogen-low "$TASKS/yok.md"; check "n7 olmayan görev dosyası hâlâ exit 2" eq "$RC" 2
ar which; check "n8 which çalışır" eq "$RC" 0
ar run argon-high "$TASKS/n.md"; check "n9 kaldırılan argon-high → exit 2 + yönlendirme" eq "$RC$(has "$ERR" 'kaldırıldı' && has "$ERR" 'Yerine: carbon-high' && echo ok)" 2ok
ar run flash-high "$TASKS/n.md"; check "n10 kaldırılan flash-high → exit 2 + yönlendirme" eq "$RC$(has "$ERR" 'kaldırıldı' && has "$ERR" 'Yerine: hydrogen-medium' && echo ok)" 2ok
ar run flash-low "$TASKS/n.md"; check "n11 kaldırılan flash-low → exit 2 + yönlendirme" eq "$RC$(has "$ERR" 'kaldırıldı' && has "$ERR" 'Yerine: hydrogen-low' && echo ok)" 2ok
ar run carbon-xhigh "$TASKS/n.md"; check "n12 geçersiz carbon-xhigh → exit 2 + yönlendirme" eq "$RC$(has "$ERR" 'carbon-xhigh yok' && has "$ERR" 'carbon-high ya da neon-xhigh' && echo ok)" 2ok

# (o) p: JSON modu ve nabız şeması
mk p.md "$BASE"
fake 0 '{"response":"BULGU YOK","usage":{"input_tokens":10,"output_tokens":5,"thinking_tokens":1},"status":"SUCCESS"}'
AGY_JSON=1 ar consult "$TASKS/p.md" hydrogen-low
check "p1 JSON modunda consult exit 0, BULGU_SAYISI=0" eq "$RC$(has "$OUT" 'BULGU_SAYISI=0' && echo ok)" 0ok
check "p2 JSON token nabza yazıldı (10/5/1)" eq "$(awk -F'\t' '$2=="agy" && $6=="p.md"{print $19}' "$PULSE" | tail -n 1)" "10/5/1"
check "p3 arşivde .out.json var" eq "$(ls "$STATE/runs/p"/*.out.json 2>/dev/null | wc -l | tr -d '[:space:]')" 1
check "p4 pulse.tsv tüm satırlar 25 sütun" eq "$(awk -F'\t' 'NF!=25' "$PULSE" | wc -l | tr -d '[:space:]')" 0

# (q) yardımcılar ve eşzamanlı attempts.tsv
S2="$T/durum ç 2"; mkdir -p "$S2"; mk q1.md "$BASE"; mk q2.md "$BASE"; fake 0 "ok"; QP=()
for t in q1 q2; do ( cd "$REPO" && FAKE_SLEEP=1 ORCH_STATE_DIR="$S2" bash "$AGY_RUN" run --worktree hydrogen-low "$TASKS/$t.md" >/dev/null 2>&1 ) & QP+=("$!"); done
wait "${QP[@]}" 2>/dev/null
check "q1 paralel --worktree run: attempts.tsv'de tek başlık" eq "$(grep -c '^ts' "$S2/attempts.tsv" 2>/dev/null)" 1
check "q1b paralel --worktree run: iki veri satırı da var" eq "$(grep -c -E 'q[12]\.md' "$S2/attempts.tsv" 2>/dev/null)" 2
fnsrc() { sed -n "/^$1() {/,/^}/p" "$AGY_RUN"; }
check "q2 sha_of olmayan dosyada stderr sızdırmaz ve boş döner" eq "$( eval "$(grep -m1 '^sha_of()' "$AGY_RUN")"; sha_of "$T/yok dosya" 2>&1 )" ""
check "q3 sha_of var olan dosyada sha256sum ile aynı" eq "$( eval "$(grep -m1 '^sha_of()' "$AGY_RUN")"; sha_of "$TASKS/a.md" )" "$(sha256sum < "$TASKS/a.md" | cut -d' ' -f1)"
check "q4 winpath dosya verilince dizini çevirip adı ekler" eq "$( eval "$(fnsrc winpath)"; winpath "$TASKS/a.md" )" "$(cd "$TASKS" && pwd -W)/a.md"
check "q5 winpath CDPATH tanımlıyken tek satır yazar" eq "$( eval "$(fnsrc winpath)"; cd "$REPO/.claude/tasks" && CDPATH="$REPO/.claude/tasks:/" winpath "görev dosyaları ç" | wc -l | tr -d '[:space:]' )" 1
check "q6 winpath olmayan yolda boş + hata kodu" eq "$( eval "$(fnsrc winpath)"; o="$(winpath "$T/olmayan dizin")"; echo "[$o]$?" )" "[]1"
check "q7 attempts_append boş sha'yı yazmaz ve stderr'e uyarır" eq "$( ATTEMPTS="$T/att.tsv"; eval "$(fnsrc attempts_append)"; w="$(attempts_append p "" hydrogen-low run 0 2>&1 >/dev/null | grep -c UYARI)"; echo "$w $([ ! -s "$T/att.tsv" ] && echo bos)" )" "1 bos"
check "q8 attempts_append tekrarlı çağrıda tek başlık, her çağrıda bir satır" eq "$( ATTEMPTS="$T/att2.tsv"; eval "$(fnsrc attempts_append)"; attempts_append p abc t run 0; attempts_append p abd t run 1; echo "$(grep -c '^ts' "$ATTEMPTS") $(grep -c -E '^[0-9]+' "$ATTEMPTS")" )" "1 2"

# (r) yazma hedefi koruması (guard_write_target: attach-diff, split-plan, install-hooks)
mkdir -p "$AT_SUB/alt ç" "$AT_EVIL" "$REPO/.claude/tasks-evil" "$T/ev ç" "$T/dis plan ç"
printf '%s\n' 'HEDEF: izinli .claude/tasks' > "$FTASKS/r1.md"
ar attach-diff "$FTASKS/r1.md" "$T/fark ç/f.diff"
check "r1 attach-diff .claude/tasks altında geçer (exit 0)" eq "$RC$(grep -c '^## DIFF$' "$FTASKS/r1.md")" 01
printf '%s\n' 'HEDEF: izinli /tmp/agy-tasks' > "$AT_SUB/alt ç/r2.md"
ar attach-diff "$AT_SUB/alt ç/r2.md" "$T/fark ç/f.diff"
check "r2 attach-diff /tmp/agy-tasks altında geçer (exit 0)" eq "$RC$(grep -c '^## DIFF$' "$AT_SUB/alt ç/r2.md")" 01
FAKE_HOME="$T/ev ç"
printf 'export PATH=/usr/bin\n' > "$FAKE_HOME/.bashrc"
BH_SHA="$(sha256sum < "$FAKE_HOME/.bashrc" | cut -d' ' -f1)"
HOME="$FAKE_HOME" ar attach-diff "$FAKE_HOME/.bashrc" "$T/fark ç/f.diff"
check "r3 attach-diff geçici HOME/.bashrc hedefine reddedilir (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)" 2ok
check "r3b geçici HOME/.bashrc değişmedi" eq "$(sha256sum < "$FAKE_HOME/.bashrc" | cut -d' ' -f1)" "$BH_SHA"
printf 'gizli not\n' > "$FAKE_HOME/notlar.md"
NM_SHA="$(sha256sum < "$FAKE_HOME/notlar.md" | cut -d' ' -f1)"
HOME="$FAKE_HOME" ar attach-diff "$FAKE_HOME/notlar.md" "$T/fark ç/f.diff"
check "r3c attach-diff geçici HOME altındaki .md dosyasına da reddedilir" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)$(eq "$(sha256sum < "$FAKE_HOME/notlar.md" | cut -d' ' -f1)" "$NM_SHA" && echo ok)" 2okok
printf 'kacis\n' > "$REPO/.claude/kacis.md"
KC_SHA="$(sha256sum < "$REPO/.claude/kacis.md" | cut -d' ' -f1)"
ar attach-diff "$REPO/.claude/tasks/../kacis.md" "$T/fark ç/f.diff"
check "r4 attach-diff ../ ile kaçış reddedilir (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)" 2ok
check "r4b ../ kaçış hedefi dosya değişmedi" eq "$(sha256sum < "$REPO/.claude/kacis.md" | cut -d' ' -f1)" "$KC_SHA"
ar attach-diff "$AT_SUB/../../kacis-tmp-$$.md" "$T/fark ç/f.diff"
check "r4c attach-diff /tmp/agy-tasks üzerinden ../ kaçışı reddedilir ve dosya oluşmaz" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)$([ ! -e "/tmp/kacis-tmp-$$.md" ] && echo ok)" 2okok
printf 'kardes\n' > "$AT_EVIL/evil.md"
EV_SHA="$(sha256sum < "$AT_EVIL/evil.md" | cut -d' ' -f1)"
ar attach-diff "$AT_EVIL/evil.md" "$T/fark ç/f.diff"
check "r5 agy-tasks-evil kardeş klasörü reddedilir (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)" 2ok
check "r5b agy-tasks-evil altındaki dosya değişmedi" eq "$(sha256sum < "$AT_EVIL/evil.md" | cut -d' ' -f1)" "$EV_SHA"
printf 'kardes2\n' > "$REPO/.claude/tasks-evil/evil.md"
EV2_SHA="$(sha256sum < "$REPO/.claude/tasks-evil/evil.md" | cut -d' ' -f1)"
ar attach-diff "$REPO/.claude/tasks-evil/evil.md" "$T/fark ç/f.diff"
check "r5c .claude/tasks-evil kardeş klasörü reddedilir (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)" 2ok
check "r5d .claude/tasks-evil altındaki dosya değişmedi" eq "$(sha256sum < "$REPO/.claude/tasks-evil/evil.md" | cut -d' ' -f1)" "$EV2_SHA"
printf 'metin\n' > "$FTASKS/hedef.txt"
TX_SHA="$(sha256sum < "$FTASKS/hedef.txt" | cut -d' ' -f1)"
ar attach-diff "$FTASKS/hedef.txt" "$T/fark ç/f.diff"
check "r6 .md olmayan hedef (izinli klasörde bile) reddedilir (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)" 2ok
check "r6b .md olmayan hedef dosya değişmedi" eq "$(sha256sum < "$FTASKS/hedef.txt" | cut -d' ' -f1)" "$TX_SHA"
cp "$PD/ornek-plan.md" "$AT_SUB/ornek-plan.md"; cp "$PD/brief.md" "$AT_SUB/brief.md"
ar split-plan "$AT_SUB/ornek-plan.md" --brief "$AT_SUB/brief.md" --out "$AT_SUB/cikti ç"
check "r7 split-plan /tmp/agy-tasks izinli klasöründe çalışır (exit 0)" eq "$RC$(ls "$AT_SUB/cikti ç"/ornek-T1.md "$AT_SUB/cikti ç"/ornek-T2.md 2>/dev/null | wc -l | tr -d '[:space:]')" 02
cp "$PD/ornek-plan.md" "$T/dis plan ç/ornek-plan.md"; cp "$PD/brief.md" "$T/dis plan ç/brief.md"
ar split-plan "$T/dis plan ç/ornek-plan.md" --out "$FTASKS/sp-out1"
check "r8 split-plan izinli klasör dışındaki plan reddedilir (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)$([ ! -e "$FTASKS/sp-out1" ] && echo ok)" 2okok
ar split-plan "$PD/ornek-plan.md" --brief "$T/dis plan ç/brief.md" --out "$FTASKS/sp-out2"
check "r8b split-plan izinli klasör dışındaki --brief reddedilir (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)$([ ! -e "$FTASKS/sp-out2" ] && echo ok)" 2okok
ar split-plan "$PD/ornek-plan.md" --brief "$PD/brief.md" --out "$T/dis-cikti"
check "r8c split-plan izinli klasör dışındaki --out reddedilir ve klasör açılmaz (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)$([ ! -e "$T/dis-cikti" ] && echo ok)" 2okok
cp "$PD/ornek-plan.md" "$FTASKS/ornek-plan.txt"
OR_SHA="$(sha256sum < "$FTASKS/ornek-plan.txt" | cut -d' ' -f1)"
ar split-plan "$FTASKS/ornek-plan.txt" --out "$FTASKS/sp-out3"
check "r8d split-plan .md olmayan plan reddedilir ve çıktı/plan değişmez (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)$([ ! -e "$FTASKS/sp-out3" ] && echo ok)$(eq "$(sha256sum < "$FTASKS/ornek-plan.txt" | cut -d' ' -f1)" "$OR_SHA" && echo ok)" 2okokok
R9="$T/repo ç guard"; mkdir -p "$R9/docs"; git -C "$R9" init -q 2>/dev/null; echo a > "$R9/AGENTS.md"; echo b > "$R9/docs/AI_WORKFLOW.md"
ar install-hooks "$R9"
check "r9 install-hooks geçici depoda .git/hooks/commit-msg oluşturur (exit 0)" eq "$RC$(test -f "$R9/.git/hooks/commit-msg" && echo ok)" 0ok
R10="$T/repo ç sym"; mkdir -p "$R10" "$T/dis-hooks"; git -C "$R10" init -q 2>/dev/null; rm -rf "$R10/.git/hooks"
TW="$(cd "$T" && { pwd -W 2>/dev/null || pwd; })"
if node -e 'require("fs").symlinkSync(process.argv[1], process.argv[2], "junction")' "$TW/dis-hooks" "$TW/repo ç sym/.git/hooks" 2>/dev/null; then
  ar install-hooks "$R10" --force
  check "r10 install-hooks symlink/junction hooks klasörünü reddeder (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)" 2ok
  check "r10b symlink hedefine commit-msg yazılmadı" test ! -e "$T/dis-hooks/commit-msg"
  node -e 'require("fs").unlinkSync(process.argv[1])' "$TW/repo ç sym/.git/hooks" 2>/dev/null || rm -rf "$R10/.git/hooks" 2>/dev/null
else
  echo "SKIP: r10/r10b junction/symlink oluşturulamadı"
fi
DIS_GOREV="$T/ev ç/dis-gorev.md"
printf '%s\n' "$BASE" > "$DIS_GOREV"
DIS_SHA="$(sha256sum < "$DIS_GOREV" | cut -d' ' -f1)"
fake 0 "ok"
ar consult "$DIS_GOREV" carbon-medium
check "r11 consult izinli kök dışı görev dosyasıyla exit 2" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)" 2ok
check "r11b consult reddi sonrası görev yanında yan dosya yok" eq "$(ls "$DIS_GOREV".* 2>/dev/null | wc -l | tr -d '[:space:]')$(eq "$(sha256sum < "$DIS_GOREV" | cut -d' ' -f1)" "$DIS_SHA" && echo ok)" 0ok
ar run hydrogen-low "$DIS_GOREV"
check "r11c run izinli kök dışı görev dosyasıyla exit 2" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)" 2ok
check "r11d run reddi sonrası görev yanında yan dosya yok" eq "$(ls "$DIS_GOREV".* 2>/dev/null | wc -l | tr -d '[:space:]')" 0
ar swarm --worktree carbon-high "$DIS_GOREV"
check "r11e swarm izinli kök dışı görev dosyasıyla exit 2" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)" 2ok
check "r11f swarm reddi sonrası görev yanında yan dosya yok" eq "$(ls "$DIS_GOREV".* 2>/dev/null | wc -l | tr -d '[:space:]')" 0
printf '%s\n' "$BASE" > "$FTASKS/sym-yan.md"
printf 'koru\n' > "$T/ev ç/yan-hedef.txt"
YH_SHA="$(sha256sum < "$T/ev ç/yan-hedef.txt" | cut -d' ' -f1)"
FTW="$(cd "$FTASKS" && { pwd -W 2>/dev/null || pwd; })"
if node -e 'const fs=require("fs"); try{fs.symlinkSync(process.argv[1],process.argv[2],"file")}catch(_){fs.symlinkSync(process.argv[3],process.argv[2],"junction")}' "$TW/ev ç/yan-hedef.txt" "$FTW/sym-yan.md.out.txt" "$TW/dis-hooks" 2>/dev/null; then
  ar consult "$FTASKS/sym-yan.md" carbon-medium
  check "r11g symlink yan dosya varsa consult reddeder (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)" 2ok
  check "r11h symlink yan dosya hedefi değişmedi" eq "$(sha256sum < "$T/ev ç/yan-hedef.txt" | cut -d' ' -f1)" "$YH_SHA"
  node -e 'require("fs").unlinkSync(process.argv[1])' "$FTW/sym-yan.md.out.txt" 2>/dev/null || rm -f "$FTASKS/sym-yan.md.out.txt" 2>/dev/null
else
  echo "SKIP: r11g/r11h yan dosya symlink/junction oluşturulamadı"
fi
R11="$T/repo ç hp"; mkdir -p "$R11/docs" "$T/dis-hp"; git -C "$R11" init -q 2>/dev/null
echo a > "$R11/AGENTS.md"; echo b > "$R11/docs/AI_WORKFLOW.md"
git -C "$R11" config core.hooksPath "$TW/dis-hp"
ar install-hooks "$R11"
check "r12 install-hooks core.hooksPath ayarlı depoda exit 2" eq "$RC$(has "$ERR" 'HATA: core.hooksPath ayarlı; kanca kurulmadı' && echo ok)" 2ok
check "r12b core.hooksPath dış klasörde commit-msg yok" test ! -e "$T/dis-hp/commit-msg"
mkdir -p "$FTASKS/bs plan ç"
cp "$PD/ornek-plan.md" "$FTASKS/bs plan ç/ornek-plan.md"
if command -v cygpath >/dev/null 2>&1; then
  BS_PLAN="$(cygpath -w "$FTASKS/bs plan ç/ornek-plan.md")"
  ar split-plan "$BS_PLAN"
  check "r13 split-plan ters eğik çizgili izinli plan yolu (--out'suz) kabul (exit 0)" eq "$RC$(has "$OUT" 'DOSYA_SAYISI=2' && echo ok)$(ls "$FTASKS/bs plan ç"/ornek-T1.md "$FTASKS/bs plan ç"/ornek-T2.md 2>/dev/null | wc -l | tr -d '[:space:]')" 0ok2
  BS_DIS="$(cygpath -w "$T/dis plan ç/ornek-plan.md")"
  ar split-plan "$BS_DIS"
  check "r13b split-plan ters eğik çizgili dış plan yolu reddedilir (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)$([ ! -e "$T/dis plan ç/ornek-T1.md" ] && echo ok)" 2okok
else
  echo "SKIP: r13/r13b cygpath yok (Windows ters eğik çizgili yol testi)"
fi
printf 'ads koruma\n' > "$FTASKS/ads.md"
ADS_SHA="$(sha256sum < "$FTASKS/ads.md" | cut -d' ' -f1)"
ar attach-diff "$FTASKS/ads.md:gizli.md" "$T/fark ç/f.diff"
check "r14 attach-diff ':' içeren hedef (NTFS ADS) reddedilir (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)$(eq "$(sha256sum < "$FTASKS/ads.md" | cut -d' ' -f1)" "$ADS_SHA" && echo ok)" 2okok
ar split-plan "$PD/ornek-plan.md" --out "$FTASKS/ads:cikti"
check "r14b split-plan ':' içeren --out reddedilir (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)$([ ! -e "$FTASKS/ads:cikti" ] && echo ok)" 2okok

# (s) rollback koruması (izinli görev kökü + .files depo içi göreli yol + symlink/kaçış reddi)
RB_REPO="$T/repo ç rb"; RB_TASKS="$RB_REPO/.claude/tasks/görev ç"
mkdir -p "$RB_TASKS" "$RB_REPO/src"
git -C "$RB_REPO" init -q 2>/dev/null
git -C "$RB_REPO" config core.autocrlf false
printf 'readme\n' > "$RB_REPO/README.md"
printf 'ilk hal\n' > "$RB_REPO/src/izlenen.txt"
git -C "$RB_REPO" add README.md src/izlenen.txt
git -C "$RB_REPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m init
RB_BASE="$(git -C "$RB_REPO" rev-parse HEAD)"
rb_ar() { OUT="$(cd "$RB_REPO" && bash "$AGY_RUN" "$@" 2>"$T/err.txt")"; RC=$?; ERR="$(cat "$T/err.txt")"; LAST="$(printf '%s\n' "$OUT" | tail -n 1)"; }

# (a) izinli kök dışındaki görev dosyasıyla rollback --yes → exit 2, hiçbir dosya silinmez
printf '%s\n' "$BASE" > "$T/ev ç/dis-rb.md"
printf '%s\n' "$RB_BASE" > "$T/ev ç/dis-rb.md.base"
printf '?? src/kurban.txt\n' > "$T/ev ç/dis-rb.md.files"
printf 'koru\n' > "$RB_REPO/src/kurban.txt"
rb_ar rollback "$T/ev ç/dis-rb.md" --yes
check "s1a izinli kök dışı görevle rollback --yes → exit 2" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)" 2ok
check "s1b izinli kök dışı rollback sonrası depo dosyası ve yan dosyalar duruyor" eq "$([ -f "$RB_REPO/src/kurban.txt" ] && [ -f "$T/ev ç/dis-rb.md.files" ] && [ -f "$T/ev ç/dis-rb.md.base" ] && echo ok)" ok
rm -f "$RB_REPO/src/kurban.txt"
printf '%s\n' "$BASE" > "$RB_TASKS/rb-symyan.md"
printf '%s\n' "$RB_BASE" > "$RB_TASKS/rb-symyan.md.base"
printf 'yan koru\n' > "$T/ev ç/rb-yan-hedef.txt"
RBY_SHA="$(sha256sum < "$T/ev ç/rb-yan-hedef.txt" | cut -d' ' -f1)"
RBTW="$(cd "$RB_TASKS" && { pwd -W 2>/dev/null || pwd; })"
if node -e 'const fs=require("fs"); try{fs.symlinkSync(process.argv[1],process.argv[2],"file")}catch(_){fs.symlinkSync(process.argv[3],process.argv[2],"junction")}' "$TW/ev ç/rb-yan-hedef.txt" "$RBTW/rb-symyan.md.files" "$TW/ev ç" 2>/dev/null; then
  rb_ar rollback "$RB_TASKS/rb-symyan.md" --yes
  check "s1c symlink .files yan dosyası varsa rollback reddeder (exit 2)" eq "$RC$(has "$ERR" 'HATA: izinli klasör dışına yazma reddedildi:' && echo ok)" 2ok
  check "s1d symlink .files hedefi değişmedi" eq "$(sha256sum < "$T/ev ç/rb-yan-hedef.txt" | cut -d' ' -f1)" "$RBY_SHA"
  node -e 'require("fs").unlinkSync(process.argv[1])' "$RBTW/rb-symyan.md.files" 2>/dev/null || rm -f "$RB_TASKS/rb-symyan.md.files" 2>/dev/null
else
  echo "SKIP: s1c/s1d yan dosya symlink/junction oluşturulamadı"
fi

# (b) .files içinde mutlak yol (depo dışındaki geçici dosya) → exit 2, dosya duruyor
printf 'masum\n' > "$RB_REPO/src/masum.txt"
printf 'dis\n' > "$T/ev ç/dis-mutlak.txt"
DM_SHA="$(sha256sum < "$T/ev ç/dis-mutlak.txt" | cut -d' ' -f1)"
printf '%s\n' "$BASE" > "$RB_TASKS/rb-abs.md"
printf '%s\n' "$RB_BASE" > "$RB_TASKS/rb-abs.md.base"
printf '?? src/masum.txt\n?? %s\n' "$T/ev ç/dis-mutlak.txt" > "$RB_TASKS/rb-abs.md.files"
rb_ar rollback "$RB_TASKS/rb-abs.md"
check "s2a mutlak yolda kuru çalışma da envanter hatası raporlar (exit 2)" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)" 2ok
rb_ar rollback "$RB_TASKS/rb-abs.md" --yes
check "s2b .files içinde mutlak yol → exit 2" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)" 2ok
check "s2c depo dışı dosya ve önceki masum dosya ve .files duruyor" eq "$([ -f "$T/ev ç/dis-mutlak.txt" ] && [ -f "$RB_REPO/src/masum.txt" ] && [ -f "$RB_TASKS/rb-abs.md.files" ] && [ "$(sha256sum < "$T/ev ç/dis-mutlak.txt" | cut -d' ' -f1)" = "$DM_SHA" ] && echo ok)" ok
if command -v cygpath >/dev/null 2>&1; then
  DM_WIN="$(cygpath -w "$T/ev ç/dis-mutlak.txt")"
  printf '%s\n' "$BASE" > "$RB_TASKS/rb-abs-win.md"
  printf '%s\n' "$RB_BASE" > "$RB_TASKS/rb-abs-win.md.base"
  printf '?? %s\n' "$DM_WIN" > "$RB_TASKS/rb-abs-win.md.files"
  rb_ar rollback "$RB_TASKS/rb-abs-win.md" --yes
  check "s2d Windows sürücü harfli/ters bölü mutlak yol → exit 2, dosya duruyor" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)$([ "$(sha256sum < "$T/ev ç/dis-mutlak.txt" | cut -d' ' -f1)" = "$DM_SHA" ] && echo ok)" 2okok
fi

# (c) ../ içeren satır (ve \, :, boş satır) → exit 2
printf 'ust koru\n' > "$T/dis-ust.txt"
DU_SHA="$(sha256sum < "$T/dis-ust.txt" | cut -d' ' -f1)"
printf '%s\n' "$BASE" > "$RB_TASKS/rb-dotdot.md"
printf '%s\n' "$RB_BASE" > "$RB_TASKS/rb-dotdot.md.base"
printf '?? src/masum.txt\n?? ../dis-ust.txt\n' > "$RB_TASKS/rb-dotdot.md.files"
rb_ar rollback "$RB_TASKS/rb-dotdot.md" --yes
check "s3a ../ içeren satır → exit 2" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)" 2ok
check "s3b ../ hedefi ve önceki masum dosya duruyor" eq "$([ -f "$T/dis-ust.txt" ] && [ -f "$RB_REPO/src/masum.txt" ] && [ "$(sha256sum < "$T/dis-ust.txt" | cut -d' ' -f1)" = "$DU_SHA" ] && echo ok)" ok
printf '?? src/../../dis-ust.txt\n' > "$RB_TASKS/rb-dotdot.md.files"
rb_ar rollback "$RB_TASKS/rb-dotdot.md" --yes
check "s3c src/../../ içeren satır → exit 2, dış dosya duruyor" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)$([ -f "$T/dis-ust.txt" ] && echo ok)" 2okok
printf '?? src\\masum.txt\n' > "$RB_TASKS/rb-dotdot.md.files"
rb_ar rollback "$RB_TASKS/rb-dotdot.md" --yes
check "s3d ters eğik çizgi içeren satır → exit 2, dosya duruyor" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)$([ -f "$RB_REPO/src/masum.txt" ] && echo ok)" 2okok
printf '?? src/masum.txt:ads\n' > "$RB_TASKS/rb-dotdot.md.files"
rb_ar rollback "$RB_TASKS/rb-dotdot.md" --yes
check "s3e ':' içeren satır → exit 2, dosya duruyor" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)$([ -f "$RB_REPO/src/masum.txt" ] && echo ok)" 2okok
printf '?? src/masum.txt\n\n' > "$RB_TASKS/rb-dotdot.md.files"
rb_ar rollback "$RB_TASKS/rb-dotdot.md" --yes
check "s3f boş satır içeren envanter → exit 2, dosya duruyor" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)$([ -f "$RB_REPO/src/masum.txt" ] && echo ok)" 2okok
rm -f "$RB_REPO/src/masum.txt"

# (d) .git/config satırı → exit 2, dosya duruyor
GC_SHA="$(sha256sum < "$RB_REPO/.git/config" | cut -d' ' -f1)"
printf '%s\n' "$BASE" > "$RB_TASKS/rb-git.md"
printf '%s\n' "$RB_BASE" > "$RB_TASKS/rb-git.md.base"
printf ' M .git/config\n' > "$RB_TASKS/rb-git.md.files"
rb_ar rollback "$RB_TASKS/rb-git.md" --yes
check "s4a ' M .git/config' satırı → exit 2" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)" 2ok
check "s4b .git/config değişmedi/silinmedi" eq "$([ -f "$RB_REPO/.git/config" ] && [ "$(sha256sum < "$RB_REPO/.git/config" | cut -d' ' -f1)" = "$GC_SHA" ] && echo ok)" ok
printf '.git/config\n' > "$RB_TASKS/rb-git.md.files"
rb_ar rollback "$RB_TASKS/rb-git.md" --yes
check "s4c ham '.git/config' satırı → exit 2, dosya duruyor" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)$([ -f "$RB_REPO/.git/config" ] && [ "$(sha256sum < "$RB_REPO/.git/config" | cut -d' ' -f1)" = "$GC_SHA" ] && echo ok)" 2okok
printf '?? ./.git/config\n' > "$RB_TASKS/rb-git.md.files"
rb_ar rollback "$RB_TASKS/rb-git.md" --yes
check "s4d '?? ./.git/config' satırı → exit 2, dosya duruyor" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)$([ -f "$RB_REPO/.git/config" ] && [ "$(sha256sum < "$RB_REPO/.git/config" | cut -d' ' -f1)" = "$GC_SHA" ] && echo ok)" 2okok

# symlink hedef atlama + ara symlink/junction depo dışı kaçış reddi
printf 'sym koru\n' > "$T/ev ç/rb-sym-hedef.txt"
RBSH_SHA="$(sha256sum < "$T/ev ç/rb-sym-hedef.txt" | cut -d' ' -f1)"
RBRW="$(cd "$RB_REPO" && { pwd -W 2>/dev/null || pwd; })"
printf '%s\n' "$BASE" > "$RB_TASKS/rb-sym.md"
printf '%s\n' "$RB_BASE" > "$RB_TASKS/rb-sym.md.base"
if node -e 'const fs=require("fs"); try{fs.symlinkSync(process.argv[1],process.argv[2],"file")}catch(_){fs.symlinkSync(process.argv[3],process.argv[2],"junction")}' "$TW/ev ç/rb-sym-hedef.txt" "$RBRW/src/sym-hedef" "$TW/ev ç" 2>/dev/null; then
  printf '?? src/sym-hedef\n' > "$RB_TASKS/rb-sym.md.files"
  rb_ar rollback "$RB_TASKS/rb-sym.md" --yes
  check "s5a hedef symlink/junction atlanır (exit 0 + stderr UYARI)" eq "$RC$(has "$ERR" 'UYARI:' && echo ok)" 0ok
  check "s5b atlanan symlink/junction ve hedefi duruyor" eq "$(node -e 'require("fs").lstatSync(process.argv[1])' "$RBRW/src/sym-hedef" 2>/dev/null && [ -f "$T/ev ç/rb-sym-hedef.txt" ] && [ "$(sha256sum < "$T/ev ç/rb-sym-hedef.txt" | cut -d' ' -f1)" = "$RBSH_SHA" ] && echo ok)" ok
  node -e 'require("fs").unlinkSync(process.argv[1])' "$RBRW/src/sym-hedef" 2>/dev/null || rm -f "$RB_REPO/src/sym-hedef" 2>/dev/null
else
  echo "SKIP: s5a/s5b hedef symlink/junction oluşturulamadı"
fi
if node -e 'require("fs").symlinkSync(process.argv[1], process.argv[2], "junction")' "$TW/ev ç" "$RBRW/src/sym-kacis" 2>/dev/null; then
  printf '?? src/sym-kacis/rb-sym-hedef.txt\n' > "$RB_TASKS/rb-sym.md.files"
  rb_ar rollback "$RB_TASKS/rb-sym.md" --yes
  check "s5c ara symlink/junction üzerinden depo dışı yol reddedilir (exit 2)" eq "$RC$(has "$ERR" 'HATA:' && echo ok)" 2ok
  check "s5d ara symlink hedefindeki dosya silinmedi" eq "$([ -f "$T/ev ç/rb-sym-hedef.txt" ] && [ "$(sha256sum < "$T/ev ç/rb-sym-hedef.txt" | cut -d' ' -f1)" = "$RBSH_SHA" ] && echo ok)" ok
  node -e 'require("fs").unlinkSync(process.argv[1])' "$RBRW/src/sym-kacis" 2>/dev/null || rm -rf "$RB_REPO/src/sym-kacis" 2>/dev/null
else
  echo "SKIP: s5c/s5d ara junction oluşturulamadı"
fi

# (e) geçerli göreli envanterle normal rollback eskisi gibi çalışır
printf 'yeni dosya\n' > "$RB_REPO/src/yeni.txt"
printf 'degisti\n' > "$RB_REPO/src/izlenen.txt"
printf 'baska gorevin dosyasi\n' > "$RB_REPO/diger.txt"
printf '%s\n' "$BASE" > "$RB_TASKS/rb-ok.md"
printf '%s\n' "$RB_BASE" > "$RB_TASKS/rb-ok.md.base"
printf '?? src/yeni.txt\n M src/izlenen.txt\n' > "$RB_TASKS/rb-ok.md.files"
rb_ar rollback "$RB_TASKS/rb-ok.md"
check "s6a geçerli envanterle kuru çalışma exit 0" eq "$RC$(has "$OUT" 'KURU ÇALIŞMA' && echo ok)" 0ok
check "s6b kuru çalışmada dosyalar ve .files henüz değişmedi" eq "$([ -f "$RB_REPO/src/yeni.txt" ] && [ "$(tr -d '\r' < "$RB_REPO/src/izlenen.txt")" = "degisti" ] && [ -f "$RB_TASKS/rb-ok.md.files" ] && echo ok)" ok
rb_ar rollback "$RB_TASKS/rb-ok.md" --yes
check "s6c geçerli envanterle rollback --yes exit 0" eq "$RC" 0
check "s6d oluşturulan silindi, izlenen geri alındı, diğer değişiklik korundu, .files silindi" eq "$([ ! -e "$RB_REPO/src/yeni.txt" ] && [ "$(tr -d '\r' < "$RB_REPO/src/izlenen.txt")" = "ilk hal" ] && [ -f "$RB_REPO/diger.txt" ] && [ ! -e "$RB_TASKS/rb-ok.md.files" ] && echo ok)" ok
printf 'crlf\n' > "$RB_REPO/src/crlf.txt"
printf '?? src/crlf.txt\r\n' > "$RB_TASKS/rb-ok.md.files"
rb_ar rollback "$RB_TASKS/rb-ok.md" --yes
check "s6e CRLF satır sonlu geçerli envanterle rollback --yes exit 0 ve dosya silindi" eq "$RC$([ ! -e "$RB_REPO/src/crlf.txt" ] && echo ok)" 0ok
printf 'tmp ok\n' > "$RB_REPO/src/tmp-ok.txt"
printf '%s\n' "$BASE" > "$AT_SUB/rb-tmp.md"
printf '%s\n' "$RB_BASE" > "$AT_SUB/rb-tmp.md.base"
printf '?? src/tmp-ok.txt\n' > "$AT_SUB/rb-tmp.md.files"
rb_ar rollback "$AT_SUB/rb-tmp.md" --yes
check "s6f /tmp/agy-tasks görev dosyasıyla depo içi göreli rollback → exit 0 ve dosya silindi" eq "$RC$([ ! -e "$RB_REPO/src/tmp-ok.txt" ] && echo ok)" 0ok
rm -f "$RB_REPO/diger.txt"

# (f) Türkçe UTF-8 dosya adları (.files üretimi + rollback) ve eski biçim/sekme reddi
FAKE_TR="$T/fake-agy-tr.sh"
cat > "$FAKE_TR" <<'EOF'
#!/usr/bin/env bash
printf 'türkçe yeni\n' > "görev ç.txt"
printf 'türkçe değişti\n' >> "src/izlenen.txt"
printf 'tamam\n'
EOF
chmod +x "$FAKE_TR"
printf '%s\nUNIQ: rb-tr %s\n' "$BASE" "$RANDOM" > "$RB_TASKS/rb-tr.md"
AGY_BIN="$FAKE_TR" rb_ar run hydrogen-low "$RB_TASKS/rb-tr.md"
check "s7a Türkçe dosya ekleyen sahte run exit 0" eq "$RC" 0
RB_TR_INV="$(cat "$RB_TASKS/rb-tr.md.files" 2>/dev/null)"
check "s7b .files kaçışsız/tırnaksız UTF-8 içerir" eq "$(has "$RB_TR_INV" '?? görev ç.txt' && has "$RB_TR_INV" ' M src/izlenen.txt' && hasnt "$RB_TR_INV" '"' && hasnt "$RB_TR_INV" '\' && echo ok)" ok
rb_ar rollback "$RB_TASKS/rb-tr.md"
check "s7c Türkçe .files ile kuru çalışma exit 0" eq "$RC$(has "$OUT" 'görev ç.txt' && has "$OUT" 'KURU ÇALIŞMA' && echo ok)" 0ok
printf 'koru\n' > "$RB_REPO/diger ç.txt"
rb_ar rollback "$RB_TASKS/rb-tr.md" --yes
check "s7d Türkçe dosya ekleyen görev sonrası rollback --yes exit 0" eq "$RC" 0
check "s7e görev ç.txt silindi, izlenen geri alındı, diger ç.txt korundu, .files silindi" eq "$([ ! -e "$RB_REPO/görev ç.txt" ] && [ "$(tr -d '\r' < "$RB_REPO/src/izlenen.txt")" = "ilk hal" ] && [ -f "$RB_REPO/diger ç.txt" ] && [ ! -e "$RB_TASKS/rb-tr.md.files" ] && echo ok)" ok
rm -f "$RB_REPO/diger ç.txt"

printf 'yalnız base\n' > "$RB_REPO/görev ç.txt"
printf '%s\n' "$BASE" > "$RB_TASKS/rb-tr-nofiles.md"
printf '%s\n' "$RB_BASE" > "$RB_TASKS/rb-tr-nofiles.md.base"
rb_ar rollback "$RB_TASKS/rb-tr-nofiles.md" --yes
check "s7f .files olmadan Türkçe dosya rollback --yes exit 0 ve dosya silindi" eq "$RC$([ ! -e "$RB_REPO/görev ç.txt" ] && echo ok)" 0ok

RB_REN_REPO="$T/repo ç ren"; RB_REN_TASKS="$RB_REN_REPO/.claude/tasks/görev ç"
mkdir -p "$RB_REN_TASKS"
git -C "$RB_REN_REPO" init -q 2>/dev/null
git -C "$RB_REN_REPO" config core.autocrlf false
printf 'yeniden adlandırma içeriği\n' > "$RB_REN_REPO/eski ç.txt"
git -C "$RB_REN_REPO" add "eski ç.txt"
git -C "$RB_REN_REPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m init
FAKE_REN="$T/fake-agy-ren.sh"
cat > "$FAKE_REN" <<'EOF'
#!/usr/bin/env bash
git mv "eski ç.txt" "yeni ç.txt" >/dev/null 2>&1
printf 'ek\n' > "ek ç.txt"
printf 'tamam\n'
EOF
chmod +x "$FAKE_REN"
printf '%s\nUNIQ: rb-ren %s\n' "$BASE" "$RANDOM" > "$RB_REN_TASKS/rb-ren.md"
OUT="$(cd "$RB_REN_REPO" && AGY_BIN="$FAKE_REN" bash "$AGY_RUN" run hydrogen-low "$RB_REN_TASKS/rb-ren.md" 2>"$T/err.txt")"; RC=$?
RB_REN_INV="$(cat "$RB_REN_TASKS/rb-ren.md.files" 2>/dev/null)"
check "s7g yeniden adlandırma + Türkçe ekleme run exit 0 ve iki yol doğru yazılır" eq "$RC$(has "$RB_REN_INV" 'R  eski ç.txt -> yeni ç.txt' && has "$RB_REN_INV" '?? ek ç.txt' && echo ok)" 0ok
OUT="$(cd "$RB_REN_REPO" && bash "$AGY_RUN" rollback "$RB_REN_TASKS/rb-ren.md" --yes 2>"$T/err.txt")"; RC=$?
check "s7h yeniden adlandırma atlanır (ATLANDI), ek ç.txt silinir, exit 0" eq "$RC$(has "$OUT" 'ATLANDI' && [ ! -e "$RB_REN_REPO/ek ç.txt" ] && [ -f "$RB_REN_REPO/yeni ç.txt" ] && echo ok)" 0ok

printf 'ilk\n' > "$RB_REPO/görev.cs"
printf '%s\n' "$BASE" > "$RB_TASKS/rb-oldfmt.md"
printf '%s\n' "$RB_BASE" > "$RB_TASKS/rb-oldfmt.md.base"
printf '?? "g\\303\\266rev.cs"\n' > "$RB_TASKS/rb-oldfmt.md.files"
rb_ar rollback "$RB_TASKS/rb-oldfmt.md" --yes
check "s8a eski biçim tırnaklı+kaçışlı satır reddedilir (exit 2) ve mesaj içerir" eq "$RC$(has "$ERR" 'eski biçim envanter; elle geri al' && echo ok)$([ -f "$RB_REPO/görev.cs" ] && echo ok)" 2okok
printf 'R  "eski\\303\\266.txt" -> "yeni\\303\\266.txt"\n' > "$RB_TASKS/rb-oldfmt.md.files"
rb_ar rollback "$RB_TASKS/rb-oldfmt.md" --yes
check "s8b eski biçim yeniden adlandırma satırı da reddedilir (exit 2)" eq "$RC$(has "$ERR" 'eski biçim envanter; elle geri al' && echo ok)" 2ok
rm -f "$RB_REPO/görev.cs"

printf '%s\n' "$BASE" > "$RB_TASKS/rb-tab.md"
printf '%s\n' "$RB_BASE" > "$RB_TASKS/rb-tab.md.base"
printf '?? src/a\tb.txt\n' > "$RB_TASKS/rb-tab.md.files"
rb_ar rollback "$RB_TASKS/rb-tab.md" --yes
check "s8c envanterde sekme içeren satır reddedilir (exit 2)" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)" 2ok

check "s8d git_porcelain_inv tab/satır-sonu yolları uyarı ile atlar, UTF-8 ve yeniden adlandırmayı korur" eq "$(
  eval "$(fnsrc git_porcelain_inv)"
  git() { printf '?? bad\t1.txt\0?? bad\n2.txt\0?? bad\r3.txt\0?? görev ç.txt\0R  yeni ç.txt\0eski ç.txt\0'; }
  gpi_out="$(git_porcelain_inv 2>"$T/gpi.err")"
  gpi_err="$(cat "$T/gpi.err")"
  [ "$gpi_out" = $'?? görev ç.txt\nR  eski ç.txt -> yeni ç.txt' ] && has "$gpi_err" 'UYARI:' && echo ok
)" ok

# (g) rollback pathspec joker, klasör ve git_porcelain_inv hata testleri
RB_G_REPO="$T/repo ç glob"; RB_G_TASKS="$RB_G_REPO/.claude/tasks/görev ç"
mkdir -p "$RB_G_TASKS" "$RB_G_REPO/src"
git -C "$RB_G_REPO" init -q 2>/dev/null
git -C "$RB_G_REPO" config core.autocrlf false
printf 'tek harf\n' > "$RB_G_REPO/m"
printf 'yildiz\n' > "$RB_G_REPO/src/dosya1.txt"
git -C "$RB_G_REPO" add m src/dosya1.txt
git -C "$RB_G_REPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m init
RB_G_BASE="$(git -C "$RB_G_REPO" rev-parse HEAD)"
printf '%s\n' "$BASE" > "$RB_G_TASKS/rb-glob.md"
printf '%s\n' "$RB_G_BASE" > "$RB_G_TASKS/rb-glob.md.base"
printf 'A  [a-z]\n' > "$RB_G_TASKS/rb-glob.md.files"
OUT="$(cd "$RB_G_REPO" && bash "$AGY_RUN" rollback "$RB_G_TASKS/rb-glob.md" --yes 2>"$T/err.txt")"; RC=$?; ERR="$(cat "$T/err.txt")"
check "s9a .files'ta '[a-z]' satırı → exit 2 ve envanterde geçersiz yol" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)" 2ok
check "s9b '[a-z]' reddi sonrası izlenen dosya index'te ve diskte kalır" eq "$([ -n "$(git -C "$RB_G_REPO" ls-files -- m)" ] && [ -z "$(git -C "$RB_G_REPO" status --short -- m)" ] && [ -f "$RB_G_REPO/m" ] && echo ok)" ok
printf '?? *.txt\n' > "$RB_G_TASKS/rb-glob.md.files"
OUT="$(cd "$RB_G_REPO" && bash "$AGY_RUN" rollback "$RB_G_TASKS/rb-glob.md" --yes 2>"$T/err.txt")"; RC=$?; ERR="$(cat "$T/err.txt")"
check "s9c .files'ta '*' içeren satır → exit 2" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)" 2ok
printf '?? src/dosya?.txt\n' > "$RB_G_TASKS/rb-glob.md.files"
OUT="$(cd "$RB_G_REPO" && bash "$AGY_RUN" rollback "$RB_G_TASKS/rb-glob.md" --yes 2>"$T/err.txt")"; RC=$?; ERR="$(cat "$T/err.txt")"
check "s9d .files'ta '?' içeren satır → exit 2, izlenen dosya duruyor" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)$([ -f "$RB_G_REPO/src/dosya1.txt" ] && echo ok)" 2okok

printf 'masum\n' > "$RB_G_REPO/src/masum.txt"
printf 'degisti\n' > "$RB_G_REPO/src/dosya1.txt"
printf '%s\n' "$BASE" > "$RB_G_TASKS/rb-dir.md"
printf '%s\n' "$RB_G_BASE" > "$RB_G_TASKS/rb-dir.md.base"
printf '?? src/masum.txt\n M src/\n' > "$RB_G_TASKS/rb-dir.md.files"
OUT="$(cd "$RB_G_REPO" && bash "$AGY_RUN" rollback "$RB_G_TASKS/rb-dir.md" --yes 2>"$T/err.txt")"; RC=$?; ERR="$(cat "$T/err.txt")"
check "s9e ' M src/' satırı → exit 2 ve envanterde geçersiz yol" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)" 2ok
check "s9f ' M src/' reddi sonrası src altındaki değişiklikler ve önceki satır duruyor" eq "$([ "$(tr -d '\r' < "$RB_G_REPO/src/dosya1.txt")" = "degisti" ] && [ -f "$RB_G_REPO/src/masum.txt" ] && echo ok)" ok
printf '?? src/masum.txt\n M src\n' > "$RB_G_TASKS/rb-dir.md.files"
OUT="$(cd "$RB_G_REPO" && bash "$AGY_RUN" rollback "$RB_G_TASKS/rb-dir.md" --yes 2>"$T/err.txt")"; RC=$?; ERR="$(cat "$T/err.txt")"
check "s9g diskte klasör olan ' M src' satırı → exit 2 ve işlem başlamadan tüm rollback reddedilir" eq "$RC$(has "$ERR" 'HATA: envanterde geçersiz yol:' && echo ok)$([ "$(tr -d '\r' < "$RB_G_REPO/src/dosya1.txt")" = "degisti" ] && [ -f "$RB_G_REPO/src/masum.txt" ] && echo ok)" 2okok

check "s9h git_porcelain_inv pipefail yokken bile git hatasında sıfır dışı döner ve boş çıktı verir" eq "$(
  eval "$(fnsrc git_porcelain_inv)"
  git() { printf '?? kismi.txt\0'; return 128; }
  gpi_out="$(git_porcelain_inv 2>/dev/null)"; gpi_rc=$?
  [ "$gpi_rc" -ne 0 ] && [ -z "$gpi_out" ] && echo ok
)" ok
check "s9i git_porcelain_inv depo dışı dizinde sıfır dışı döner" eq "$(
  eval "$(fnsrc git_porcelain_inv)"
  ( cd "$T" && GIT_CEILING_DIRECTORIES="$(dirname "$TW")" git_porcelain_inv >/dev/null 2>&1 ); [ "$?" -ne 0 ] && echo ok
)" ok
printf 'bozuk-index' > "$T/bozuk-index"
BAD_IDX="$TW/bozuk-index"
check "s9j git_porcelain_inv bozuk GIT_INDEX_FILE ile sıfır dışı döner" eq "$(
  eval "$(fnsrc git_porcelain_inv)"
  ( cd "$RB_G_REPO" && GIT_INDEX_FILE="$BAD_IDX" git_porcelain_inv >/dev/null 2>&1 ); [ "$?" -ne 0 ] && echo ok
)" ok
printf '%s\n' "$BASE" > "$RB_G_TASKS/rb-badidx.md"
printf '%s\n' "$RB_G_BASE" > "$RB_G_TASKS/rb-badidx.md.base"
OUT="$(cd "$RB_G_REPO" && GIT_INDEX_FILE="$BAD_IDX" bash "$AGY_RUN" rollback "$RB_G_TASKS/rb-badidx.md" --yes 2>"$T/err.txt")"; RC=$?; ERR="$(cat "$T/err.txt")"
check "s9k bozuk GIT_INDEX_FILE ile rollback 0 dönmez (exit 2 + hata mesajı)" eq "$([ "$RC" -ne 0 ] && [ "$RC" -eq 2 ] && has "$ERR" 'HATA:' && echo ok)" ok

RB_RUN_ERR_REPO="$T/repo ç runerr"; RB_RUN_ERR_TASKS="$RB_RUN_ERR_REPO/.claude/tasks/görev ç"
mkdir -p "$RB_RUN_ERR_TASKS"
git -C "$RB_RUN_ERR_REPO" init -q 2>/dev/null
printf 'a\n' > "$RB_RUN_ERR_REPO/a.txt"
git -C "$RB_RUN_ERR_REPO" add a.txt
git -C "$RB_RUN_ERR_REPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m init
FAKE_IDX_ERR="$T/fake-agy-idxerr.sh"
cat > "$FAKE_IDX_ERR" <<'EOF'
#!/usr/bin/env bash
printf 'bozuk-index' > .git/index
printf 'tamam\n'
EOF
chmod +x "$FAKE_IDX_ERR"
printf '%s\nUNIQ: rb-runerr %s\n' "$BASE" "$RANDOM" > "$RB_RUN_ERR_TASKS/rb-runerr.md"
OUT="$(cd "$RB_RUN_ERR_REPO" && AGY_BIN="$FAKE_IDX_ERR" bash "$AGY_RUN" run hydrogen-low "$RB_RUN_ERR_TASKS/rb-runerr.md" 2>"$T/err.txt")"; RC=$?; ERR="$(cat "$T/err.txt")"
check "s9l run sırasında git_porcelain_inv hata verirse boş .files bırakılmaz ve run 0 dönmez" eq "$([ "$RC" -ne 0 ] && [ ! -e "$RB_RUN_ERR_TASKS/rb-runerr.md.files" ] && has "$ERR" 'HATA:' && echo ok)" ok

RB_DIR_REPO="$T/repo ç yenidir"; RB_DIR_TASKS="$RB_DIR_REPO/.claude/tasks/görev ç"
mkdir -p "$RB_DIR_TASKS"
git -C "$RB_DIR_REPO" init -q 2>/dev/null
git -C "$RB_DIR_REPO" config core.autocrlf false
printf 'ilk hal\n' > "$RB_DIR_REPO/izlenen.txt"
git -C "$RB_DIR_REPO" add izlenen.txt
git -C "$RB_DIR_REPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m init
FAKE_NEWDIR="$T/fake-agy-newdir.sh"
cat > "$FAKE_NEWDIR" <<'EOF'
#!/usr/bin/env bash
printf 'degisti\n' > "izlenen.txt"
mkdir -p "yeni klasör ç"
printf 'yeni dosya\n' > "yeni klasör ç/a.txt"
printf 'tamam\n'
EOF
chmod +x "$FAKE_NEWDIR"
printf '%s\nUNIQ: rb-newdir %s\n' "$BASE" "$RANDOM" > "$RB_DIR_TASKS/rb-newdir.md"
OUT="$(cd "$RB_DIR_REPO" && AGY_BIN="$FAKE_NEWDIR" bash "$AGY_RUN" run hydrogen-low "$RB_DIR_TASKS/rb-newdir.md" 2>"$T/err.txt")"; RC=$?; ERR="$(cat "$T/err.txt")"
check "s9m yeni klasörde dosya oluşturan ve izlenen dosyayı değiştiren run exit 0" eq "$RC" 0
RB_DIR_INV="$(cat "$RB_DIR_TASKS/rb-newdir.md.files" 2>/dev/null)"
check "s9n envanter yeni klasör ç/a.txt satırını içerir, klasör satırı içermez" eq "$(has "$RB_DIR_INV" '?? yeni klasör ç/a.txt' && has "$RB_DIR_INV" ' M izlenen.txt' && ! printf '%s\n' "$RB_DIR_INV" | tr -d '\r' | grep -qE '/$' && echo ok)" ok
OUT="$(cd "$RB_DIR_REPO" && bash "$AGY_RUN" rollback "$RB_DIR_TASKS/rb-newdir.md" --yes 2>"$T/err.txt")"; RC=$?; ERR="$(cat "$T/err.txt")"
check "s9o yeni klasörlü görev sonrası rollback --yes exit 0" eq "$RC" 0
check "s9p değişen dosya geri alınır, yeni dosya silinir, .files silinir" eq "$([ "$(tr -d '\r' < "$RB_DIR_REPO/izlenen.txt")" = "ilk hal" ] && [ ! -e "$RB_DIR_REPO/yeni klasör ç/a.txt" ] && [ ! -e "$RB_DIR_TASKS/rb-newdir.md.files" ] && echo ok)" ok

# gerçek nabız dosyalarına YAZILMADI
SHA_AFTER="$(real_sha)"
check "z1 gerçek pulse.tsv/usage-log/permission-denials/attempts.tsv/agy.lock/runs değişmedi" eq "$SHA_BEFORE" "$SHA_AFTER"
check "z2 geçici nabız dosyası kullanıldı" test -s "$PULSE"

echo "TOPLAM pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
