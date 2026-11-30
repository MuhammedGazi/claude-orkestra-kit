#!/usr/bin/env bash
# test-pulse.sh: pulse.sh + pulse-report.sh (+ bench-run.sh sözdizimi/dry-run) betik testleri.
# Geçici ORCH_STATE_DIR kullanır; gerçek ~/.claude/orchestra/pulse.tsv'ye YAZMAZ (başta/sonda sha karşılaştırılır).
# Çıktı: her senaryo için PASS/FAIL; sonda `TOPLAM pass=n fail=m`; fail>0 ise exit 1.
# Kullanım: bash scripts/tests/test-pulse.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PULSE="$HERE/../pulse.sh"
REPORT="$HERE/../pulse-report.sh"
BENCH="${BENCH_RUN:-$HOME/source/repos/OrkestraKalibrasyon/tools/bench-run.sh}"
REAL_PULSE="$HOME/.claude/orchestra/pulse.tsv"
real_sha() { if [ -f "$REAL_PULSE" ]; then sha256sum "$REAL_PULSE"; else echo "yok"; fi; }
SHA_BEFORE="$(real_sha)"

pass=0; fail=0
check() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then echo "PASS: $name"; pass=$((pass+1)); else echo "FAIL: $name"; fail=$((fail+1)); fi; }
# has: tek satırlı desen → alt dizgi; çok satırlı desen (\n içeren) → gerçek ARDIŞIK satır eşleşmesi (her desen satırı ilgili satırın başıyla eşleşir).
has() {
  case "$2" in
    *$'\n'*) printf '%s\n' "$1" | HAS_PAT="$2" awk 'BEGIN { n = split(ENVIRON["HAS_PAT"], p, "\n") } { sub(/\r$/, ""); l[NR] = $0 }
      END { for (i = 1; i <= NR - n + 1; i++) { ok = 1; for (j = 1; j <= n; j++) if (index(l[i + j - 1], p[j]) != 1) { ok = 0; break }; if (ok) exit 0 }; exit 1 }' ;;
    *) printf '%s' "$1" | grep -qF -- "$2" ;;
  esac
}
hasnt() { ! has "$1" "$2"; }
eq() { [ "$1" = "$2" ]; }
not() { ! "$@"; }
check "has: ardışık çok satırlı desen eşleşir" has $'a\nb\nc' $'b\nc'
check "has: ardışık olmayan çok satırlı desen eşleşmez (grep -F VEYA hatası yok)" not has $'a\nb\nc' $'a\nc'
check "has: ilk satır var ikinci yok → eşleşmez" not has $'## 11. X\n| tablo |' $'## 11. X\n- veri yok'

T="$(mktemp -d)" || { echo "mktemp başarısız"; exit 1; }
trap 'rm -rf "$T"' EXIT
export ORCH_STATE_DIR="$T/state ç"
mkdir -p "$ORCH_STATE_DIR" "$T/cwd"
unset PULSE_FILE
TSV="$ORCH_STATE_DIR/pulse.tsv"
lines() { if [ -f "$TSV" ]; then wc -l < "$TSV" | tr -d ' '; else echo 0; fi; }

cd "$T/cwd" || exit 1

# ---------------- pulse.sh: wave ----------------
out="$(bash "$PULSE" wave start W1 10 20 2>&1)"; rc=$?
check "wave: ctx eksik exit 2" eq "$rc" 2
check "wave: ctx eksik açıklama" has "$out" "zorunlu"
check "wave: ctx eksik satır yazılmadı" eq "$(lines)" 0

out="$(bash "$PULSE" wave start W1 a 20 30 2>&1)"; rc=$?
check "wave: harfli c5 exit 2" eq "$rc" 2
check "wave: harfli c5 satır yok" eq "$(lines)" 0

out="$(bash "$PULSE" wave start W1 10 20 3x 2>&1)"; rc=$?
check "wave: harfli ctx exit 2" eq "$rc" 2
out="$(bash "$PULSE" wave start W1 10 20 30 zz 2>&1)"; rc=$?
check "wave: harfli g7 exit 2" eq "$rc" 2
out="$(bash "$PULSE" wave middle W1 10 20 30 2>&1)"; rc=$?
check "wave: geçersiz faz exit 2" eq "$rc" 2
check "wave: hiçbir geçersiz çağrı satır yazmadı" eq "$(lines)" 0

out="$(bash "$PULSE" wave start W1 10.5 ? 3000 55 --not "argon7=3" 2>&1)"; rc=$?
check "wave: geçerli (ondalık, ?) exit 0" eq "$rc" 0
check "wave: geçerli satır yazıldı (başlık+1)" eq "$(lines)" 2
row="$(tail -n 1 "$TSV")"
check "wave: not içinde c5/c7/g7/argon7" has "$row" "c5=10.5;c7=?;ctx=3000;g7=55;argon7=3"
check "wave: 25 sütun" eq "$(printf '%s' "$row" | awk -F'\t' '{print NF}')" 25
check "wave: ondalık ctx(19.) ve g7(20.) sütunlara aynen (R1)" bash -c 'bash "$1" wave start Wd 1 2 12.5 85.5 >/dev/null 2>&1 && tail -n 1 "$2" | awk -F"\t" "\$19==\"12.5\" && \$20==\"85.5\" && NF==25 {f=1} END{exit !f}"' _ "$PULSE" "$TSV"
check "wave: tamsayı ctx/g7 değişmedi, g7 yoksa ?" bash -c 'bash "$1" wave start We 1 2 7000 >/dev/null 2>&1 && tail -n 1 "$2" | awk -F"\t" "\$19==\"7000\" && \$20==\"?\" {f=1} END{exit !f}"' _ "$PULSE" "$TSV"
check "wave: ?/boş sayısal sütuna ? (pulse_num_or_q)" bash -c '. "$1"; [ "$(pulse_num_or_q 12.5)" = 12.5 ] && [ "$(pulse_num_or_q 7)" = 7 ] && [ "$(pulse_num_or_q "?")" = "?" ] && [ "$(pulse_num_or_q 1.2.3)" = "?" ] && [ "$(pulse_num_or_q .5)" = "?" ] && [ "$(pulse_num_or_q "")" = "?" ]' _ "$PULSE"

# pulse_project: worktree içinde ana deponun adı (Ek/Opus); yol boşluk + Ç içerir
GR="$T/depo ç"
mkdir -p "$GR" && git -C "$GR" init -q 2>/dev/null && git -C "$GR" -c user.name=t -c user.email=t@t.t commit -q --allow-empty -m x 2>/dev/null \
  && git -C "$GR" worktree add -q "$T/wt ç" -b wtb 2>/dev/null
mkdir -p "$T/depo ç/alt dizin" "$T/duz"
check "pulse_project: ana depo adı" bash -c '. "$1"; [ "$(pulse_project "$2")" = "depo ç" ]' _ "$PULSE" "$GR"
check "pulse_project: worktree kökü (yol argümanı) → ana depo adı" bash -c '. "$1"; [ "$(pulse_project "$2")" = "depo ç" ]' _ "$PULSE" "$T/wt ç"
check "pulse_project: worktree içinde cwd ile → ana depo adı" bash -c '. "$1"; cd "$2" && [ "$(pulse_project)" = "depo ç" ]' _ "$PULSE" "$T/wt ç"
check "pulse_project: ana depo alt dizininde cwd → ana depo adı" bash -c '. "$1"; cd "$2" && [ "$(pulse_project)" = "depo ç" ]' _ "$PULSE" "$GR/alt dizin"
check "pulse_project: depo dışı dizin → ?" bash -c '. "$1"; cd "$2" && [ "$(pulse_project)" = "?" ]' _ "$PULSE" "$T/duz"

# wave end: verdict'siz run uyarısı (pending); agy satırını elle ekle (proje ?)
now=1800000000
mk() { # ts kaynak proje seviye dalga gorev model tier cmd is_turu zorluk boyut sure exit e3 dosya ek sil token ho hs sonuc tur bulgu not
  local i out="$1"; shift
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24; do out+=$'\t'"${1:-?}"; shift || true; done
  printf '%s\n' "$out"
}
{
  mk $((now+1)) agy "?" S2 W2 W2-t1.md m hydrogen-medium run backend orta M 10 0 - 1 1 0 5 ? ? - - - -
} >> "$TSV"
out="$(bash "$PULSE" wave end W2 12 22 3500 2>&1)"; rc=$?
check "wave end: exit 0 (uyarı olsa da)" eq "$rc" 0
check "wave end: VERDICTSIZ=1 stderr" has "$out" "VERDICTSIZ=1"
check "wave end: UYARI verdict'siz" has "$out" "UYARI: verdict'siz run var"
out="$(bash "$PULSE" wave end W3 12 22 3500 2>&1)"; rc=$?
check "wave end: temiz dalga VERDICTSIZ=0 ve uyarı yok" bash -c '[ "$1" -eq 0 ] && printf %s "$2" | grep -qF "VERDICTSIZ=0" && ! printf %s "$2" | grep -qF "UYARI"' _ "$rc" "$out"

# ---------------- pulse.sh: claude ----------------
n0="$(lines)"
out="$(bash "$PULSE" claude sonnet-dev gorev1 abc 1500 2>&1)"; rc=$?
check "claude: harfli token exit 2" eq "$rc" 2
out="$(bash "$PULSE" claude sonnet-dev gorev1 100 uzun 2>&1)"; rc=$?
check "claude: harfli sure_ms exit 2" eq "$rc" 2
out="$(bash "$PULSE" claude sonnet-dev gorev1 backend orta M 2>&1)"; rc=$?
check "claude: kaymış argüman (is_turu token yerine) exit 2" eq "$rc" 2
check "claude: geçersiz çağrılar satır yazmadı" eq "$(lines)" "$n0"
n1="$(lines)"
out="$(bash "$PULSE" claude sonnet-dev gorev1 100 1500 2>&1)"; rc=$?
check "claude: geçerli exit 0" eq "$rc" 0
check "claude: sure_sn yuvarlandı (1500ms → 2)" has "$out" "sure_sn=2"
check "claude: geçerli çağrı TSV'ye tam 1 satır ekledi" eq "$(lines)" "$((n1+1))"
row="$(tail -n 1 "$TSV")"
check "claude: satır 25 sütun, kaynak=claude, model=sonnet-dev, sure_sn=2, token=100" bash -c 'printf "%s\n" "$1" | awk -F"\t" "NF==25 && \$2==\"claude\" && \$7==\"sonnet-dev\" && \$13==2 && \$19==100 {f=1} END{exit !f}"' _ "$row"
n1="$(lines)"
out="$(bash "$PULSE" claude ? gorev1 ? ? 2>&1)"; rc=$?
check "claude: ? değerleri kabul" eq "$rc" 0
check "claude: ? çağrısı satır ekledi, 25 sütun" bash -c '[ "$1" -eq "$(($2+1))" ] && tail -n 1 "$3" | awk -F"\t" "NF==25 {f=1} END{exit !f}"' _ "$(lines)" "$n1" "$TSV"
n1="$(lines)"
out="$(bash "$PULSE" claude bilinmeyen-ajan gorev1 5 5 2>&1)"; rc=$?
check "claude: bilinmeyen ajan uyarı ama yazar (exit 0)" bash -c '[ "$1" -eq 0 ] && printf %s "$2" | grep -qF "UYARI: bilinmeyen ajan"' _ "$rc" "$out"
check "claude: bilinmeyen ajan satırı gerçekten yazıldı (25 sütun)" bash -c '[ "$1" -eq "$(($2+1))" ] && tail -n 1 "$3" | awk -F"\t" "NF==25 && \$7==\"bilinmeyen-ajan\" {f=1} END{exit !f}"' _ "$(lines)" "$n1" "$TSV"

# ---------------- pulse-report.sh: fixture ----------------
rm -f "$TSV"; bash "$PULSE" wave start Wx 1 1 1 >/dev/null 2>&1; rm -f "$TSV"
{
  printf 'ts\tkaynak\tproje\tseviye\tdalga\tgorev\tmodel\ttier\tcmd\tis_turu\tzorluk\tboyut\tsure_sn\texit\texit3_sinif\tdosya\teklenen\tsilinen\ttoken\thavuz_once\thavuz_sonra\tsonuc\ttur_no\tbulgu\tnot\n'
  b=1800000000
  # --- merdiven: tA kabul, tB ret(test), tC ret(kod) ---
  mk $((b+1)) agy P S2 D1 tA.md hydrogen-medium hydrogen-medium run backend orta M 10 0 - 1 1 0 5 ? ? - - - -
  mk $((b+2)) verdict P S2 D1 tA.md hydrogen-medium hydrogen-medium verdict backend orta M - - - - - - - - - kabul 0 ? "kb;yol=merdiven"
  mk $((b+3)) agy P S2 D1 tB.md hydrogen-medium hydrogen-medium run backend orta M 10 0 - 1 1 0 5 ? ? - - - -
  mk $((b+4)) verdict P S2 D1 tB.md hydrogen-medium hydrogen-medium verdict backend orta M - - - - - - - - - ret 0 ? "kb;yol=merdiven;sinif=test"
  mk $((b+5)) agy P S2 D1 tC.md hydrogen-medium hydrogen-medium run backend orta M 10 0 - 1 1 0 5 ? ? - - - -
  mk $((b+6)) verdict P S2 D1 tC.md hydrogen-medium hydrogen-medium verdict backend orta M - - - - - - - - - ret 0 ? "kb;yol=merdiven;sinif=kod"
  # --- orkestra: tD (xhigh_neden, kabul), tE (duzeltme), tF (verdict'siz, dalga D2 → orkestra) ---
  mk $((b+7)) agy P S2 D2 tD.md hydrogen-xhigh hydrogen-xhigh run backend zor L 10 0 - 1 1 0 5 ? ? - - - "xhigh_neden=kritik"
  mk $((b+8)) verdict P S2 D2 tD.md hydrogen-xhigh hydrogen-xhigh verdict backend zor L - - - - - - - - - kabul 0 ? "yol=orkestra"
  mk $((b+9)) agy P S2 D2 tE.md hydrogen-medium hydrogen-medium run backend orta M 10 0 - 1 1 0 5 ? ? - - - -
  mk $((b+10)) verdict P S2 D2 tE.md hydrogen-medium hydrogen-medium verdict backend orta M - - - - - - - - - duzeltme 0 ? "yol=orkestra"
  mk $((b+11)) agy P S2 D2 tF.md hydrogen-medium hydrogen-medium run backend orta M 10 0 - 1 1 0 5 ? ? - - - -
  # --- inceleme: rv1 (argon-high 5/3/2 kacak=1 kabul), rv2 (argon-high 4/1/3 kacak=2 ret), rv3 (consult+review, yol=orkestra, hydrogen-xhigh 2/2/0) ---
  mk $((b+12)) agy P S2 D3 rv1.md argon-high argon-high consult review orta M 10 0 - - - - 5 ? ? - - - -
  mk $((b+13)) verdict P S2 D3 rv1.md argon-high argon-high verdict review orta M - - - - - - - - - kabul 0 5/3/2 "yol=inceleme;kacak=1"
  mk $((b+14)) agy P S2 D3 rv2.md argon-high argon-high consult review orta M 10 0 - - - - 5 ? ? - - - -
  mk $((b+15)) verdict P S2 D3 rv2.md argon-high argon-high verdict review orta M - - - - - - - - - ret 0 4/1/3 "yol=inceleme;kacak=2;sinif=?"
  mk $((b+16)) agy P S2 D3 rv3.md hydrogen-xhigh hydrogen-xhigh consult review orta M 10 0 - - - - 5 ? ? - - - -
  mk $((b+17)) verdict P S2 D3 rv3.md hydrogen-xhigh hydrogen-xhigh verdict review orta M - - - - - - - - - kabul 0 2/2/0 "yol=orkestra"
  # --- test satırı: sayılmamalı ---
  mk $((b+18)) verdict P S2 D1 tZ.md hydrogen-medium hydrogen-medium verdict backend orta M - - - - - - - - - kabul 0 ? "test;yol=merdiven"
} >> "$TSV"

R="$("$REPORT" 2>&1)"; rc=$?
check "report: exit 0" eq "$rc" 0
check "report: mevcut başlık 1 korunur (tüm yollar)" has "$R" "## 1. model × tier (tüm yollar)"
check "report: mevcut başlık 2 (tüm yollar)" has "$R" "## 2. iş_turu × model (tüm yollar)"
check "report: mevcut başlık 3 (tüm yollar)" has "$R" "## 3. zorluk × tier"
check "report: mevcut başlık 9 (tüm yollar)" has "$R" "## 9. Seviye kırılımı (tüm yollar)"
check "report: başlık 4-8 değişmedi" bash -c 'printf %s "$1" | grep -qF "## 4. Claude alt ajanları" && printf %s "$1" | grep -qF "## 8. Yönlendirme önerileri"' _ "$R"
check "report: bölüm 10 var" has "$R" "## 10. Kabul — yol bazında (tüm yollar)"
check "report: 10 merdiven n=3 kabul=1 ret=2 ilk tur 33%" has "$R" "| merdiven | 3 (n<5) | 1 | 2 | 0 | 33% (1/3) (n<5) |"
check "report: 10 orkestra n=3 kabul=2 duzeltme=1" has "$R" "| orkestra | 3 (n<5) | 2 | 0 | 1 | 67% (2/3) (n<5) |"
check "report: 10 inceleme n=2 kabul=1 ret=1" has "$R" "| inceleme | 2 (n<5) | 1 | 1 | 0 | 50% (1/2) (n<5) |"
check "report: test satırı sayılmadı (merdiven n=3)" hasnt "$R" "| merdiven | 4"
check "report: bölüm 11 var" has "$R" "## 11. İnceleme isabeti"
check "report: 11 argon-high n=2 b=9 k=4 r=5 44% kaçak 3" has "$R" "| argon-high | 2 (n<5) | 9 | 4 | 5 | 44% (4/9) | 3 |"
check "report: 11 hydrogen-xhigh (consult+review, yol=orkestra)" has "$R" "| hydrogen-xhigh | 1 (n<5) | 2 | 2 | 0 | 100% (2/2) (n<5) | 0 |"
check "report: bölüm 12 var" has "$R" "## 12. Yükseltme ve başarısızlık"
check "report: 12 ret sınıfı n=3 test=1 kod=1 ?=1" bash -c 'printf %s "$1" | grep -F "ret sınıfı (n=3)" | grep -qF "test=1" && printf %s "$1" | grep -F "ret sınıfı (n=3)" | grep -qF "kod=1" && printf %s "$1" | grep -F "ret sınıfı (n=3)" | grep -qF "?=1"' _ "$R"
check "report: 12 xhigh_neden run=1 görev=1 kabul 100%" has "$R" "xhigh_neden taşıyan run: 1 (görev 1; verdict'li 1, son verdict kabul 100% (1/1)"
check "report: 6 verdict'siz yol bazında (tF → orkestra 1/3)" has "$R" "yol bazında verdict'siz/run:"
check "report: 6 orkestra verdict'siz 1/3" has "$R" "orkestra 1/3"
check "report: 6 merdiven verdict'siz 0/3" has "$R" "merdiven 0/3"

# --yol merdiven
RM="$("$REPORT" --yol merdiven 2>&1)"; rc=$?
check "report --yol: exit 0" eq "$rc" 0
check "report --yol: başlıkta yol=merdiven" has "$RM" "| yol=merdiven"
check "report --yol: yalnız merdiven agy satırları (agy: 3)" has "$RM" "agy: 3 |"
check "report --yol: yalnız merdiven verdict'leri (verdict: 3)" has "$RM" "verdict: 3 |"
check "report --yol: 10'da orkestra yok" hasnt "$RM" "| orkestra |"
check "report --yol: 10'da merdiven n=3" has "$RM" "| merdiven | 3 (n<5) | 1 | 2 | 0 |"
check "report --yol: 11 veri yok" has "$RM" "## 11. İnceleme isabeti"$'\n'"- veri yok"
check "report --yol: başlık (yol=merdiven)" has "$RM" "## 1. model × tier (yol=merdiven)"
RB="$("$REPORT" --yol yanlis 2>&1)"; rc=$?
check "report --yol: geçersiz yol exit 2" eq "$rc" 2
YC="(dalga toplamı; yol süzgeci uygulanmaz, yorumlarken dikkat)"
check "report --yol: 7. bölüm başlığında maliyet notu (R5)" has "$RM" "## 7. Dalga maliyeti (Claude Δ, kabul edilen görev başına) $YC"
check "report --yol: 9. bölüm başlığında maliyet notu (R5)" has "$RM" "## 9. Seviye kırılımı (yol=merdiven) $YC"
check "report: --yol yokken maliyet notu yok (R5)" hasnt "$R" "$YC"
check "report: --yol hizli geçerli (enum)" bash -c '"$1" --yol hizli >/dev/null 2>&1' _ "$REPORT"

# ---- --yol ab-flash / ab-hydrogen (ayrı PULSE_FILE; ana fixture'a dokunmaz) ----
ABF="$T/ab-pulse.tsv"
{
  printf 'ts\tkaynak\tproje\tseviye\tdalga\tgorev\tmodel\ttier\tcmd\tis_turu\tzorluk\tboyut\tsure_sn\texit\texit3_sinif\tdosya\teklenen\tsilinen\ttoken\thavuz_once\thavuz_sonra\tsonuc\ttur_no\tbulgu\tnot\n'
  mk 1800000001 agy P S2 DA abf1.md flash-high flash-high run backend orta M 10 0 - 1 1 0 5 ? ? - - - -
  mk 1800000002 verdict P S2 DA abf1.md flash-high flash-high verdict backend orta M - - - - - - - - - kabul 0 ? "yol=ab-flash"
  mk 1800000003 agy P S2 DA abf2.md flash-high flash-high run backend orta M 10 0 - 1 1 0 5 ? ? - - - -
  mk 1800000004 verdict P S2 DA abf2.md flash-high flash-high verdict backend orta M - - - - - - - - - ret 0 ? "yol=ab-flash;sinif=kod"
  mk 1800000005 agy P S2 DB abh1.md hydrogen-medium hydrogen-medium run backend orta M 10 0 - 1 1 0 5 ? ? - - - -
  mk 1800000006 verdict P S2 DB abh1.md hydrogen-medium hydrogen-medium verdict backend orta M - - - - - - - - - kabul 0 ? "yol=ab-hydrogen"
} > "$ABF"
RAF="$(PULSE_FILE="$ABF" "$REPORT" --kisa --yol ab-flash 2>&1)"; rc=$?
check "report --yol ab-flash: exit 0" eq "$rc" 0
check "report --yol ab-flash: başlıkta yol=ab-flash" has "$RAF" "| yol=ab-flash"
check "report --yol ab-flash: yalnız ab-flash satırları (agy: 2, verdict: 2)" has "$RAF" "agy: 2 | verdict: 2 |"
check "report --yol ab-flash: 10'da ab-hydrogen yok" hasnt "$RAF" "| ab-hydrogen |"
RAH="$(PULSE_FILE="$ABF" "$REPORT" --yol ab-hydrogen 2>&1)"; rc=$?
check "report --yol ab-hydrogen: exit 0" eq "$rc" 0
check "report --yol ab-hydrogen: yalnız ab-hydrogen satırları (agy: 1, verdict: 1)" has "$RAH" "agy: 1 | verdict: 1 |"
check "report --yol: geçersiz ab-yanlis hâlâ reddedilir (exit 2)" bash -c '"$1" --yol ab-yanlis >/dev/null 2>&1; [ $? -eq 2 ]' _ "$REPORT"

# ---- F2 fixture: --since/--proje (R2), çok yollu görev (R3), swarm (R4), hizli ----
b2=1800000000; old=1700000000
{
  # R2: P2/X.md: yeni dönemde xhigh run + kabul; ESKİ ret verdict'i dosyada SONRA gelir (süzgeçsiz son verdict=ret olurdu)
  mk $((b2+100)) agy P2 S2 DX X.md hydrogen-xhigh hydrogen-xhigh run backend zor L 10 0 - 1 1 0 5 ? ? - - - "xhigh_neden=kritik"
  mk $((b2+101)) verdict P2 S2 DX X.md hydrogen-xhigh hydrogen-xhigh verdict backend zor L - - - - - - - - - kabul 0 ? "yol=orkestra"
  mk $((old+1)) verdict P2 S2 DX X.md hydrogen-xhigh hydrogen-xhigh verdict backend zor L - - - - - - - - - ret 0 ? "yol=orkestra;sinif=kod"
  # R3: P3/M.md çok yollu (orkestra → merdiven); P3/N.md: orkestra, sonra yol=? (? ezmemeli)
  mk $((b2+200)) agy P3 S2 DM M.md hydrogen-medium hydrogen-medium run backend orta M 10 0 - 1 1 0 5 ? ? - - - -
  mk $((b2+201)) verdict P3 S2 DM M.md hydrogen-medium hydrogen-medium verdict backend orta M - - - - - - - - - ret 0 ? "yol=orkestra;sinif=test"
  mk $((b2+202)) verdict P3 S2 DM M.md hydrogen-medium hydrogen-medium verdict backend orta M - - - - - - - - - kabul 1 ? "yol=merdiven"
  mk $((b2+210)) agy P3 S2 DN N.md hydrogen-medium hydrogen-medium run backend orta M 10 0 - 1 1 0 5 ? ? - - - -
  mk $((b2+211)) verdict P3 S2 DN N.md hydrogen-medium hydrogen-medium verdict backend orta M - - - - - - - - - kabul 0 ? "yol=orkestra"
  mk $((b2+212)) verdict P3 S2 DN N.md hydrogen-medium hydrogen-medium verdict backend orta M - - - - - - - - - duzeltme 1 ? "kb"
  # R4: P4/S.md verdict'siz swarm (dalga ?); P4/H.md hizli verdict
  mk $((b2+300)) agy P4 S2 ? S.md hydrogen-medium hydrogen-medium swarm backend orta M 10 0 - 1 1 0 5 ? ? - - - -
  mk $((b2+310)) agy P4 S2 DH H.md hydrogen-medium hydrogen-medium run backend orta M 10 0 - 1 1 0 5 ? ? - - - -
  mk $((b2+311)) verdict P4 S2 DH H.md hydrogen-medium hydrogen-medium verdict backend orta M - - - - - - - - - kabul 0 ? "yol=hizli"
} > "$T/f2.tsv"
cp "$TSV" "$T/pulse.keep"; cat "$T/f2.tsv" >> "$TSV"
# R2: --since ve --proje pass 1'e de uygulanır
R2S="$("$REPORT" --proje P2 --since 2027-01-01 2>&1)"; R2N="$("$REPORT" --proje P2 2>&1)"
check "report R2: --since ile eski ret verdict'i xhigh son-verdict hesabına sızmaz (kabul 100%)" has "$R2S" "xhigh_neden taşıyan run: 1 (görev 1; verdict'li 1, son verdict kabul 100% (1/1)"
check "report R2: süzgeçsiz aynı veri ret son verdict'i gösterir (fixture ayırt edici)" has "$R2N" "son verdict kabul 0% (0/1)"
# R3: çok yollu görev; ? gerçek yolu ezmez; --yol eşleşmesi
R3="$("$REPORT" --proje P3 2>&1)"
check "report R3: bölüm 10 altında 'çok yollu görev: 1'" has "$R3" "- çok yollu görev: 1 "
check "report R3: çok yolu olmayan veride not yok" hasnt "$R2N" "çok yollu görev"
R3M="$("$REPORT" --proje P3 --yol merdiven 2>&1)"; R3O="$("$REPORT" --proje P3 --yol orkestra 2>&1)"; R3Q="$("$REPORT" --proje P3 --yol '?' 2>&1)"
check "report R3: M.md son verdict yolu merdiven → --yol merdiven agy: 1" has "$R3M" "agy: 1 |"
check "report R3: --yol orkestra yalnız N.md (yol=? ezmedi) agy: 1" has "$R3O" "agy: 1 |"
check "report R3: --yol ? hiçbir agy satırı almaz agy: 0" has "$R3Q" "agy: 0 |"
# R4: swarm satırı verdict'siz --yol swarm'a girer, --yol ?'e girmez
R4S="$("$REPORT" --proje P4 --yol swarm 2>&1)"; R4Q="$("$REPORT" --proje P4 --yol '?' 2>&1)"
check "report R4: --yol swarm verdict'siz swarm satırını içerir (agy: 1)" has "$R4S" "agy: 1 |"
check "report R4: --yol ? swarm satırını içermez (agy: 0)" has "$R4Q" "agy: 0 |"
R4H="$("$REPORT" --proje P4 --yol hizli 2>&1)"
check "report hizli: --yol hizli verdict: 1 ve agy: 1" bash -c 'printf %s "$1" | grep -qF "verdict: 1 |" && printf %s "$1" | grep -qF "agy: 1 |"' _ "$R4H"
cp "$T/pulse.keep" "$TSV"

# --kisa: 10-12 hâlâ var, 7-9 yok
RK="$("$REPORT" --kisa 2>&1)"
check "report --kisa: 10-12 var" bash -c 'printf %s "$1" | grep -qF "## 10." && printf %s "$1" | grep -qF "## 11." && printf %s "$1" | grep -qF "## 12."' _ "$RK"
check "report --kisa: 7-9 yok" bash -c '! printf %s "$1" | grep -qE "^## [789]\."' _ "$RK"

# veri yok durumu (yalnız wave satırı)
rm -f "$TSV"; bash "$PULSE" wave start Wy 1 2 3 >/dev/null 2>&1
RE="$("$REPORT" 2>&1)"; rc=$?
check "report: verdict'siz veriyle exit 0" eq "$rc" 0
check "report: 10 veri yok" has "$RE" "| veri yok |"
check "report: 11 veri yok" has "$RE" "## 11. İnceleme isabeti"$'\n'"- veri yok"
check "report: 12 veri yok (ret sınıfı ve xhigh)" bash -c 'printf %s "$1" | grep -qF "ret sınıfı: veri yok" && printf %s "$1" | grep -qF "xhigh_neden taşıyan run: veri yok"' _ "$RE"

# ---------------- bench-run.sh ----------------
if [ -f "$BENCH" ]; then
  check "bench-run: bash -n temiz" bash -n "$BENCH"
  check "bench-run: verdict'e --yol merdiven ve --tier" bash -c 'grep -q -- "--yol merdiven --tier" "$1"' _ "$BENCH"
  check "bench-run: ret'e --sinif (classify_ret)" bash -c 'grep -q "classify_ret" "$1" && grep -q -- "--sinif" "$1"' _ "$BENCH"
  check "bench-run: gerçek verdict --not'unda tekrarlı tier= yok (R3)" bash -c '! grep -qF -- "--not \"kb;tier=" "$1"' _ "$BENCH"
  # classify_ret: fonksiyon betikten çıkarılıp yalnız o çalıştırılır (R1 SIGPIPE, R2 exit 3)
  CR_SRC="$T/classify_ret.sh"; { echo "set -o pipefail"; sed -n '/^classify_ret() {/,/^}/p' "$BENCH"; } > "$CR_SRC"
  big="error CS0001: x"; big+=$'\n'"$(head -c 120000 /dev/zero | tr '\0' 'a')"
  check "bench classify_ret: exit 3 + sinif=PERM_DENIED → izin" bash -c '. "$1"; [ "$(classify_ret 3 "" 0 "AGY_SONUC exit=3 sinif=PERM_DENIED sure=1 out=x")" = izin ]' _ "$CR_SRC"
  check "bench classify_ret: exit 3 PERM_DENIED değil + derleme hatası → kod (R2)" bash -c '. "$1"; [ "$(classify_ret 3 "error CS0103: x" 0 "AGY_SONUC exit=3 sinif=- sure=1 out=x")" = kod ]' _ "$CR_SRC"
  check "bench classify_ret: exit 3 sonuç satırı yok + test kaldı → test (R2)" bash -c '. "$1"; [ "$(classify_ret 3 "" 4)" = test ]' _ "$CR_SRC"
  check "bench classify_ret: exit 3 belirsiz ve ipucu yok → ?" bash -c '. "$1"; [ "$(classify_ret 3 "" 0 "")" = "?" ]' _ "$CR_SRC"
  check "bench classify_ret: exit 1 → ortam" bash -c '. "$1"; [ "$(classify_ret 1 "" 0 "")" = ortam ]' _ "$CR_SRC"
  check "bench classify_ret: >64 KiB çıktıda başta derleme hatası pipefail altında kod (R1)" bash -c '. "$1"; [ "$(classify_ret 0 "$2" 0 "")" = kod ]' _ "$CR_SRC" "$big"
  BREPO="$(dirname "$(dirname "$BENCH")")"
  if git -C "$BREPO" rev-parse --show-toplevel >/dev/null 2>&1; then
    SKIPLOG="$BREPO/kb-sonuc/bench-skip.log"
    skip_state() { if [ -f "$SKIPLOG" ]; then sha256sum "$SKIPLOG"; else echo yok; fi; }
    skip_before="$(skip_state)"
    bout="$(cd "$BREPO" && KB_HIDDEN="$T/h" KB_TASKS="$T/t" bash "$BENCH" --dry-run ladder T1 --skip flash-low,flash-medium 2>&1)"; brc=$?
    check "bench-run: --skip SKIP satırı (flash-low)" has "$bout" "SKIP tier=flash-low neden=--skip"
    check "bench-run: --skip SKIP satırı (flash-medium)" has "$bout" "SKIP tier=flash-medium neden=--skip"
    check "bench-run: dry-run verdict satırında --yol/--tier" has "$bout" '--yol merdiven --tier'
    check "bench-run: --dry-run çıkış kodu 0 (R5)" eq "$brc" 0
    check "bench-run: dry-run kb-sonuc/bench-skip.log'a dokunmadı (dosya yok/sha aynı)" eq "$skip_before" "$(skip_state)"
  else
    echo "ATLANDI: bench-run dry-run (git deposu yok)"
  fi
else
  echo "FAIL: bench-run.sh bulunamadı: $BENCH"; fail=$((fail+1))
fi
check "bash -n pulse.sh" bash -n "$PULSE"
check "bash -n pulse-report.sh" bash -n "$REPORT"

# ---------------- gerçek nabız dosyası değişmemeli ----------------
check "gerçek pulse.tsv sha değişmedi" eq "$SHA_BEFORE" "$(real_sha)"

echo "TOPLAM pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
