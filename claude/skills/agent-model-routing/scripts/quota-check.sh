#!/usr/bin/env bash
# quota-check.sh: iki tarafın kota durumunu tek ekranda özetler (Opus oturum başında ve
# her büyük devirden önce çalıştırır).
#
# Kullanım: quota-check.sh [--refresh] [--no-agy] [--session-start] [--hesap <n>]
#          quota-check.sh --set-claude <5s_%> <5s_yenilenme_ISO> <7g_%> <7g_yenilenme_ISO>
#          quota-check.sh --log-subagent <sonnet-dev|haiku-scout|wave-runner> <görev>
#   --session-start  oturum başı: kotayı tazeler (Argon oturum bütçesi 2026-11-30'da kaldırıldı)
#   --hesap <n>      Aktif Gemini hesabını n yapar; günlük bütçenin gün başı değerlerini şimdiki
#                    kalan %'lerle yeniden yazar (~/.claude/orchestra/gemini-gun.tsv)
#   --log-subagent   Claude alt ajan çağrısını kayda geçirir
#   --refresh  agy kotasını önbellek taze olsa bile yeniden çek
#   --no-agy   agy'yi hiç çağırma (yalnızca Claude + log özeti)
#   --set-claude  Claude kotasını elle kaydet. Masaüstü uygulamasında status line çalışmadığı için
#                 Opus kotayı uygulamanın get_usage aracıyla okur ve bu komutla dosyaya yazar.
#                 Ör: quota-check.sh --set-claude 35 2026-11-08T03:09:59Z 37 2026-11-11T17:59:59Z
#
# Kaynaklar:
#   Claude: ~/.claude/orchestra/claude-quota.json (CLI'da statusline.sh, masaüstünde --set-claude yazar)
#   agy:    `agy -p /usage` (agent turu başlatmaz, kota harcamaz) → agy-usage.txt önbelleği
#   Log:    usage-log.tsv (agy-run.sh yazar)
set -uo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
STATE_DIR="${ORCH_STATE_DIR:-$HOME/.claude/orchestra}"
CACHE="$STATE_DIR/agy-usage.txt"
MAX_AGE="${AGY_USAGE_MAX_AGE:-900}"
GEMINI_DAILY_BUDGET="${GEMINI_DAILY_BUDGET:-33}"     # günlük Gemini Models bütçesi (kalan % üzerinden harcanan)
GEMINI_DAILY_WARN="${GEMINI_DAILY_WARN:-28}"         # günlük uyarı eşiği (GEMINI_GUN_UYARI)
refresh=0; no_agy=0; session_start=0; hesap_set=""
args=("$@")
for ((ai=0; ai<${#args[@]}; ai++)); do case "${args[ai]}" in
  --refresh) refresh=1 ;; --no-agy) no_agy=1 ;; --session-start) session_start=1; refresh=1 ;;
  --hesap) hesap_set="${args[ai+1]:-}"; refresh=1
    case "$hesap_set" in ""|*[!0-9]*) echo "Kullanım: quota-check.sh --hesap <n> (n: pozitif tam sayı)" >&2; exit 2 ;; esac
    hesap_set=$(( 10#$hesap_set )) ;;
esac; done
mkdir -p "$STATE_DIR"
LOG="$STATE_DIR/usage-log.tsv"
[ -f "$LOG" ] || printf 'ts\tcmd\ttier\tslug\tsecs\trc\texit\ttask\n' > "$LOG"
# Nabız yazıcısı (pulse.tsv); yoksa sessizce atlanır.
if [ -f "$DIR/pulse.sh" ]; then . "$DIR/pulse.sh"
else pulse_append() { :; }; pulse_project() { echo "?"; }; pulse_seviye() { echo "?"; }; fi
QKV="$STATE_DIR/quota-last.kv"   # node bloğunun yazdığı Claude kota özeti (c5, c7, etiket)

if [ "${1:-}" = "--log-subagent" ]; then
  [ $# -ge 2 ] || { echo "Kullanım: quota-check.sh --log-subagent <ajan> [görev]" >&2; exit 2; }
  case "$2" in opus-dev) echo "UYARI: opus-dev kadroda yok (2026-11-20 kullanıcı kararı: Opus alt ajan yok). Kayıt yine de yazılıyor; sonnet-dev/haiku-scout/wave-runner kullan." >&2 ;; esac
  printf '%s\tsubagent\t%s\t-\t0\t0\t0\t%s\n' "$(date +%s)" "$2" "${3:--}" >> "$LOG"
  echo "Kaydedildi: $2"; exit 0
fi

if [ "${1:-}" = "--set-claude" ]; then
  [ $# -ge 5 ] || { echo "Kullanım: quota-check.sh --set-claude <5s_%> <5s_yenilenme_ISO> <7g_%> <7g_yenilenme_ISO>" >&2; exit 2; }
  node -e '
const fs=require("fs"),path=require("path");
const [dir,f5,r5,f7,r7]=process.argv.slice(1);
const ep=v=>/^[0-9]+$/.test(v)?Number(v):Math.floor(Date.parse(v)/1000);
const o={updated_at:Math.floor(Date.now()/1000),source:"get_usage",
  five_hour:{used_percentage:Number(f5),resets_at:ep(r5)},seven_day:{used_percentage:Number(f7),resets_at:ep(r7)}};
if([o.five_hour.used_percentage,o.five_hour.resets_at,o.seven_day.used_percentage,o.seven_day.resets_at].some(Number.isNaN)){console.error("Geçersiz değer");process.exit(2)}
const f=path.join(dir,"claude-quota.json");fs.writeFileSync(f+".tmp",JSON.stringify(o));fs.renameSync(f+".tmp",f);
console.log("Claude kotası kaydedildi.");' "$STATE_DIR" "$2" "$3" "$4" "$5" || exit 2
  shift 5
fi

node -e '
const fs=require("fs"),path=require("path");
const dir=process.argv[1], now=Math.floor(Date.now()/1000), WEEK=7*86400;
const fmt=s=>{s=Math.max(0,s);const m=Math.round(s/60);return m>=1440?(m/1440).toFixed(1)+"g":m>=60?Math.floor(m/60)+"s"+(m%60)+"d":m+"d"};
console.log("=== CLAUDE (Opus/Sonnet/Haiku alt ajanlar tek havuz) ===");
let q=null;try{q=JSON.parse(fs.readFileSync(path.join(dir,"claude-quota.json"),"utf8"))}catch(e){}
const okNum=v=>typeof v==="number"&&Number.isFinite(v);
const okWin=x=>x&&okNum(x.used_percentage)&&okNum(x.resets_at);
if(q&&!(okNum(q.updated_at)&&(okWin(q.five_hour)||okWin(q.seven_day)))){console.log("VERİ: UNKNOWN (claude-quota.json bozuk ya da alanlar eksik)");q=null;}
else if(!q){console.log("VERİ: UNKNOWN. CLI: status line ilk yanıttan sonra yazar. Masaüstü uygulaması: get_usage ile oku, quota-check.sh --set-claude ile kaydet.");}
const kv={c5:"?",c7:"?",etiket:"?"};
if(q){
  const age=now-q.updated_at, f=okWin(q.five_hour)?q.five_hour:null, w=okWin(q.seven_day)?q.seven_day:null;
  const stale=age>1800;
  console.log("VERİ: "+(stale?"STALE ("+fmt(age)+" önce; get_usage + --set-claude ile tazele)":"FRESH ("+fmt(age)+" önce)"));
  let label="NORMAL", why=[];
  if(f)console.log("5 saat : %"+f.used_percentage.toFixed(0)+" kullanıldı, yenilenme "+fmt(f.resets_at-now));
  let pace=null;
  if(w){
    const elapsed=100*(1-(w.resets_at-now)/WEEK); pace=w.used_percentage-elapsed;
    console.log("7 gün  : %"+w.used_percentage.toFixed(0)+" kullanıldı, haftanın %"+elapsed.toFixed(0)+"ü geçti, tempo "+(pace>=0?"+":"")+pace.toFixed(0)+", yenilenme "+fmt(w.resets_at-now));
  }
  if((f&&f.used_percentage>=90)||(w&&w.used_percentage>=97)){label="DUR";why.push("limit eşiği");}
  else if((f&&f.used_percentage>=75)||(pace!=null&&pace>10)){label="KIT";why.push(f&&f.used_percentage>=75?"5s yüksek":"haftalık tempo önde");}
  else if((pace!=null&&pace< -15)||(w&&w.resets_at-now<86400&&w.used_percentage<70)||(f&&f.resets_at-now<3600&&f.used_percentage<50)){label="BOL";
    why.push(pace!=null&&pace< -15?"haftalık tempo geride":(w&&w.resets_at-now<86400)?"hafta bitiyor, kalan yanacak":"5s penceresi bitiyor, kalan yanacak");}
  if(stale&&label==="BOL"){label="NORMAL";why=["veri STALE, BOL sayılmaz"];}
  console.log("ETİKET : "+label+(why.length?" ("+why.join(", ")+")":""));
  kv.c5=f?f.used_percentage.toFixed(0):"?"; kv.c7=w?w.used_percentage.toFixed(0):"?"; kv.etiket=label;
}
try{fs.writeFileSync(path.join(dir,"quota-last.kv"),"c5="+kv.c5+"\nc7="+kv.c7+"\netiket="+kv.etiket+"\n")}catch(e){}
console.log("\n=== agy LOG (son 5 saat / son 7 gün) ===");
let rows=[];try{rows=fs.readFileSync(path.join(dir,"usage-log.tsv"),"utf8").trim().split("\n").slice(1).map(l=>l.split("\t"))}catch(e){}
const by={};
for(const r of rows){const [ts,cmd,tier,,secs,,ex]=r;if(cmd==="rollback"||cmd==="subagent")continue;const t=Number(ts);if(now-t>WEEK)continue;
  const b=by[tier]||(by[tier]={n7:0,s7:0,n5:0,quota5:0,fail5:0});b.n7++;b.s7+=Number(secs);
  if(now-t<5*3600){b.n5++;if(ex==="4")b.quota5++;if(ex==="1")b.fail5++;}}
const tiers=Object.keys(by);
if(!tiers.length)console.log("Kayıt yok.");
for(const t of tiers){const b=by[t];console.log(t.padEnd(13)+" 7g: "+b.n7+" çağrı/"+Math.round(b.s7/60)+"dk | 5s: "+b.n5+" çağrı"+(b.quota5?" | KOTA DOLU x"+b.quota5:"")+(b.fail5?" | hata x"+b.fail5:""));}
' "$STATE_DIR"

# Nabız: her çalıştırmada bir `quota` satırı (not: c5/c7 = Claude KULLANILAN %; g5/g7/argon7 = agy KALAN %).
g5="?"; g7="?"; argon7="?"; argon_oturum="?"; tempo_g="?"; tempo_a="?"; fren="-"; hesap="?"; gun_g="?"; gun_a="?"
emit_quota_row() {
  local c5="?" c7="?" et="?" k v qcmd=check
  if [ -f "$QKV" ]; then
    while IFS='=' read -r k v; do case "$k" in c5) c5="$v" ;; c7) c7="$v" ;; etiket) et="$v" ;; esac; done < "$QKV"
  fi
  [ "$session_start" -eq 1 ] && qcmd=session-start || { [ "$refresh" -eq 1 ] && qcmd=refresh; }
  [ "$no_agy" -eq 1 ] && qcmd="$qcmd+no-agy"
  pulse_append quota "$(pulse_project)" "$(pulse_seviye)" "?" "-" "-" "-" "$qcmd" "-" "-" "-" "-" "-" "-" "-" "-" "-" "-" "-" "-" "-" "-" "-" \
    "c5=$c5;c7=$c7;g5=$g5;g7=$g7;argon7=$argon7;argon_oturum=$argon_oturum;etiket=$et;tempo_g=$tempo_g;tempo_a=$tempo_a;fren=$fren;hesap=$hesap;gun_g=$gun_g;gun_a=$gun_a" || true
}
if [ "$no_agy" -eq 1 ]; then
  [ -n "$hesap_set" ] && echo "UYARI: --hesap, --no-agy ile birlikte uygulanamaz (kalan % okunamıyor); hesap değişmedi." >&2
  emit_quota_row; exit 0
fi
echo; echo "=== agy KOTA (/usage) ==="
# Önbellek: agy-usage.txt yalnızca BAŞARILI çekimde yazılır (fetched_at = son başarılı veri);
# agy-usage.attempt her denemede yazılır ("<last_attempt_at> <rc>").
ATTEMPT="$STATE_DIR/agy-usage.attempt"
cache_fetched() { [ -f "$CACHE" ] && sed -n '1s/.*fetched_at=\([0-9]*\).*/\1/p' "$CACHE"; }
cache_rc() { [ -f "$CACHE" ] && sed -n '1s/.*rc=\([0-9]*\).*/\1/p' "$CACHE"; }
fetched="$(cache_fetched)"; age=$(( $(date +%s) - ${fetched:-0} ))
fetch_err=0
if [ "$refresh" -eq 1 ] || [ "$age" -gt "$MAX_AGE" ]; then
  "$DIR/agy-run.sh" usage >/dev/null 2>&1 || fetch_err=1
  fetched="$(cache_fetched)"; age=$(( $(date +%s) - ${fetched:-0} ))
fi
# Eski sürüm agy-run.sh başarısız çekimi de önbelleğe yazıyordu (rc!=0): onu geçerli veri sayma.
if [ -f "$CACHE" ] && [ "$(cache_rc)" != "0" ]; then valid_cache=0; else valid_cache=1; fi
if [ ! -f "$CACHE" ] || [ "$valid_cache" -eq 0 ] || ! grep -q '[0-9]%' "$CACHE"; then
  if [ "$fetch_err" -eq 1 ]; then echo "VERİ: ERROR (son çekim başarısız, geçerli önbellek yok) → agy havuzlarını BOL sayma"
  else echo "VERİ: UNKNOWN (geçerli agy kota verisi yok) → agy havuzlarını BOL sayma"; fi
elif [ "$fetch_err" -eq 1 ]; then
  echo "VERİ: ERROR (son çekim başarısız; aşağıdaki veri $(( age / 60 )) dk önceki son başarılı çekimden) → BOL sayma"
elif [ "$age" -gt "$MAX_AGE" ]; then
  echo "VERİ: STALE ($(( age / 60 )) dk önce) → BOL sayma, --refresh ile tazele"
else
  echo "VERİ: FRESH ($(( age / 60 )) dk önce)"
fi
if [ -f "$CACHE" ] && [ "$valid_cache" -eq 1 ]; then
  sed -n '2,45p' "$CACHE" | grep -v '^[[:space:]]*$'
else
  echo "Veri yok."
fi

# Gemini GÜNLÜK bütçe freni (SKILL.md §2): iki hesap dönüşümlü, hesap başı 3 gün; günde havuz başına
# ~%33. Gün başı kalan % değerleri gemini-gun.tsv'de (tarih, hesap, g7_gun_basi, argon7_gun_basi [artık hep -]);
# bir tarihin SON satırı geçerlidir. Haftalık tempo yalnızca bilgi satırıdır, fren tetiklemez.
# Çıktı: tarih satırını (gün başı) yazar. Sert durdurma yok; yalnızca uyarı.
GUN_FILE="$STATE_DIR/gemini-gun.tsv"
isnum() { case "${1:-}" in ""|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }
gun_write_row() {   # <tarih> <hesap> <g0> <a0>: o tarihin satırlarını silip tek satır yazar
  local tmp="$GUN_FILE.tmp.$$"
  awk -F'\t' -v d="$1" 'NR==1 || $1!=d' "$GUN_FILE" > "$tmp" && printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$tmp" && mv "$tmp" "$GUN_FILE"
}
gun_spent() {       # <gun_basi> <simdi> → harcanan % (negatif → 0) ya da ?
  if isnum "$1" && isnum "$2"; then local s=$(( 10#$1 - 10#$2 )); [ "$s" -lt 0 ] && s=0; echo "$s"; else echo "?"; fi
}
gun_budget() {
  local today lastrow row h0 g0 a0 hs created=0 reset=0
  today="$(TZ=Europe/Istanbul date +%F)"
  [ -f "$GUN_FILE" ] || printf 'tarih\thesap\tg7_gun_basi\targon7_gun_basi\n' > "$GUN_FILE"
  lastrow="$(awk -F'\t' 'NR>1 && NF>=2{h=$2} END{print h}' "$GUN_FILE")"
  isnum "$lastrow" || lastrow=1
  row="$(awk -F'\t' -v d="$today" 'NR>1 && $1==d{l=$0} END{print l}' "$GUN_FILE")"
  if [ -n "$row" ]; then
    IFS=$'\t' read -r _ hs g0 a0 <<< "$row"
    isnum "$hs" || hs="$lastrow"
  else
    hs="$lastrow"; g0="$g7"; a0="-"; created=1
  fi
  if [ -n "$hesap_set" ]; then
    hs="$hesap_set"; g0="$g7"; a0="-"; reset=1
    echo "Aktif hesap $hs olarak ayarlandı; gün başı değerleri şimdiki kalan %'lerle yeniden yazıldı."
  else
    # Gün başı okunamamışsa (?) ve şimdi okunabiliyorsa tamamla.
    isnum "$g0" || { isnum "$g7" && { g0="$g7"; reset=1; }; }
    # Kalan % gün başından 15+ puan yüksekse: hesap değişti / haftalık yenilenme.
    if [ "$created" -eq 0 ]; then
      local jump=0
      if isnum "$g0" && isnum "$g7" && [ $(( 10#$g7 - 10#$g0 )) -ge 15 ]; then g0="$g7"; jump=1; fi
      if [ "$jump" -eq 1 ]; then
        echo "UYARI: kalan % arttı (hesap değişti/yenilendi?) → gün başı yeniden ayarlandı; hesap değiştiyse --hesap <n> çalıştır"
        reset=1
      fi
    fi
  fi
  [ "$created" -eq 1 ] || [ "$reset" -eq 1 ] && gun_write_row "$today" "$hs" "$g0" "$a0"
  hesap="$hs"
  gun_g="$(gun_spent "$g0" "$g7")"; gun_a="?"
  echo "Gemini günlük: %$gun_g / %$GEMINI_DAILY_BUDGET (hesap $hs, gün başı kalan %${g0:-?})"
  local pn h b
  for pn in "Gemini Models:$gun_g:$GEMINI_DAILY_BUDGET"; do
    h="$(printf '%s' "$pn" | cut -d: -f2)"; b="$(printf '%s' "$pn" | cut -d: -f3)"; pn="${pn%%:*}"
    if ! isnum "$h"; then echo "UYARI: $pn günlük harcanan % okunamadı (?) → bu havuz için fren devre dışı."; continue; fi
    [ "$h" -ge "$GEMINI_DAILY_WARN" ] && fren="GEMINI_FREN"
    if [ "$h" -ge "$b" ]; then
      echo "UYARI: $pn günlük bütçe aşıldı (%$h ≥ %$b). Sert durdurma yok; şef karar verir."
    fi
  done
  if [ "$fren" = "GEMINI_FREN" ]; then
    echo "ETİKET : GEMINI_GUN_UYARI → xhigh yalnızca KRİTİK; hydrogen/neon/carbon işleri en fazla medium (SKILL.md §2)."
  elif ! isnum "$gun_g"; then
    echo "ETİKET : GEMINI_GUN_UYARI değerlendirilemedi (günlük harcanan ?); fren devre dışı."
  else
    echo "ETİKET : GEMINI_GUN_UYARI yok (günlük harcanan < %$GEMINI_DAILY_WARN)."
  fi
}

echo; echo "=== GEMINI GÜNLÜK BÜTÇE ==="
if [ -f "$CACHE" ] && [ "$valid_cache" -eq 1 ]; then
  g5="$(grep -a -i -E '^Gemini Models.*Five Hour' "$CACHE" | head -n1 | grep -a -Eo '[0-9]+%' | head -n1 | tr -d '%')"; [ -n "$g5" ] || g5="?"
  g7="$(grep -a -i -E '^Gemini Models.*Weekly' "$CACHE" | head -n1 | grep -a -Eo '[0-9]+%' | head -n1 | tr -d '%')"; [ -n "$g7" ] || g7="?"
  now_e="$(date +%s)"
  # çıktı: "<tempo> <haftanın geçen %'si> <kullanılan %>" ya da ?
  tempo_of() {
    local ln rem iso rs
    ln="$(grep -a -i -E "$1" "$CACHE" | head -n1)"
    rem="$(printf '%s' "$ln" | grep -a -Eo '[0-9]+%' | head -n1 | tr -d '%')"
    iso="$(printf '%s' "$ln" | grep -a -Eo '[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z' | head -n1)"
    if [ -z "$rem" ] || [ -z "$iso" ]; then echo "?"; return; fi
    rs="$(date -u -d "$iso" +%s 2>/dev/null)" || { echo "?"; return; }
    awk -v rem="$rem" -v rs="$rs" -v now="$now_e" 'BEGIN{el=100*(1-(rs-now)/604800); if(el<0)el=0; if(el>100)el=100; printf "%.0f %.0f %d", (100-rem)-el, el, 100-rem}'
  }
  for pool in "Gemini Models:^Gemini Models.*Weekly"; do   # Carbon aynı havuz (Gemini Models); Argon 2026-11-30 kaldırıldı
    pn="${pool%%:*}"; pr="${pool#*:}"; tv="$(tempo_of "$pr")"
    if [ "$tv" = "?" ]; then
      echo "UYARI: $pn haftalık yenilenme zamanı/yüzdesi bulunamadı → tempo ?, bu havuz için fren devre dışı."
      continue
    fi
    read -r tp_t tp_e tp_u <<< "$tv"   # konumsal argümanlar ($@) ezilmez
    tempo_g="$tp_t"
    printf '%s haftalık tempo: %+d (kullanılan %%%s, haftanın %%%s kadarı geçti) (bilgi; fren günlük bütçeye bağlı)\n' "${pn/Gemini Models/Gemini}" "$tp_t" "$tp_u" "$tp_e"
  done
  gun_budget
else
  echo "UYARI: geçerli agy kota verisi yok → günlük bütçe/tempo hesaplanamadı, GEMINI_GUN_UYARI devre dışı."
fi

echo; echo "=== agy İZİN TESTİ ==="
if [ -f "$STATE_DIR/permcheck.txt" ]; then
  pc_ts="$(cut -d' ' -f1 "$STATE_DIR/permcheck.txt")"
  echo "$(cut -d' ' -f2- "$STATE_DIR/permcheck.txt") ($(( ($(date +%s) - pc_ts) / 3600 )) saat önce)"
else
  echo "Yapılmadı: agy-run.sh permcheck (oturum başında bir kez)."
fi

# Nabız satırı (pulse.tsv)
emit_quota_row
