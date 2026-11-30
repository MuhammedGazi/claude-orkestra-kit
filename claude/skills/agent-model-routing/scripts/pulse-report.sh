#!/usr/bin/env bash
# pulse-report.sh: pulse.tsv'den Markdown özet rapor (yalnızca bash + awk; python yok).
#
# Kullanım:
#   pulse-report.sh [--since YYYY-MM-DD] [--proje ad] [--seviye Sx] [--yol ad] [--kisa] [--out dosya]
#   pulse-report.sh --import-usage-log     # usage-log.tsv satırlarını BİR KEZ `agy` satırı olarak aktarır
#
#   --yol    yalnız bu yolun verdict/agy satırları (orkestra|merdiven|swarm|inceleme|plan|tarama|altyapi|hizli|ab-flash|ab-hydrogen|?); yol, verdict `not`
#            içindeki `yol=`; agy satırı: görevin verdict'i, yoksa cmd=swarm → swarm, yoksa run için dalga verdict'i, yoksa ?.
#            claude/quota/wave süzülmez (7/9 maliyeti dalga toplamıdır; başlığında not var).
#   --kisa   1-6 + 10-12. bölümler; varsayılan 12 bölüm
#   --out    raporu dosyaya yaz (varsayılan: stdout). Öneri: ~/.claude/orchestra-analiz/nabiz-<tarih>.md
#
# Bölümler: 1 model×tier · 2 iş_turu×model · 3 zorluk×tier · 4 Claude alt ajanları · 5 kota ·
#           6 uyarılar · 7 dalga maliyeti · 8 yönlendirme önerileri (routing.tsv'yi DEĞİŞTİRMEZ) · 9 seviye kırılımı ·
#           10 kabul yol bazında · 11 inceleme isabeti · 12 yükseltme ve başarısızlık (10-12 her zaman sonda)
# `not` alanı `test` olan satırlar süzülür. n<5 hücreler "(n<5)" ile işaretlenir.
# Kaynak: ~/.claude/orchestra/pulse.tsv (şema: pulse.sh başlığı), routing.tsv, usage-log.tsv (yalnızca import).
set -uo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
. "$DIR/pulse.sh"
ROUTING="$PULSE_STATE_DIR/routing.tsv"
UL="$PULSE_STATE_DIR/usage-log.tsv"

die() { echo "HATA: $*" >&2; exit 2; }
prog=""; tmp=""
trap 'rm -f "$prog" "$tmp"' EXIT   # awk/mktemp hatasında ya da sinyalde geçici dosya kalmasın
since=""; proje=""; seviye=""; yol=""; out=""; import=0; maxsec=9
while [ $# -gt 0 ]; do
  case "$1" in
    --yol)    yol="${2:-}"; shift 2 || die "--yol değeri eksik"
              case "$yol" in orkestra|merdiven|swarm|inceleme|plan|tarama|altyapi|hizli|ab-flash|ab-hydrogen|"?") ;; *) die "--yol orkestra|merdiven|swarm|inceleme|plan|tarama|altyapi|hizli|ab-flash|ab-hydrogen|? olmalı: $yol" ;; esac ;;
    --since)  since="${2:-}"; shift 2 || die "--since değeri eksik" ;;
    --proje)  proje="${2:-}"; shift 2 || die "--proje değeri eksik" ;;
    --seviye) seviye="${2:-}"; shift 2 || die "--seviye değeri eksik" ;;
    --out)    out="${2:-}"; shift 2 || die "--out değeri eksik" ;;
    --kisa)   maxsec=6; shift ;;
    --import-usage-log) import=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) die "Bilinmeyen argüman: $1 (bkz. --help)" ;;
  esac
done

# ---------- usage-log.tsv → pulse.tsv (tek seferlik; anahtar eşleşmesiyle tekrar aktarmaz) ----------
if [ "$import" -eq 1 ]; then
  [ -f "$UL" ] || die "usage-log.tsv yok: $UL"
  pulse_init || die "pulse.tsv oluşturulamadı"
  tmp="$(mktemp)" || die "geçici dosya oluşturulamadı"
  # Anahtar: ts+cmd+tier+görev (boş alan "?" olarak normalize edilir; pulse'ta da aynı biçim). Yeni agy-run.sh aynı çağrıyı
  # hem usage-log'a hem pulse'a yazdığı için (ts = çağrı başlangıcı, aynı) sonradan çalıştırılan import da çift saymaz.
  # Yollar -v ile değil dosya işleneni olarak verilir (backslash yorumlanmaz): önce pulse.tsv, sonra usage-log.tsv.
  if ! awk -F'\t' -v OFS='\t' '
    function nz(x) { sub(/\r$/, "", x); return (x == "") ? "?" : x }
    FNR == NR { if ($2 == "agy") seen[nz($1) SUBSEP nz($9) SUBSEP nz($8) SUBSEP nz($6)] = 1; next }
    FNR == 1 { next }
    ($2 == "run" || $2 == "consult") && $1 ~ /^[0-9]+$/ {
      key = nz($1) SUBSEP nz($2) SUBSEP nz($3) SUBSEP nz($8)
      if (key in seen) next
      seen[key] = 1
      e3 = "-"; if ($7 == "3") e3 = (nz($9) == "PERMISSION") ? "PERM_DENIED" : "?"
      d = ($2 == "consult") ? "-" : "?"
      print nz($1), "agy", "?", "?", "?", nz($8), nz($4), nz($3), nz($2), "?", "?", "?", nz($5), nz($7), e3, d, d, d, "?", "?", "?", "-", "-", "-", "import"
    }' "$PULSE_FILE" "$UL" > "$tmp"; then
    rm -f "$tmp"; die "import başarısız (awk hatası); pulse.tsv değiştirilmedi"
  fi
  n="$(wc -l < "$tmp" | tr -d ' ')"
  if [ "$n" -gt 0 ]; then cat "$tmp" >> "$PULSE_FILE" || { rm -f "$tmp"; die "pulse.tsv'ye eklenemedi"; }; fi
  rm -f "$tmp"
  echo "aktarılan: $n satır (usage-log.tsv → pulse.tsv, not=import)"
  exit 0
fi

[ -s "$PULSE_FILE" ] || die "pulse.tsv yok ya da boş: $PULSE_FILE"
since_ts=0
if [ -n "$since" ]; then
  printf '%s' "$since" | grep -q -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' || die "--since YYYY-MM-DD biçiminde olmalı"
  since_ts="$(date -u -d "$since 00:00:00" +%s 2>/dev/null)" || die "--since tarihi çözülemedi: $since"
fi

report() {
  local files=() rc   # prog global: EXIT trap geçici dosyayı siler
  [ -f "$ROUTING" ] && files+=("$ROUTING")
  files+=("$PULSE_FILE" "$PULSE_FILE")   # pulse.tsv İKİ kez: 1. geçiş görev→yol/son verdict haritası, 2. geçiş rapor
  # Program geçici dosyaya yazılır (awk -f /dev/stdin bazı Windows awk sürümlerinde çalışmaz)
  prog="$(mktemp)" || return 1
  cat > "$prog" <<'AWK'
function isnum(x) { return x ~ /^-?[0-9]+(\.[0-9]+)?$/ }
function tokval(x,   a) {
  if (x ~ /^[0-9]+$/) return x + 0
  if (x ~ /^[0-9?]+\/[0-9?]+\/[0-9?]+$/) {
    split(x, a, "/")
    if (a[1] ~ /^[0-9]+$/ && a[2] ~ /^[0-9]+$/) return a[1] + a[2] + ((a[3] ~ /^[0-9]+$/) ? a[3] : 0)
  }
  return -1
}
function fam(m) { sub(/-(xhigh|high|medium|low)$/, "", m); return m }
function acc(a, b) {
  if (b < 1) return "-"
  return sprintf("%d%% (%d/%d)", a * 100 / b + 0.5, a, b) ((b < 5) ? " (n<5)" : "")
}
function nn(n) { return n ((n < 5) ? " (n<5)" : "") }
function f1(x) { return (x < 0) ? "-" : sprintf("%.1f", x) }
function f0(x) { return (x < 0) ? "-" : sprintf("%d", x + 0.5) }
function sortdesc(cnt, ord,   k, m, i, j, t) {
  m = 0; split("", ord)
  for (k in cnt) { m++; ord[m] = k }
  for (i = 2; i <= m; i++) {
    t = ord[i]; j = i - 1
    while (j >= 1 && (cnt[ord[j]] < cnt[t] || (cnt[ord[j]] == cnt[t] && ord[j] > t))) { ord[j + 1] = ord[j]; j-- }
    ord[j + 1] = t
  }
  return m
}
function median(arr, key, n,   i, j, t, tmp) {
  if (n < 1) return -1
  for (i = 1; i <= n; i++) tmp[i] = arr[key, i] + 0
  for (i = 2; i <= n; i++) { t = tmp[i]; j = i - 1; while (j >= 1 && tmp[j] > t) { tmp[j + 1] = tmp[j]; j-- }; tmp[j + 1] = t }
  if (n % 2) return tmp[(n + 1) / 2]
  return (tmp[n / 2] + tmp[n / 2 + 1]) / 2
}
# UTC (--since de UTC gece yarısı); bozuk/boş ts için "?"
function ymd(ts,   c, p) {
  if (ts !~ /^[0-9]+$/) return "?"
  c = "date -u -d @" ts " +%m-%d_%H:%M"; p = ""; c | getline p; close(c)
  return (p == "") ? "?" : p
}
function trim(x) { gsub(/^[ \t\r]+|[ \t\r]+$/, "", x); return x }
function kv(s, key,   n, a, i, p) {
  n = split(s, a, ";")
  for (i = 1; i <= n; i++) { p = index(a[i], "="); if (p > 0 && trim(substr(a[i], 1, p - 1)) == key) return trim(substr(a[i], p + 1)) }
  return "?"
}
function costof(t) {
  if (COSTMODE == "token") return (ttn[t] > 0) ? tts[t] / ttn[t] : -1
  if (COSTMODE == "havuz") return (thn[t] > 0) ? ths[t] / thn[t] : -1
  return (tsn_[t] > 0) ? tss[t] / tsn_[t] : -1
}
function hdr(n, title) { print "## " n ". " title }
# agy satırının yolu (--yol süzgeci ve bölüm 6 için TEK kural): görevin gerçek verdict yolu; yoksa cmd=swarm → swarm;
# yoksa cmd=run için aynı dalganın verdict yolu (dalga bilinmiyorsa çıkarım yok); yoksa "?"
function yolof(proj, gorev, cmd, dalga,   pk, dk) {
  pk = proj SUBSEP gorev
  if ((pk in vyol) && vyol[pk] != "?") return vyol[pk]
  if (cmd == "swarm") return "swarm"
  dk = proj SUBSEP dalga
  if (cmd == "run" && dalga != "?" && dalga != "-" && (dk in vdal)) return vdal[dk]
  return "?"
}

BEGIN {
  OFS = "\t"; ncell = 0
  # tipsiz dizileri önceden dizi yap (boş veriyle sortdesc/for-in güvenli olsun)
  split("", n1); split("", n2); split("", n3); split("", n9); split("", cn); split("", rcn); split("", rca)
  split("", skc); split("", sd7); split("", sd_tok); split("", wr_tok); split("", wk); split("", rep3)
  split("", ev_n); split("", ev_txt); split("", vn1); split("", rcnt); split("", runkey); split("", hasverdict)
  split("", vyol); split("", vlast); split("", vdal); split("", aconsult); split("", yn); split("", yk); split("", yr)
  split("", yd); split("", yn0); split("", yk0); split("", ri_n); split("", ri_nb); split("", ri_b); split("", ri_k)
  split("", ri_r); split("", ri_kac); split("", sinifn); split("", rundal); split("", runcmd); split("", xkeys); split("", multi); nmulti = 0
}

# ---- routing.tsv ----
FILENAME == RF {
  if (FNR == 1 || $1 == "seviye") next
  if (NF < 5) next
  rkey = $2 SUBSEP $3
  if ($1 == "*") { rstar[rkey] = $4; rstarchain[rkey] = $5 }
  else if (SEV != "" && $1 == SEV) { rsev[rkey] = $4; rsevchain[rkey] = $5 }
  if (!(rkey in rseen)) { rseen[rkey] = 1; ncell++; rcells[ncell] = rkey }
  next
}

# ---- pulse.tsv: geçiş sayacı (routing dışındaki ilk dosya 1. geçiş, ikincisi 2. geçiş) ----
FILENAME != RF && FNR == 1 { pass++ }

# ---- 1. geçiş: görev → yol (verdict not'undaki yol=), son verdict sonucu, dalga → yol, consult görevleri ----
pass == 1 {
  if (FNR == 1 || NF < 25) next
  p_n25 = $25; sub(/\r$/, "", p_n25)
  if (p_n25 ~ /(^|[ ;])test([ ;]|$)/) next
  # 2. geçişle aynı --since/--proje/--seviye süzgeçleri (elenen satırlar haritalara sızmasın); --yol burada uygulanmaz
  if ($1 + 0 < SINCE) next
  if (PROJE != "" && $3 != PROJE) next
  if (SEV != "" && $4 != SEV) next
  pk = $3 SUBSEP $6
  if ($2 == "verdict") {
    y1 = kv(p_n25, "yol")
    # gerçek yol "?" ile ezilmez; iki farklı gerçek yol çakışırsa sonuncusu kullanılır ve çok yollu görev sayılır
    if (y1 != "?" && (pk in vyol) && vyol[pk] != "?" && vyol[pk] != y1 && !(pk in multi)) { multi[pk] = 1; nmulti++ }
    if (y1 != "?" || !(pk in vyol)) vyol[pk] = y1
    dk = $3 SUBSEP $5
    if (y1 != "?" || !(dk in vdal)) vdal[dk] = y1
    vlast[pk] = $22
  }
  else if ($2 == "agy" && $9 == "consult") aconsult[pk] = 1
  next
}

# ---- 2. geçiş: rapor ----
FNR == 1 { next }
{
  if (NF < 25) next
  n25 = $25; sub(/\r$/, "", n25)
  ts = $1 + 0
  if (ts < SINCE) next
  # --proje/--seviye quota ve wave satırlarını elemez (kota bölümü eksik kalmasın)
  if ($2 != "quota" && $2 != "wave") {
    if (PROJE != "" && $3 != PROJE) next
    if (SEV != "" && $4 != SEV) next
  }
  if (n25 ~ /(^|[ ;])test([ ;]|$)/) next
  # --yol yalnız verdict ve agy satırlarını süzer (claude/quota/wave değişmez)
  if (YOL != "") {
    if ($2 == "verdict") { if (kv(n25, "yol") != YOL) next }
    else if ($2 == "agy") { if (yolof($3, $6, $9, $5) != YOL) next }
  }
  k = $2; nrows++
  if (ts_min == "" || ts < ts_min) ts_min = ts
  if (ts > ts_max) ts_max = ts
}

$2 == "agy" {
  tier = $8; k1 = tier SUBSEP fam($7); isimp = (n25 == "import")
  cmd = $9
  n1[k1]++; nagy++
  if ($14 ~ /^[0-9]+$/) ex[k1, $14]++
  if (isnum($13)) { sn[k1]++; sv[k1, sn[k1]] = $13 + 0; ssum[k1] += $13 }
  if (cmd == "run" || cmd == "swarm") {
    if (isnum($16)) { dn[k1]++; dsum[k1] += $16; lsum[k1] += ($17 + 0) + ($18 + 0) }
    # görev adı bilinmeyen ("?"/"-") satırlar ≥3-run uyarısına ve verdict birleşimine girmez
    if ($6 != "?" && $6 != "-") {
      rcnt[$3 SUBSEP $6 SUBSEP tier]++
      if (!isimp) { runkey[$3 SUBSEP $6] = $6; rundal[$3 SUBSEP $6] = $5; runcmd[$3 SUBSEP $6] = cmd }
    }
    if (kv(n25, "xhigh_neden") != "?") { xrun++; xkeys[$3 SUBSEP $6] = 1 }
  }
  tv = tokval($19)
  if (tv >= 0) { tn[k1]++; tsum[k1] += tv; ttn[tier]++; tts[tier] += tv; ntok_all++ }
  if (isnum($20) && isnum($21) && ($20 - $21) >= 0) { hn[k1]++; hsum[k1] += $20 - $21; thn[tier]++; ths[tier] += $20 - $21; nh_all++ }
  if (isnum($13)) { tsn_[tier]++; tss[tier] += $13 }
  n2[$10 SUBSEP fam($7)]++
  n3[$11 SUBSEP tier]++; if (isnum($13)) { s3n[$11 SUBSEP tier]++; s3s[$11 SUBSEP tier] += $13 }
  n9[$4 SUBSEP $10]++
  if (!isimp) {
    ntot++
    split("3 proje 4 seviye 5 dalga 10 is_turu 11 zorluk 12 boyut 19 token 20 havuz_once", uf, " ")
    for (ui = 1; ui <= 15; ui += 2) { if ($(uf[ui]) == "?") unk[uf[ui + 1]]++ }
  }
  next
}

$2 == "verdict" {
  tier = $8; k1 = tier SUBSEP fam($7)
  vn1[k1]++; if ($22 == "kabul") vacc[k1]++
  if ($23 ~ /^[0-9]+$/) { vtn[k1]++; vts_[k1] += $23 }
  if ($23 == "0") { rcn[$10 SUBSEP $11 SUBSEP tier]++; if ($22 == "kabul") rca[$10 SUBSEP $11 SUBSEP tier]++ }
  k2 = $10 SUBSEP fam($7); vn2[k2]++; if ($22 == "kabul") vacc2[k2]++
  if ($23 ~ /^[0-9]+$/) { vtn2[k2]++; vts2[k2] += $23 }
  k3 = $11 SUBSEP tier; vn3[k3]++; if ($22 == "kabul") vacc3[k3]++
  k9 = $4 SUBSEP $10; vn9[k9]++; if ($22 == "kabul") vacc9[k9]++
  if ($23 ~ /^[0-9]+$/) { vtn9[k9]++; vts9[k9] += $23 }
  if ($6 != "?" && $6 != "-") hasverdict[$3 SUBSEP $6] = 1
  # yol bazında kabul (bölüm 10), inceleme isabeti (11), ret sınıfı (12)
  yv = kv(n25, "yol")
  yn[yv]++
  if ($22 == "kabul") yk[yv]++; else if ($22 == "ret") yr[yv]++; else if ($22 == "duzeltme") yd[yv]++
  if ($23 == "0") { yn0[yv]++; if ($22 == "kabul") yk0[yv]++ }
  if (yv == "inceleme" || ($10 == "review" && (($3 SUBSEP $6) in aconsult))) {
    ri_n[tier]++
    if (split($24, rb, "/") == 3 && rb[1] ~ /^[0-9]+$/ && rb[2] ~ /^[0-9]+$/ && rb[3] ~ /^[0-9]+$/) {
      ri_nb[tier]++; ri_b[tier] += rb[1]; ri_k[tier] += rb[2]; ri_r[tier] += rb[3]
    }
    kc_ = kv(n25, "kacak"); if (kc_ ~ /^[0-9]+$/) ri_kac[tier] += kc_
  }
  if ($22 == "ret") { nret++; sinifn[kv(n25, "sinif")]++ }
  if ($22 == "kabul") { nkab++; kab_ts[nkab] = ts; kab_dalga[nkab] = $5; kab_sev[nkab] = $4; kab_proj[nkab] = $3 }
  next
}

$2 == "claude" {
  m = $7; cn[m]++
  tv = tokval($19)
  if (tv >= 0) { ctn[m]++; cts[m] += tv }
  if (isnum($13)) { csn[m]++; css[m] += $13 }
  if (m == "sonnet-dev" && tv >= 0 && $6 != "?" && $6 != "-") { sd_tok[$3 SUBSEP $6] += tv }
  if (m == "wave-runner" && tv >= 0 && $5 != "?") { wr_tok[$3 SUBSEP $5] += tv }
  next
}

$2 == "quota" {
  c5 = kv(n25, "c5"); c7 = kv(n25, "c7"); et = kv(n25, "etiket"); ao = kv(n25, "argon_oturum")
  if (isnum(c5)) { qn5++; if (qn5 == 1 || c5 + 0 < c5min) c5min = c5 + 0; if (qn5 == 1 || c5 + 0 > c5max) c5max = c5 + 0 }
  if (isnum(c7)) { qn7++; if (qn7 == 1 || c7 + 0 < c7min) c7min = c7 + 0; if (qn7 == 1 || c7 + 0 > c7max) c7max = c7 + 0 }
  if (et == "DUR" || et == "KIT") { ev_n[et]++; if (ev_n[et] <= 2) ev_txt[et] = ev_txt[et] " " ymd(ts) }
  qrows++
  if (isnum(ao)) { aon++; if (ao + 0 >= 5) { aov++; if (ao + 0 > aomax) aomax = ao + 0 } }
  next
}

$2 == "wave" {
  d = $3 SUBSEP $5; ph = $9; nwrows++      # dalga anahtarı: proje + dalga
  w_c5 = kv(n25, "c5"); w_c7 = kv(n25, "c7"); w_ctx = kv(n25, "ctx")
  if (!(d in wseen)) { wseen[d] = 1; nw++; wlist[nw] = d }
  if (ph == "start") { wst[d] = ts; wc5s[d] = w_c5; wc7s[d] = w_c7; wcxs[d] = w_ctx; wsev[d] = $4 }
  else if (ph == "end") { wen[d] = ts; wc5e[d] = w_c5; wc7e[d] = w_c7; wcxe[d] = w_ctx; if (wsev[d] == "") wsev[d] = $4 }
  next
}

END {
  # ---- başlık ----
  printf "# Orkestra nabzı raporu (%s)\n", (SINCE > 0 ? "since " SINCETXT : "tüm dönem")
  printf "Satır: %d | agy: %d | verdict: %d | claude: %d | quota: %d | wave: %d%s%s\n\n", nrows, nagy, nvd(), ncl(), qrows + 0, nwv(), (PROJE != "" ? " | proje=" PROJE : ""), (SEV != "" ? " | seviye=" SEV : "") (YOL != "" ? " | yol=" YOL : "")
  YTXT = (YOL == "") ? " (tüm yollar)" : " (yol=" YOL ")"
  # maliyet bölümleri (7/9) dalga toplamıdır; --yol yalnız kabul paydasını süzer
  YCOST = (YOL == "") ? "" : " (dalga toplamı; yol süzgeci uygulanmaz, yorumlarken dikkat)"

  # maliyet ölçüsü (T bölümü ve sıra için)
  if (ntok_all > 0) { COSTMODE = "token"; COSTNOTE = "maliyet=ort. token" }
  else if (nh_all > 0) { COSTMODE = "havuz"; COSTNOTE = "maliyet=havuz Δ%" }
  else { COSTMODE = "sure"; COSTNOTE = "maliyet=süre vekili" }

  # ---- 1 ----
  hdr(1, "model × tier" YTXT)
  print "| tier (model) | n | exit 0/1/3/4 | süre med/ort sn | dosya/satır ort | kabul % | ort. tur | ort. token | havuz Δ% |"
  print "|---|---|---|---|---|---|---|---|---|"
  m = sortdesc(n1, ord)
  for (i = 1; i <= m && i <= 11; i++) {
    k = ord[i]; split(k, p, SUBSEP)
    med = (sn[k] > 0) ? median(sv, k, sn[k]) : -1
    printf "| %s (%s) | %s | %d/%d/%d/%d | %s/%s | %s | %s | %s | %s | %s |\n", p[1], p[2], nn(n1[k]),
      ex[k, 0] + 0, ex[k, 1] + 0, ex[k, 3] + 0, ex[k, 4] + 0,
      f0(med), (sn[k] > 0 ? f0(ssum[k] / sn[k]) : "-"),
      (dn[k] > 0 ? sprintf("%.1f/%.0f", dsum[k] / dn[k], lsum[k] / dn[k]) : "-"),
      acc(vacc[k] + 0, vn1[k] + 0), (vtn[k] > 0 ? f1(vts_[k] / vtn[k]) : "-"),
      (tn[k] > 0 ? f0(tsum[k] / tn[k]) : "-"), (hn[k] > 0 ? f1(hsum[k] / hn[k]) : "-")
  }
  if (m > 11) printf "| … +%d hücre daha | | | | | | | | |\n", m - 11
  print ""

  # ---- 2 ----
  hdr(2, "iş_turu × model" YTXT)
  print "| iş_turu | model | çağrı | kabul % | ort. tur |"
  print "|---|---|---|---|---|"
  m = sortdesc(n2, ord)
  for (i = 1; i <= m && i <= 8; i++) {
    k = ord[i]; split(k, p, SUBSEP)
    printf "| %s | %s | %s | %s | %s |\n", p[1], p[2], nn(n2[k]), acc(vacc2[k] + 0, vn2[k] + 0), (vtn2[k] > 0 ? f1(vts2[k] / vtn2[k]) : "-")
  }
  if (m > 8) printf "| … +%d hücre daha | | | | |\n", m - 8
  print ""

  # ---- 3 ----
  hdr(3, "zorluk × tier (gereğinden yüksek tier'ı görmek için)" YTXT)
  print "| zorluk | tier | çağrı | kabul % | ort. süre sn |"
  print "|---|---|---|---|---|"
  m = sortdesc(n3, ord)
  for (i = 1; i <= m && i <= 8; i++) {
    k = ord[i]; split(k, p, SUBSEP)
    printf "| %s | %s | %s | %s | %s |\n", p[1], p[2], nn(n3[k]), acc(vacc3[k] + 0, vn3[k] + 0), (s3n[k] > 0 ? f0(s3s[k] / s3n[k]) : "-")
  }
  if (m > 8) printf "| … +%d hücre daha | | | | |\n", m - 8
  print ""

  # ---- 4 ----
  hdr(4, "Claude alt ajanları")
  print "| ajan | çağrı | toplam token | ort. token | ort. süre sn |"
  print "|---|---|---|---|---|"
  m = sortdesc(cn, ord)
  if (m == 0) print "| (kayıt yok: `pulse.sh claude ...` çağrılmamış) | | | | |"
  for (i = 1; i <= m && i <= 5; i++) {
    k = ord[i]
    printf "| %s | %s | %s | %s | %s |\n", k, nn(cn[k]), (ctn[k] > 0 ? f0(cts[k]) : "?"), (ctn[k] > 0 ? f0(cts[k] / ctn[k]) : "?"), (csn[k] > 0 ? f0(css[k] / csn[k]) : "?")
  }
  print ""

  # ---- 5 ----
  hdr(5, "Kota")
  if (qn5 > 0) printf "- Claude 5s kullanılan %%: min %d – maks %d (%d örnek)", c5min, c5max, qn5; else printf "- Claude 5s: veri yok"
  if (qn7 > 0) printf " | 7g: min %d – maks %d\n", c7min, c7max; else printf " | 7g: veri yok\n"
  printf "- DUR anları: %s | KIT anları: %s\n", (ev_n["DUR"] > 0 ? ev_n["DUR"] "x, ilk:" ev_txt["DUR"] : "yok"), (ev_n["KIT"] > 0 ? ev_n["KIT"] "x, ilk:" ev_txt["KIT"] : "yok")
  printf "- Argon oturum bütçesi (%%5) aşımı: %s\n", (aon > 0 ? (aov > 0 ? aov "x (maks %" aomax ")" : "yok (" aon " örnek)") : "veri yok")
  print ""

  # ---- 6 ----
  hdr(6, "Uyarılar")
  wn = 0
  for (k in rcnt) if (rcnt[k] >= 3) rep3[k] = rcnt[k]
  m = sortdesc(rep3, ord)
  if (m > 0) {
    s = ""
    for (i = 1; i <= m && i <= 3; i++) { split(ord[i], p, SUBSEP); s = s (i > 1 ? "; " : "") p[2] " @" p[3] " x" rep3[ord[i]] }
    printf "- Aynı görev+tier ≥3 run (%d): %s%s\n", m, s, (m > 3 ? "; …" : ""); wn++
  }
  nm = 0; s = ""
  for (k in runkey) if (!(k in hasverdict)) { nm++; if (nm <= 4) s = s (nm > 1 ? ", " : "") runkey[k] }
  if (nm > 0) {
    printf "- Verdict'i olmayan run (import hariç) %d: %s%s\n", nm, s, (nm > 4 ? ", …" : ""); wn++
    # yol bazında verdict'siz/run: yol = görevin verdict'i; verdict'siz görevde swarm ise swarm, değilse dalgadaki verdict'lerden çıkarım
    split("", ytot); split("", ymis)
    for (k in runkey) {
      split(k, kp, SUBSEP)
      yy = yolof(kp[1], kp[2], runcmd[k], rundal[k])
      ytot[yy]++; if (!(k in hasverdict)) ymis[yy]++
    }
    m = sortdesc(ytot, ord); s = ""
    for (i = 1; i <= m; i++) s = s (i > 1 ? ", " : "") ord[i] " " (ymis[ord[i]] + 0) "/" ytot[ord[i]]
    printf "  - yol bazında verdict'siz/run: %s\n", s
  }
  s = ""; nu = 0
  if (ntot > 0) {
    split("proje seviye dalga is_turu zorluk boyut token havuz_once", fn, " ")
    for (i = 1; i <= 8; i++) if (unk[fn[i]] / ntot > 0.30) { nu++; s = s (nu > 1 ? ", " : "") fn[i] " %" int(unk[fn[i]] * 100 / ntot + 0.5) }
  }
  if (nu > 0) { printf "- ? oranı >%%30 (agy, import hariç, n=%d): %s\n", ntot, s; wn++ }
  if (wn == 0) print "- Uyarı yok."
  print ""

  if (MAXSEC < 7) { sec_new(); exit }

  # ---- 7 ----
  hdr(7, "Dalga maliyeti (Claude Δ, kabul edilen görev başına)" YCOST)
  print "| dalga | Δ5s | Δ7g | Δbağlam tok | kabul | Δ7g/kabul | Δ5s/kabul |"
  print "|---|---|---|---|---|---|---|"
  shown = 0
  for (i = 1; i <= nw; i++) {
    d = wlist[i]
    if (!(d in wst) || !(d in wen)) continue
    split(d, dp, SUBSEP)
    d5 = (isnum(wc5s[d]) && isnum(wc5e[d])) ? wc5e[d] - wc5s[d] : "?"
    d7 = (isnum(wc7s[d]) && isnum(wc7e[d])) ? wc7e[d] - wc7s[d] : "?"
    dx = (isnum(wcxs[d]) && isnum(wcxe[d])) ? wcxe[d] - wcxs[d] : "?"
    # kota penceresi dalga içinde sıfırlandıysa Δ negatiftir: "sıfırlandı" yazılır, ortalamalara girmez
    if (isnum(d5) && d5 < 0) d5 = "sıfırlandı"
    if (isnum(d7) && d7 < 0) d7 = "sıfırlandı"
    kc = 0
    for (j = 1; j <= nkab; j++) if (kab_proj[j] == dp[1] && kab_ts[j] >= wst[d] && kab_ts[j] <= wen[d]) kc++
    wk[d] = kc
    if (shown < 5) {
      printf "| %s | %s | %s | %s | %s | %s | %s |\n", dp[2], d5, d7, dx, kc,
        ((kc > 0 && isnum(d7)) ? sprintf("%.2f", d7 / kc) : "-"), ((kc > 0 && isnum(d5)) ? sprintf("%.2f", d5 / kc) : "-")
    }
    shown++
    if (kc > 0 && isnum(d7)) { sd7[wsev[d]] += d7; skc[wsev[d]] += kc }
  }
  if (shown == 0) print "| (tamamlanmış dalga yok: `pulse.sh wave start/end` çağrılmamış) | | | | | | |"
  if (shown > 5) printf "| … +%d dalga daha | | | | | | |\n", shown - 5
  nsd = 0; tsd = 0
  for (k in sd_tok) { nsd++; tsd += sd_tok[k] }
  wrt = 0; wrk = 0
  for (d in wr_tok) if (wk[d] > 0) { wrt += wr_tok[d]; wrk += wk[d] }
  printf "- Claude yolu (sonnet-dev): %s | agy yolu (wave-runner): %s\n",
    (nsd > 0 ? sprintf("ort. %d token/görev (n=%d)", tsd / nsd + 0.5, nsd) : "veri yok"),
    (wrk > 0 ? sprintf("ort. %d token/kabul edilen görev (n=%d)", wrt / wrk + 0.5, wrk) : "veri yok")
  print ""

  # ---- 8 ----
  hdr(8, "Yönlendirme önerileri (yalnızca öneri; routing.tsv değişmez; " COSTNOTE ")")
  no = 0
  for (ci = 1; ci <= ncell; ci++) {
    rk = rcells[ci]
    if (SEV != "" && (rk in rsev)) { st = rsev[rk]; ch = rsevchain[rk] } else { st = rstar[rk]; ch = rstarchain[rk] }
    if (st == "") continue
    split(rk, rp, SUBSEP); is_ = rp[1]; zo = rp[2]
    st1 = st; sub(/\/.*/, "", st1)
    sk = is_ SUBSEP zo SUBSEP st1
    if (rcn[sk] >= 5 && rca[sk] / rcn[sk] < 0.6) {
      split(ch, chl, ">")
      if (no < 6) printf "- %s/%s: yükselt %s → %s (ilk deneme kabul %%%d, n=%d)\n", is_, zo, st1, chl[1], rca[sk] * 100 / rcn[sk], rcn[sk]
      no++
    }
    c0 = costof(st1)
    for (kk in rcn) {
      split(kk, kp, SUBSEP)
      if (kp[1] != is_ || kp[2] != zo || kp[3] == st1) continue
      if (rcn[kk] >= 5 && rca[kk] / rcn[kk] >= 0.8) {
        c1 = costof(kp[3])
        if (c1 >= 0 && c0 >= 0 && c1 < c0) {
          if (no < 6) printf "- %s/%s: düşür %s → %s (ilk deneme kabul %%%d, n=%d; maliyet %s<%s)\n", is_, zo, st1, kp[3], rca[kk] * 100 / rcn[kk], rcn[kk], f0(c1), f0(c0)
          no++
        }
      }
    }
  }
  if (no == 0) print "- Öneri yok (hücre başına ≥5 ilk-deneme verdict'i gerekir; henüz yok)."
  else if (no > 6) printf "- … +%d öneri daha\n", no - 6
  print ""

  # ---- 9 ----
  hdr(9, "Seviye kırılımı" YTXT YCOST)
  print "| seviye | iş türü | çağrı | kabul % | ort. tur |"
  print "|---|---|---|---|---|"
  m = sortdesc(n9, ord)
  for (i = 1; i <= m && i <= 6; i++) {
    k = ord[i]; split(k, p, SUBSEP)
    printf "| %s | %s | %s | %s | %s |\n", p[1], p[2], nn(n9[k]), acc(vacc9[k] + 0, vn9[k] + 0), (vtn9[k] > 0 ? f1(vts9[k] / vtn9[k]) : "-")
  }
  if (m > 6) printf "| … +%d hücre daha | | | | |\n", m - 6
  ns = 0
  for (sv_ in skc) { ns++; if (ns <= 3) printf "- %s: kabul edilen görev başına Claude Δ7g %%%.2f (Σ Δ7g %d / %d görev)\n", sv_, sd7[sv_] / skc[sv_], sd7[sv_], skc[sv_] }
  if (ns == 0) print "- Seviye başına Claude Δ%/görev: veri yok (tamamlanmış dalga + kabul gerekir)."
  print ""
  sec_new()
}
# Bölüm 10-12: --kisa dahil her zaman sonda (mevcut bölüm numaraları/başlıkları değişmez)
function sec_new(   m, i, k, o, s, nx, xv, xk, ok, tb, p) {
  # ---- 10 ----
  hdr(10, "Kabul — yol bazında" YTXT)
  print "| yol | n | kabul | ret | duzeltme | ilk tur kabul % |"
  print "|---|---|---|---|---|---|"
  m = sortdesc(yn, o)
  if (m == 0) print "| veri yok | | | | | |"
  for (i = 1; i <= m; i++) {
    k = o[i]
    printf "| %s | %s | %d | %d | %d | %s |\n", k, nn(yn[k]), yk[k] + 0, yr[k] + 0, yd[k] + 0, acc(yk0[k] + 0, yn0[k] + 0)
  }
  if (nmulti > 0) printf "- çok yollu görev: %d (aynı görevin verdict'leri farklı yol taşıyor; son verdict'in yolu kullanıldı)\n", nmulti
  print ""

  # ---- 11 ----
  hdr(11, "İnceleme isabeti")
  m = sortdesc(ri_n, o)
  if (m == 0) print "- veri yok (yol=inceleme ya da consult+review verdict'i yok)."
  else {
    print "| tier | n | bulgu b | kabul k | red r | isabet % (k/b) | kaçak |"
    print "|---|---|---|---|---|---|---|"
    for (i = 1; i <= m && i <= 6; i++) {
      tb = o[i]
      printf "| %s | %s | %d | %d | %d | %s | %d |\n", tb, nn(ri_n[tb]), ri_b[tb] + 0, ri_k[tb] + 0, ri_r[tb] + 0, acc(ri_k[tb] + 0, ri_b[tb] + 0), ri_kac[tb] + 0
    }
    if (m > 6) printf "| … +%d tier daha | | | | | | |\n", m - 6
  }
  print ""

  # ---- 12 ----
  hdr(12, "Yükseltme ve başarısızlık")
  m = sortdesc(sinifn, o)
  if (m == 0) print "- ret sınıfı: veri yok (ret verdict'i yok)."
  else {
    s = ""
    for (i = 1; i <= m; i++) s = s (i > 1 ? ", " : "") o[i] "=" sinifn[o[i]]
    printf "- ret sınıfı (n=%d): %s\n", nret, s
  }
  if (xrun + 0 == 0) print "- xhigh_neden taşıyan run: veri yok."
  else {
    nx = 0; xv = 0; xk = 0
    for (k in xkeys) { nx++; if (k in vlast) { xv++; if (vlast[k] == "kabul") xk++ } }
    printf "- xhigh_neden taşıyan run: %d (görev %d; verdict'li %d, son verdict kabul %s)\n", xrun, nx, xv, acc(xk, xv)
  }
}
function nvd(  k, s) { s = 0; for (k in vn1) s += vn1[k]; return s }
function ncl(  k, s) { s = 0; for (k in cn) s += cn[k]; return s }
function nwv() { return nwrows + 0 }
AWK
  awk -F'\t' -v SINCE="$since_ts" -v SINCETXT="${since:-başlangıç}" -v PROJE="$proje" -v SEV="$seviye" -v YOL="$yol" \
      -v MAXSEC="$maxsec" -v RF="$ROUTING" -v NOW="$(date +%s)" -f "$prog" "${files[@]}"; rc=$?
  rm -f "$prog"
  return $rc
}

if [ -n "$out" ]; then
  mkdir -p "$(dirname "$out")" 2>/dev/null
  report > "$out" || die "rapor üretilemedi"
  echo "Rapor yazıldı: $out ($(wc -l < "$out" | tr -d ' ') satır)"
else
  report
fi
