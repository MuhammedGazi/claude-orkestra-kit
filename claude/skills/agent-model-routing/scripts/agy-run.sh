#!/usr/bin/env bash
# agy-run.sh v3: Claude Code'dan agy'yi güvenli çağırır, her çağrıyı kayda geçirir ve sonucu deterministik bildirir.
#
# Kullanım:
#   agy-run.sh run <tier> <task-file>        # dosya yazar (accept-edits), temiz ağaç şart
#   agy-run.sh run --worktree <tier> <task>  # geçici worktree'de çalışır; sonuç yama olarak ana ağaca
#                                            # uygulanır (ana ağaç kirli olabilir; paralel iş için; kilitten muaf)
#   agy-run.sh consult <task-file> [tier]    # danışma; dosya değiştirmemeli (varsayılan carbon-medium)
#   agy-run.sh rollback <task-file> [--yes]  # yalnızca bu görevin dokunduğu dosyaları geri alır; --yes olmadan
#                                            # kuru çalışma (listeler). git clean yok; HEAD ilerlemişse reddeder.
#                                            # worktree modunda yalnızca uygulanan yamayı geri alır.
#   agy-run.sh swarm --worktree <şef-tier> <brief>  # DENEYSEL (yalnızca kalibrasyon projesi, SKILL.md §1): orkestratör
#                                            # (şef) modelle çok ajanlı çalışma; --worktree ve temiz ağaç ZORUNLU.
#                                            # şef-tier: neon|neon-high → gemini-pro-orchestrator-neon,
#                                            #           carbon|carbon-high → gemini-pro-orchestrator (Orchestrator (Carbon))
#                                            # izin/mod run ile aynı (--mode accept-edits); varsayılan AGY_TIMEOUT 5400 sn
#   agy-run.sh verdict <görev> kabul|ret|duzeltme [--tur n] [--bulgu b/k/r] [--not "..."]
#                      [--yol orkestra|merdiven|hizli|swarm|inceleme|plan|tarama|altyapi|ab-flash|ab-hydrogen] [--tier <tier>]
#                      [--sinif kod|gereksinim|brief|plan|test|izin|ortam|bagimlilik|kapsam|mimari|?]
#                      [--kacak <n>] [--dogrulandi "<neden>"]
#                                            # Opus'un kabul/ret kararı → pulse.tsv `verdict` satırı (model/tier görevin son agy satırından).
#                                            # Doğrulanır: sonuç/tur/bulgu biçimi; ret için --sinif ZORUNLU; görev dosyasında
#                                            # `KRİTİK: evet` ise kabul için --bulgu ZORUNLU; son agy satırı exit≠0 ise kabul için --dogrulandi.
#                                            # yol/sinif/kacak/dogrulandi `not` sütununa key=value olarak yazılır (şema değişmez);
#                                            # açık --yol, --not içindeki yol=<..>'u ezer. Görev yolu kanonik yolla eşlenir; ret kaydı
#                                            # verdict'e verilen dosyanın yolu + güncel sha'sıdır; "son agy satırı" run|swarm'dan seçilir (yoksa consult).
#   agy-run.sh status <görev>                # son çağrının durumu; son satır DURUM=calisiyor | DURUM=bitti exit=<n> out=<yol> | DURUM=yok
#   agy-run.sh pending [--since YYYY-MM-DD] [--proje ad] [--dalga ad]
#                                            # pulse.tsv'de verdict'i olmayan run/swarm görevleri; son satır VERDICTSIZ=<n>
#   agy-run.sh split-plan <plan.md> [--brief <brief.md>] [--out <dizin>]
#                                            # planı ### Tn bloklarına böler, alan/enum/REFERANS/sözleşme eşlemesini doğrular,
#                                            # <plan>-Tn.md yazar; TIER/MODEL satırları atılır. Geçersizse dosya yazılmaz, exit 1.
#   agy-run.sh attach-diff <görev.md> <diff>  # görev dosyasının SONUNA "## DIFF" + diff ekler (başlık/içerik korunur; >15360 bayt → exit 2; AGY_DIFF_BUYUK=1 ile sınır 28000)
#   agy-run.sh install-hooks [repo] [--force] # commit-msg kancasını (Co-Authored-By reddi) repoya kurar; yalnız şablon projesi
#                                            # (AGENTS.md + docs/AI_WORKFLOW.md) ya da --force
#   agy-run.sh usage                         # agy kota durumu (agent turu başlatmaz), önbelleğe yazar
#   agy-run.sh permcheck                     # headless izin testi (git grep, dotnet); permcheck.txt'ye yazar
#   agy-run.sh which                         # kullanılacak agy yolunu yazdırır (kurulum kontrolü)
#
# tier: carbon-high | carbon-medium | carbon-low   (gemini-4-carbon-*; xhigh YOK; kısayol carbon = carbon-high)
#       hydrogen-xhigh | hydrogen-high | hydrogen-medium | hydrogen-low   (kısayol hydrogen = hydrogen-high)
#       argon*/flash*: KALDIRILDI (2026-11-30), exit 2 + yönlendirme mesajı
#       neon-xhigh | neon-high | neon-medium | neon-low   (gemini-4-neon-*; kısayol neon = neon-high)
#       sonnet-high | sonnet-medium | sonnet-low   (claude-sonnet-5-5-*, Google kotasından)
#       opus-high | opus-medium | opus-low         (claude-opus-5-5-*, Google kotasından)
#       gpt-oss                                    (gpt-oss-120b-medium, Claude/GPT kovasından)
#   Kısayollar: carbon = carbon-high, neon = neon-high, hydrogen = hydrogen-high, sonnet = sonnet-medium, opus = opus-high
#
# Çıkış kodları:
#   0 başarılı | 1 başarısız/timeout (split-plan: geçersiz plan da exit 1) | 2 kullanım/ön koşul hatası (kilit dolu, xhigh nedensiz, kör tekrar, doğrulama hatası dahil; split-plan hariç)
#   3 belirsiz (boş çıktı ya da consult dosya değiştirdi: git diff ile kontrol et)
#   4 KOTA/KAPASİTE (bu tier'ı fallback zincirine göre atla; aynı komutu tekrarlama)
#
# run/consult/swarm çağrısı:
#   - Arşiv: $ORCH_STATE_DIR/runs/<görev>/<YYYYmmdd-HHMMSS>-<cmd>-<tier>.{out.txt,err.log,out.json,rc} (ezilmez).
#     Eski $task.out.txt/.err.log/.out.json yolları geriye uyum için aynen yazılır. `.running` işaretçisi çağrı süresince durur;
#     `.rc` trap EXIT ile her durumda (timeout/hata dahil) yazılır.
#   - SON stdout satırı her zaman: AGY_SONUC exit=<n> sinif=<exit3_sinif|-> sure=<sn> out=<arşiv out.txt>  (exit = süreç çıkış kodu)
#   - Kilit: consult, swarm ve --worktree OLMAYAN run, $ORCH_STATE_DIR/agy.lock dizinini alır; doluysa exit 2.
#     Sahibi ölü (pid okunur, kill -0 başarısız) kilit yaşa bakılmadan, pid okunamıyorsa yaş >= AGY_TIMEOUT+300 sn olunca otomatik
#     temizlenir (mv ile atomik; başkası aldıysa exit 2). Aynı görevle paralel `--worktree` çağrısı desteklenmez (görev yanı dosyalar paylaşılır).
#   - consult konsolu: BULGU_SAYISI=<n>, bulgu satırlarının tamamı, TAM_CIKTI=<yol> (tam çıktı dosyada); kod çiti içi sayılmaz;
#     `- `/`* `/`> ` öneki ve ** vurgusu kabul. Bulgu yok + temiz `BULGU YOK` → 0; biçim dışıysa BULGU_SAYISI=? + BICIM_DISI=1 + ilk 80 satır.
#     AGY_CONSULT_FULL=1: SATIR=<n>, TAM_CIKTI=<yol>, `#`/`##`/`###` ÖZET bölümü (aynı/üst seviye başlıkta biter; alt başlıklar dahil).
#   - İnceleme consult'unda (görevde `İŞ TÜRÜ: review`) KONTROL LİSTESİ: ve BAĞLAM: satırları şart (yoksa exit 2); AGY_TIMEOUT yoksa varsayılan 600 sn.
#   - run + *-xhigh: görevde `KRİTİK: evet` ya da `XHIGH NEDENİ: <metin>` ya da AGY_XHIGH_NEDEN şart (yoksa exit 2); pulse not'a xhigh_neden=.
#   - Kör tekrar: aynı (kanonik) görev yolu + aynı sha256 + aynı tier daha önce exit 1 ile bitti ya da verdict ret ise run exit 2
#     ($ORCH_STATE_DIR/attempts.tsv; exit 3/4 kaydedilir ama engellemez); görev dosyasını düzelt ya da tier değiştir; zorlamak için AGY_TEKRAR=1.
#
# Not: agy'de effort slug'ın parçasıdır (ör. gemini-4-carbon-high); --effort bayrağı yok.
# Claude Code Bash çağrıları arasında ortam değişkenleri korunmaz; gerekirse aynı satırda ver:
#   AGY_TIMEOUT=1500 agy-run.sh run carbon-high /tmp/agy-tasks/T1.md
#   AGY_CONSULT_FULL=1  consult yanıt sınırını kaldırır (yalnızca §6a plan consult'u)
#   AGY_JSON=0          agy'yi düz metin modunda çalıştır (varsayılan: --output-format json → token sayısı nabza yazılır)
#   AGY_POOL=0          çağrı öncesi/sonrası havuz (/usage) okumasını kapat (her biri ~3 sn)
#   AGY_XHIGH_NEDEN="..." xhigh run için neden (görev dosyasında yoksa)
#   AGY_TEKRAR=1        kör tekrar korumasını atla
# Nabız: her run/consult/swarm çağrısı usage-log.tsv'ye (geriye uyum) VE pulse.tsv'ye bir `agy` satırı yazar (pulse.sh).
# Test: scripts/tests/test-agy-run.sh (sahte AGY_BIN + geçici ORCH_STATE_DIR; gerçek nabza yazmaz).
set -uo pipefail

# Windows Git Bash: "/usage" gibi argümanların yola çevrilmesini engelle
export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL="*"
# agy yolu: önce AGY_BIN, sonra PATH, sonra bilinen kurulum yerleri.
# (Windows'ta winget PATH'i günceller ama zaten açık uygulamalar eski PATH'le çalışmaya devam eder.)
resolve_agy() {
  if [ -n "${AGY_BIN:-}" ]; then echo "$AGY_BIN"; return; fi
  if command -v agy >/dev/null 2>&1; then echo "agy"; return; fi
  local c
  for c in "${LOCALAPPDATA:-$HOME/AppData/Local}"/Microsoft/WinGet/Packages/Google.AntigravityCLI_*/agy.exe \
           "${LOCALAPPDATA:-$HOME/AppData/Local}"/Microsoft/WinGet/Links/agy.exe \
           "${LOCALAPPDATA:-$HOME/AppData/Local}"/agy/bin/agy.exe \
           "$HOME/.local/bin/agy" /usr/local/bin/agy /opt/homebrew/bin/agy; do
    [ -x "$c" ] && { echo "$c"; return; }
  done
  echo "agy"
}
AGY_BIN="$(resolve_agy)"
TIMEOUT_SECS="${AGY_TIMEOUT:-900}"
MAX_REPLY_BYTES=3000
TASKS_DIR="/tmp/agy-tasks"
STATE_DIR="${ORCH_STATE_DIR:-$HOME/.claude/orchestra}"
LOG="$STATE_DIR/usage-log.tsv"
USAGE_CACHE="$STATE_DIR/agy-usage.txt"
DIR="$(cd "$(dirname "$0")" && pwd)"
# Nabız yazıcısı (pulse.tsv). Yoksa sessizce atlanır; agy-run.sh davranışı değişmez.
if [ -f "$DIR/pulse.sh" ]; then . "$DIR/pulse.sh"
else pulse_append() { :; }; pulse_project() { echo "?"; }; pulse_seviye() { echo "?"; }; fi
PULSE_FILE="${PULSE_FILE:-$STATE_DIR/pulse.tsv}"
QUOTA_RE='quota|exhausted|RESOURCE_EXHAUSTED|MODEL_CAPACITY|rate.?limit|(^|[^0-9])429([^0-9]|$)|resume using this model|baseline quota'

die() { echo "HATA: $*" >&2; exit 2; }
mkdir -p "$STATE_DIR" || die "$STATE_DIR oluşturulamadı."
[ -f "$LOG" ] || printf 'ts\tcmd\ttier\tslug\tsecs\trc\texit\ttask\n' > "$LOG"

slug_for() {
  case "$1" in
    carbon) echo "gemini-4-carbon-high" ;;
    carbon-high|carbon-medium|carbon-low) echo "gemini-4-$1" ;;
    carbon-xhigh) echo "HATA: carbon-xhigh yok (Carbon yalnızca high|medium|low). Yerine: carbon-high ya da neon-xhigh." >&2; return 2 ;;
    argon|argon-*) echo "HATA: $1 kaldırıldı (2026-11-30, Antigravity). Yerine: carbon-high." >&2; return 2 ;;
    flash|flash-high|flash-medium) echo "HATA: $1 kaldırıldı (2026-11-30, Antigravity). Yerine: hydrogen-medium." >&2; return 2 ;;
    flash-low) echo "HATA: flash-low kaldırıldı (2026-11-30, Antigravity). Yerine: hydrogen-low." >&2; return 2 ;;
    hydrogen) echo "gemini-4-hydrogen-high" ;;
    hydrogen-xhigh|hydrogen-high|hydrogen-medium|hydrogen-low) echo "gemini-4-$1" ;;
    neon) echo "gemini-4-neon-high" ;;
    neon-xhigh|neon-high|neon-medium|neon-low) echo "gemini-4-$1" ;;
    sonnet) echo "claude-sonnet-5-5-medium" ;;
    opus)   echo "claude-opus-5-5-high" ;;
    sonnet-high|sonnet-medium|sonnet-low) echo "claude-sonnet-5-5-${1#sonnet-}" ;;
    opus-high|opus-medium|opus-low)       echo "claude-opus-5-5-${1#opus-}" ;;
    gpt-oss) echo "gpt-oss-120b-medium" ;;
    *) return 1 ;;
  esac
}

# timeout aracı (Windows timeout.exe sahte olduğu için sınanır)
TO=""
if command -v timeout >/dev/null 2>&1; then TO="timeout"
elif command -v gtimeout >/dev/null 2>&1; then TO="gtimeout"; fi
if [ -n "$TO" ] && ! "$TO" 1 true >/dev/null 2>&1; then TO=""; fi

run_agy() { # $1=out $2=err, gerisi agy argümanları
  local out="$1" err="$2"; shift 2
  if [ -n "$TO" ]; then "$TO" "$TIMEOUT_SECS" "$AGY_BIN" "$@" </dev/null >"$out" 2>"$err"
  else "$AGY_BIN" "$@" </dev/null >"$out" 2>"$err"; fi
}

strip_ansi() { sed -E 's/\x1B\[[0-9;?]*[A-Za-z]//g; s/\r//g'; }
# Ekrana basılan çıktıda olası sırları maskele (token, anahtar, Authorization, bağlantı şifresi).
redact() { sed -E 's/(Bearer|Authorization:)[[:space:]]+[^[:space:]]+/\1 ***/Ig; s/((api[_-]?key|token|secret|password|pwd)["'"'"']?[[:space:]]*[:=][[:space:]]*["'"'"']?)[^"'"'"'[:space:];,]+/\1***/Ig; s/(AIza|sk-|ghp_|xox[bp]-)[A-Za-z0-9_-]{8,}/\1***/g'; }

# ---- nabız yardımcıları ----
# Görev dosyasından tek alan oku (yoksa ?). $1=ERE anahtar, $2=dosya, $3=izinli değer ERE, $4=dönüşüm (lower|upper|none)
task_field() {
  local v
  v="$(tr -d '\r' < "$2" 2>/dev/null | grep -a -m1 -o -E "($1)[[:space:]]*:[[:space:]]*[^[:space:]·]+" | head -n1 | sed -E 's/^[^:]*:[[:space:]]*//')"
  # Türkçe güvenli küçültme: İ/ı → i (tr yalnızca ASCII bilir; "KRİTİK" → "kritik")
  case "${4:-none}" in lower) v="$(printf '%s' "$v" | sed 's/İ/i/g; s/ı/i/g' | tr 'A-Z' 'a-z')" ;; upper) v="$(printf '%s' "$v" | tr 'a-z' 'A-Z')" ;; esac
  if [ -n "$v" ] && printf '%s' "$v" | grep -q -E "$3"; then printf '%s' "$v"; else printf '?'; fi
}
# Havuz: slug'dan havuz adı; önbellekten haftalık kalan %.
pool_of_slug() { case "$1" in claude-*|gpt-*) echo claude ;; *) echo gemini ;; esac; }
pool_pct() {
  local pat v
  case "$1" in claude) pat='^Claude and GPT.*Weekly' ;; *) pat='^Gemini Models.*Weekly' ;; esac
  v="$(grep -a -i -E "$pat" "$USAGE_CACHE" 2>/dev/null | head -n1 | grep -a -Eo '[0-9]+%' | head -n1 | tr -d '%')"
  [ -n "$v" ] && echo "$v" || echo "?"
}
# agy usage ~3 sn (2026-11-21 ölçümü, <=5 sn); AGY_POOL=0 ile kapatılır. Başarısızsa ?.
pool_snapshot() {
  [ "${AGY_POOL:-1}" = "0" ] && { echo "?"; return; }
  if bash "$DIR/agy-run.sh" usage >/dev/null 2>&1; then pool_pct "$(pool_of_slug "$1")"; else echo "?"; fi
}
# "dosya eklenen silinen": stdin numstat (ekl<TAB>sil<TAB>yol)
numstat_sum() { awk -F'\t' 'NF>=3{f++; if($1~/^[0-9]+$/)a+=$1; if($2~/^[0-9]+$/)d+=$2} END{printf "%d %d %d", f+0, a+0, d+0}'; }


# ---- v3 yardımcıları ----
# MSYS_NO_PATHCONV açık olduğu için git.exe/node'a giden yollar Windows biçiminde olmalı (pwd -W).
# $1 dizin ya da dosya: dizinse Windows biçimli mutlak yol, dosyaysa dizini çevrilip ad eklenir. CDPATH sıfırlanır, `cd --` kullanılır.
winpath() {
  local p="${1//\\//}" b="" d
  if [ -f "$p" ]; then b="/$(basename -- "$p")"; p="$(dirname -- "$p")"; fi
  d="$( CDPATH= cd -- "$p" 2>/dev/null && { pwd -W 2>/dev/null || pwd; } )" || return 1
  [ -n "$d" ] || return 1
  printf '%s%s\n' "$d" "$b"
}
# Görev dosyasının kanonik yolu (mutlak, `/` ayraçlı); dosya değilse boş + exit 1.
canon_file() { [ -f "${1//\\//}" ] || return 1; winpath "$1"; }
# MSYS sanal yollarını (/tmp, /c/...) sembolik bağları çözmeden ve hedef yokken de yerel OS yoluna çevirir.
hostpath() {
  [ -n "${1:-}" ] || return 1
  if command -v cygpath >/dev/null 2>&1; then cygpath -w -- "$1" 2>/dev/null
  else printf '%s\n' "$1"; fi
}
# Dosya yazan alt komutlar (attach-diff, split-plan, install-hooks, run/consult/swarm) için izinli hedef denetimi.
# $1=hedef yol, $2=md|file|dir|hooks, $3=git common-dir (yalnız hooks modunda).
guard_write_target() {
  local gw_raw="${1:-}" gw_mode="${2:-md}" gw_hooks="${3:-}" gw_s
  [ -n "$gw_raw" ] || die "izinli klasör dışına yazma reddedildi: $gw_raw"
  gw_s="${gw_raw//\\//}"
  while [ "${#gw_s}" -gt 1 ] && [ "${gw_s%/}" != "$gw_s" ] && ! [[ "$gw_s" =~ ^[A-Za-z]:/$ ]]; do gw_s="${gw_s%/}"; done
  [ -L "$gw_s" ] && die "izinli klasör dışına yazma reddedildi: $gw_raw"
  command -v node >/dev/null 2>&1 || die "node bulunamadı."
  local gw_target gw_tp="" gw_tl="" gw_gtop="" gw_hh=""
  gw_target="$(hostpath "$gw_raw")" || die "izinli klasör dışına yazma reddedildi: $gw_raw"
  if [ "$gw_mode" = "hooks" ]; then
    [ -n "$gw_hooks" ] || die "izinli klasör dışına yazma reddedildi: $gw_raw"
    gw_s="${gw_hooks//\\//}"
    while [ "${#gw_s}" -gt 1 ] && [ "${gw_s%/}" != "$gw_s" ] && ! [[ "$gw_s" =~ ^[A-Za-z]:/$ ]]; do gw_s="${gw_s%/}"; done
    [ -L "$gw_s" ] && die "izinli klasör dışına yazma reddedildi: $gw_raw"
    [ -L "$gw_s/hooks" ] && die "izinli klasör dışına yazma reddedildi: $gw_raw"
    gw_hh="$(hostpath "$gw_hooks")" || die "izinli klasör dışına yazma reddedildi: $gw_raw"
  else
    gw_tp="$(hostpath "$(dirname -- "$TASKS_DIR")")" || gw_tp=""
    gw_tl="$(basename -- "$TASKS_DIR")"
    if gw_gtop="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -n "$gw_gtop" ]; then
      gw_gtop="${gw_gtop%$'\r'}"
      gw_gtop="$(hostpath "$gw_gtop")" || gw_gtop=""
    else
      gw_gtop=""
    fi
  fi
  node -e '
    const fs = require("fs"), path = require("path");
    const [mode, targetRaw, tasksParentRaw, tasksLeaf, gitTopRaw, hooksRaw, rawArg] = process.argv.slice(1);
    const isWin = process.platform === "win32";
    const hasBadColon = p => {
      if (!p) return false;
      const s = p.replace(/^[a-zA-Z]:(?=[\\/])/, "");
      return s.includes(":") || s.includes("\uf03a");
    };
    if (hasBadColon(rawArg) || hasBadColon(targetRaw)) process.exit(2);
    const norm = p => {
      let r = p.replace(/\\/g, "/");
      if (isWin) r = r.replace(/^\/\/\?\/unc\//i, "//").replace(/^\/\/\?\//, "").toLowerCase();
      if (r.length > 1 && !/^[a-z]:\/$/i.test(r)) r = r.replace(/\/+$/, "");
      return r;
    };
    const cleanRaw = p => {
      if (!p) return "";
      let r = p.replace(/([^\\/])[\\/]+/g, "$1/");
      while (r.length > 1 && /[\\/]/.test(r[r.length - 1]) && !/^[a-zA-Z]:[\\/]$/.test(r)) r = r.slice(0, -1);
      return r;
    };
    const lstatOrNull = p => {
      try { return fs.lstatSync(p); }
      catch (e) { if (e && (e.code === "ENOENT" || e.code === "ENOTDIR")) return null; throw e; }
    };
    const canonPath = (raw, mustBeDir) => {
      if (hasBadColon(raw)) return null;
      const t = cleanRaw(raw);
      if (!t || /^[a-zA-Z]:(?![\\/])/.test(t) || hasBadColon(t)) return null;
      const st = lstatOrNull(t);
      if (st) {
        if (st.isSymbolicLink()) return null;
        if (mustBeDir && !st.isDirectory()) return null;
        try { return norm(fs.realpathSync.native(t)); } catch (_) { return null; }
      }
      let cur = t;
      const tail = [];
      while (true) {
        const idx = Math.max(cur.lastIndexOf("/"), cur.lastIndexOf("\\"));
        let parent, base;
        if (idx < 0) { parent = "."; base = cur; }
        else if (idx === 0) { parent = cur[0]; base = cur.slice(1); }
        else if (idx === 2 && /^[a-zA-Z]:[\\/]/.test(cur)) { parent = cur.slice(0, 3); base = cur.slice(3); }
        else { parent = cur.slice(0, idx); base = cur.slice(idx + 1); }
        if (base === ".") { cur = parent; }
        else {
          if (!base || base === ".." || (isWin && /[. ]$/.test(base))) return null;
          tail.unshift(base);
          cur = parent;
        }
        const pst = lstatOrNull(cur);
        if (pst) {
          if (!pst.isDirectory()) {
            try { if (!fs.statSync(cur).isDirectory()) return null; } catch (_) { return null; }
          }
          try {
            const realParent = norm(fs.realpathSync.native(cur));
            const joined = tail.map(s => isWin ? s.toLowerCase() : s).join("/");
            return joined ? realParent.replace(/\/+$/, "") + "/" + joined : realParent;
          } catch (_) { return null; }
        }
        if (cur === "." || cur === "/" || /^[a-zA-Z]:[\\/]?$/.test(cur)) return null;
      }
    };
    const canonAllowedRoot = (baseRaw, subParts) => {
      if (!baseRaw) return null;
      let curDisk;
      try {
        if (!fs.statSync(baseRaw).isDirectory()) return null;
        curDisk = fs.realpathSync.native(baseRaw);
      } catch (_) { return null; }
      for (let i = 0; i < subParts.length; i++) {
        const part = subParts[i];
        if (!part) return null;
        const expected = norm(curDisk).replace(/\/+$/, "") + "/" + (isWin ? part.toLowerCase() : part);
        const nextDisk = path.join(curDisk, part);
        const st = lstatOrNull(nextDisk);
        if (!st) {
          const rest = subParts.slice(i + 1).map(s => "/" + (isWin ? s.toLowerCase() : s)).join("");
          return expected + rest;
        }
        if (st.isSymbolicLink() || !st.isDirectory()) return null;
        try {
          const rp = fs.realpathSync.native(nextDisk);
          if (norm(rp) !== expected) return null;
          curDisk = rp;
        } catch (_) { return null; }
      }
      return norm(curDisk);
    };
    if (mode === "hooks") {
      if (hasBadColon(hooksRaw)) process.exit(2);
      const cTrim = cleanRaw(hooksRaw);
      const cSt = lstatOrNull(cTrim);
      if (!cSt || cSt.isSymbolicLink() || !cSt.isDirectory()) process.exit(2);
      const canonHooks = canonAllowedRoot(cTrim, ["hooks"]);
      if (!canonHooks) process.exit(2);
      const canonDst = canonPath(targetRaw, false);
      if (!canonDst || hasBadColon(canonDst)) process.exit(2);
      const dstSt = lstatOrNull(cleanRaw(targetRaw));
      if (dstSt && !dstSt.isFile()) process.exit(2);
      if (canonDst !== canonHooks.replace(/\/+$/, "") + "/commit-msg") process.exit(2);
      process.exit(0);
    }
    const roots = [];
    const rTasks = canonAllowedRoot(tasksParentRaw, [tasksLeaf]);
    if (rTasks) roots.push(rTasks);
    const rGit = canonAllowedRoot(gitTopRaw, [".claude", "tasks"]);
    if (rGit) roots.push(rGit);
    if (!roots.length) process.exit(2);
    const canon = canonPath(targetRaw, mode === "dir");
    if (!canon || hasBadColon(canon)) process.exit(2);
    if (mode === "md" && (!/\.md$/i.test(cleanRaw(targetRaw)) || !/\.md$/i.test(canon))) process.exit(2);
    const ok = mode === "dir"
      ? roots.some(r => canon === r || canon.startsWith(r + "/"))
      : roots.some(r => canon.startsWith(r + "/"));
    process.exit(ok ? 0 : 2);
  ' "$gw_mode" "$gw_target" "$gw_tp" "$gw_tl" "$gw_gtop" "$gw_hh" "$gw_raw" 2>/dev/null \
    || die "izinli klasör dışına yazma reddedildi: $gw_raw"
}
guard_sidecar_symlinks() {
  local sf hp existing=()
  for sf in "$1.base" "$1.out.json" "$1.err.log" "$1.out.txt" "$1.patch" "$1.patch.applied" "$1.files"; do
    if [ -L "$sf" ] || [ -d "$sf" ]; then
      die "izinli klasör dışına yazma reddedildi: $sf"
    fi
    if [ -e "$sf" ]; then
      hp="$(hostpath "$sf")" || die "izinli klasör dışına yazma reddedildi: $sf"
      existing+=("$hp")
    fi
  done
  if [ "${#existing[@]}" -gt 0 ]; then
    node -e '
      const fs = require("fs");
      for (const p of process.argv.slice(1)) {
        try {
          const st = fs.lstatSync(p);
          if (st.isSymbolicLink() || !st.isFile()) process.exit(2);
        } catch (e) { if (!e || e.code !== "ENOENT") process.exit(2); }
      }
    ' "${existing[@]}" 2>/dev/null || die "izinli klasör dışına yazma reddedildi: $1"
  fi
}
# git status --porcelain -z çıktısını tek satır, kaçışsız UTF-8 envanter satırlarına çevirir (yeniden adlandırmada: XY eski -> yeni).
# Satır sonu (\r/\n) veya sekme (\t) içeren dosya adları envantere yazılmaz; stderr uyarısıyla atlanır.
git_porcelain_inv() {
  local tmp rc=0
  tmp="$(mktemp)" || return 1
  git -c core.quotepath=false status --porcelain -z --untracked-files=all -- . ':(exclude).claude' > "$tmp" || rc=$?
  if [ "$rc" -ne 0 ]; then
    rm -f -- "$tmp"
    return "$rc"
  fi
  node -e '
    const fs = require("fs");
    const buf = fs.readFileSync(0);
    const parts = [];
    let start = 0;
    for (let i = 0; i < buf.length; i++) {
      if (buf[i] === 0) {
        parts.push(buf.subarray(start, i));
        start = i + 1;
      }
    }
    if (start < buf.length) parts.push(buf.subarray(start));
    const out = [];
    for (let i = 0; i < parts.length; i++) {
      const rec = parts[i].toString("utf8");
      if (!rec) continue;
      if (rec.length < 4 || rec[2] !== " ") {
        process.stderr.write("UYARI: geçersiz envanter kaydı atlandı\n");
        continue;
      }
      const st = rec.slice(0, 2);
      const p1 = rec.slice(3);
      if (st[0] === "R" || st[0] === "C" || st[1] === "R" || st[1] === "C") {
        if (i + 1 >= parts.length) {
          process.stderr.write("UYARI: eksik yeniden adlandırma kaydı atlandı\n");
          continue;
        }
        const p2 = parts[++i].toString("utf8");
        if (!p2) {
          process.stderr.write("UYARI: boş yeniden adlandırma kaynağı atlandı\n");
          continue;
        }
        if (/[\r\n\t]/.test(p1) || /[\r\n\t]/.test(p2)) {
          process.stderr.write("UYARI: satır sonu veya sekme içeren dosya adı envantere yazılmadı (rollback kapsamaz)\n");
          continue;
        }
        out.push(st + " " + p2 + " -> " + p1);
      } else {
        if (/[\r\n\t]/.test(p1)) {
          process.stderr.write("UYARI: satır sonu veya sekme içeren dosya adı envantere yazılmadı (rollback kapsamaz)\n");
          continue;
        }
        out.push(st + " " + p1);
      }
    }
    if (out.length) process.stdout.write(out.join("\n") + "\n");
  ' < "$tmp" || rc=$?
  rm -f -- "$tmp"
  return "$rc"
}
sha_of() { sha256sum 2>/dev/null < "$1" | cut -d' ' -f1; }
# Sekme/CR/LF → boşluk (TSV ve ';' ayraçlı not için tek satır).
oneline() { local v="$1"; v="${v//$'\t'/ }"; v="${v//$'\r'/ }"; v="${v//$'\n'/ }"; printf '%s' "$v"; }
# İlk $2 KARAKTER (UTF-8 güvenli; çok baytlı karakter ortadan kesilmez).
utf8_trunc() {
  local v="$1" n="$2" r
  r="$( LC_ALL=C.UTF-8; printf '%s' "${v:0:$n}" )"
  if command -v iconv >/dev/null 2>&1; then r="$(printf '%s' "$r" | iconv -f UTF-8 -t UTF-8 -c 2>/dev/null)"; fi
  printf '%s' "$r"
}
# Görev dosyasında KRİTİK: evet|hayır (yoksa ?)
task_kritik() { task_field 'KRİTİK|KRITIK' "$1" '^(evet|hayir|hayır)$' lower; }
# Kör tekrar kaydı: ts, görev yolu, görev sha256, tier, cmd, sonuç (exit sayısı ya da ret)
ATTEMPTS="$STATE_DIR/attempts.tsv"
attempts_append() { # $1=yol $2=sha $3=tier $4=cmd $5=sonuç; boş sha → yazılmaz (stderr uyarı)
  if [ -z "$2" ]; then echo "UYARI: attempts.tsv'ye yazılmadı (sha256 hesaplanamadı): $1" >&2; return 0; fi
  # Başlık yarışsız: yalnızca dosya yoksa noclobber ile oluşturulur; boş dosya varsa eklenir (`>` ile ezme yok).
  if [ ! -s "$ATTEMPTS" ]; then
    ( set -C; printf 'ts\tgorev\tsha256\ttier\tcmd\tsonuc\n' > "$ATTEMPTS" ) 2>/dev/null \
      || [ -s "$ATTEMPTS" ] || printf 'ts\tgorev\tsha256\ttier\tcmd\tsonuc\n' >> "$ATTEMPTS"
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(date +%s)" "$1" "$2" "$3" "$4" "$5" >> "$ATTEMPTS"
}
# Kilit (consult, swarm, --worktree olmayan run): $STATE_DIR/agy.lock dizini (mkdir atomik). trap EXIT serbest bırakır.
LOCK_DIR="$STATE_DIR/agy.lock"; LOCK_HELD=0
lock_busy() { echo "başka agy çağrısı sürüyor: $1 ($2)" >&2; exit 2; }
acquire_lock() { # $1=cmd
  local info lpid lcmd lstart now age tries=0 stale st_info
  mkdir -p "$STATE_DIR" 2>/dev/null
  while :; do
    if mkdir "$LOCK_DIR" 2>/dev/null; then LOCK_HELD=1; break; fi   # mkdir'den hemen sonra: sinyal gelse bile trap bırakır
    tries=$((tries+1))
    if [ ! -d "$LOCK_DIR" ]; then   # kilit tam o anda silindi ya da dizin yazılamıyor: bir kez daha dene
      [ "$tries" -le 1 ] && continue
      echo "HATA: kilit oluşturulamadı: $LOCK_DIR" >&2; exit 2
    fi
    [ "$tries" -le 5 ] || lock_busy "?" "?"
    info="$(cat "$LOCK_DIR/info" 2>/dev/null)"
    read -r lpid lcmd lstart <<< "$info"
    case "$lpid" in ''|*[!0-9]*) lpid="" ;; esac
    case "$lstart" in ''|*[!0-9]*) lstart="$(stat -c %Y "$LOCK_DIR" 2>/dev/null || date +%s)" ;; esac
    now="$(date +%s)"; age=$(( now - lstart ))
    if [ -n "$lpid" ]; then
      kill -0 "$lpid" 2>/dev/null && lock_busy "${lcmd:-?}" "$lpid"   # sahibi yaşıyor
    else
      [ "$age" -ge $(( TIMEOUT_SECS + 300 )) ] || lock_busy "${lcmd:-?}" "?"   # pid okunamıyor: yaş kuralı
    fi
    # Sahibi ölü (ya da pid'siz ve eski): atomik temizlik. mv başarısızsa başkası temizledi/aldı → döngü yeniden dener.
    stale="$LOCK_DIR.stale.$$"; rm -rf "$stale" 2>/dev/null
    if mv "$LOCK_DIR" "$stale" 2>/dev/null; then
      st_info="$(cat "$stale/info" 2>/dev/null)"
      if [ "$st_info" = "$info" ]; then
        echo "NOT: ölü kilit temizlendi (pid ${lpid:-?}, ${age}s önce): $LOCK_DIR" >&2
        rm -rf "$stale"
      else   # araya başkası yeni kilit koymuş: taşınan kopyayı SİL (geri mv yeni kilidin İÇİNE taşırdı) ve çekil
        rm -rf "$stale"
        lock_busy "?" "?"
      fi
    fi
  done
  printf '%s %s %s\n' "$$" "$1" "$(date +%s)" > "$LOCK_DIR/info"
}
cmd="${1:-}"; shift || true
if [ "$cmd" = "which" ]; then
  if command -v "$AGY_BIN" >/dev/null 2>&1 || [ -x "$AGY_BIN" ]; then echo "$AGY_BIN"; exit 0; fi
  echo "agy bulunamadı" >&2; exit 2
fi
# ---------- verdict (git/agy gerekmez): Opus'un kabul/ret kararı → pulse.tsv ----------
if [ "$cmd" = "verdict" ]; then
  vtask="${1:-}"; vres="${2:-}"
  vusage='Kullanım: agy-run.sh verdict <görev> kabul|ret|duzeltme [--tur n] [--bulgu b/k/r] [--not "..."] [--yol orkestra|merdiven|hizli|swarm|inceleme|plan|tarama|altyapi|ab-flash|ab-hydrogen] [--tier <tier>] [--sinif kod|gereksinim|brief|plan|test|izin|ortam|bagimlilik|kapsam|mimari|?] [--kacak n] [--dogrulandi "neden"]'
  [ -n "$vtask" ] || die "$vusage"
  case "$vres" in kabul|ret|duzeltme) ;; *) die "$vusage" ;; esac
  shift 2
  v_tur="?"; v_bulgu="?"; v_not="-"; v_yol=""; v_tier_o=""; v_sinif=""; v_kacak=""; v_dogr=""
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || die "$vusage"
    case "$1" in
      --tur)        v_tur="$2" ;;
      --bulgu)      v_bulgu="$2" ;;
      --not)        v_not="$2" ;;
      --yol)        v_yol="$2" ;;
      --tier)       v_tier_o="$2" ;;
      --sinif)      v_sinif="$2" ;;
      --kacak)      v_kacak="$2" ;;
      --dogrulandi) v_dogr="$2" ;;
      *) die "$vusage" ;;
    esac
    shift 2
  done
  # Sekme/CR/LF → boşluk (pulse.tsv satırı ve ';' ayraçlı not bozulmasın)
  v_not="$(oneline "$v_not")"; v_sinif="$(oneline "$v_sinif")"; v_dogr="$(oneline "$v_dogr")"
  printf '%s' "$v_tur" | grep -q -E '^[0-9]+$|^\?$' || die "--tur sayı olmalı: $v_tur"
  printf '%s' "$v_bulgu" | grep -q -E '^[0-9?]+/[0-9?]+/[0-9?]+$|^\?$' || die "--bulgu b/k/r biçiminde olmalı (ör. 5/3/2; bilinmeyen ?): $v_bulgu"
  if [ -n "$v_yol" ]; then
    case "$v_yol" in orkestra|merdiven|hizli|swarm|inceleme|plan|tarama|altyapi|ab-flash|ab-hydrogen) ;; *) die "--yol orkestra|merdiven|hizli|swarm|inceleme|plan|tarama|altyapi|ab-flash|ab-hydrogen olmalı: $v_yol" ;; esac
  fi
  if [ -n "$v_tier_o" ]; then slug_for "$v_tier_o" >/dev/null || die "--tier geçersiz: $v_tier_o"; fi
  if [ -n "$v_sinif" ]; then
    case "$v_sinif" in kod|gereksinim|brief|plan|test|izin|ortam|bagimlilik|kapsam|mimari|"?") ;; *) die "--sinif kod|gereksinim|brief|plan|test|izin|ortam|bagimlilik|kapsam|mimari|? olmalı: $v_sinif" ;; esac
  fi
  [ "$vres" != "ret" ] || [ -n "$v_sinif" ] || die "ret için --sinif ZORUNLU (kod|gereksinim|brief|plan|test|izin|ortam|bagimlilik|kapsam|mimari|?)"
  if [ -n "$v_kacak" ]; then printf '%s' "$v_kacak" | grep -q -E '^[0-9]+$' || die "--kacak sayı olmalı: $v_kacak"; fi
  vname="$(basename -- "$vtask")"
  # Görev dosyası: yol olarak verilen dosya ise kanonik (mutlak) yolu attempts.tsv ile TAM eşlenir;
  # dosya değilse (yalnız ad) attempts.tsv'deki son kaydın dosya adı eşleşir ve dosya o kayıttaki yoldan alınır.
  vap_path=""; vap_tier=""; vap_sha=""; vfile=""; vcanon=""; vap=""
  if vcanon="$(canon_file "$vtask")"; then
    vfile="$vtask"
    [ ! -s "$ATTEMPTS" ] || vap="$(VP="$vcanon" awk -F'\t' 'NR>1 && $2==ENVIRON["VP"] {last=$0} END{print last}' "$ATTEMPTS")"
    [ -z "$vap" ] || IFS=$'\t' read -r _ _ vap_sha vap_tier _ <<< "$vap"
  else
    vcanon=""
    [ ! -s "$ATTEMPTS" ] || vap="$(VN="$vname" awk -F'\t' 'NR>1{k=$2; gsub(/\\/,"/",k); sub(/.*\//,"",k); if(k==ENVIRON["VN"]||k==ENVIRON["VN"]".md")last=$0} END{print last}' "$ATTEMPTS")"
    [ -z "$vap" ] || IFS=$'\t' read -r _ vap_path vap_sha vap_tier _ <<< "$vap"
    if [ -n "$vap_path" ] && [ -f "$vap_path" ]; then vfile="$vap_path"; vcanon="$vap_path"; fi
  fi
  if [ "$vres" = "kabul" ]; then
    if [ -z "$vfile" ]; then
      echo "UYARI: görev dosyası bulunamadı ($vname); KRİTİK/exit kabul kapıları atlandı." >&2
    elif [ "$(task_kritik "$vfile")" = "evet" ] && [ "$v_bulgu" = "?" ]; then
      die "KRİTİK kabul inceleme olmadan olmaz: --bulgu b/k/r ver (çapraz inceleme sonucu)."
    fi
  fi
  vproj="?"; git rev-parse --show-toplevel >/dev/null 2>&1 && vproj="$(pulse_project)"
  vrow=""
  # Yalnızca AYNI projedeki, test işaretsiz en son run|swarm satırı; yoksa consult satırı (inceleme görevleri); çapraz proje fallback yok.
  if [ -s "$PULSE_FILE" ]; then
    vrow="$(awk -F'\t' -v t="$vname" -v p="$vproj" '
      NR==1 { next }
      $2!="agy" || !($6==t || $6==t".md") || $3!=p { next }
      $NF ~ /(^|;)(not=)?test(;|$)/ { next }
      $9=="run" || $9=="swarm" { if ($1+0>=rts) { rts=$1+0; rl=$0 }; next }
      $9=="consult" { if ($1+0>=cts) { cts=$1+0; cl=$0 } }
      END { if (rl!="") print rl; else print cl }' "$PULSE_FILE")"
  fi
  v_exit="?"
  if [ -n "$vrow" ]; then
    IFS=$'\t' read -r _ _ v_proj v_sev v_dalga v_gorev v_model v_tier _ v_is v_zor v_boy _ v_exit _ <<< "$vrow"
  else
    echo "UYARI: $vname için bu projede ($vproj) pulse.tsv'de agy satırı yok; model/tier ? yazılır." >&2
    v_proj="$(pulse_project)"; v_sev="$(pulse_seviye)"; v_dalga="?"; v_gorev="$vname"; v_model="?"; v_tier="?"; v_is="?"; v_zor="?"; v_boy="?"
  fi
  if [ "$vres" = "kabul" ] && [ -n "$vfile" ]; then
    case "$v_exit" in ""|0|"?"|"-") ;; *) [ -n "$v_dogr" ] || die "görevin son agy çağrısı exit=$v_exit ile bitti; kabul için --dogrulandi \"<neden>\" (neyi nasıl doğruladın) ver." ;; esac
  fi
  if [ -n "$v_tier_o" ]; then v_tier="$v_tier_o"; v_model="$(slug_for "$v_tier_o")"; fi
  # not: kullanıcı notu + key=value'lar (şema değişmez); ';' ayracı olduğu için dogrulandi değerindeki ';' ',' yapılır.
  v_note_user="$v_not"
  if [ -n "$v_yol" ]; then   # açık --yol, not içindeki yol=<..>'u ezer (ikisi birden yazılmaz)
    v_note_user="$(printf '%s' "$v_note_user" | sed -E 's/(^|;)[[:space:]]*yol=[^;]*//g; s/(^|[[:space:]])yol=[^;[:space:]]*//g; s/;;+/;/g; s/^;//; s/;$//; s/^[[:space:]]+//; s/[[:space:]]+$//')"
  fi
  vparts=()
  if [ "$v_note_user" != "-" ] && [ -n "${v_note_user//[[:space:]]/}" ]; then vparts+=("$v_note_user"); fi
  if [ -n "$v_yol" ]; then vparts+=("yol=$v_yol")
  elif printf '%s' "$v_note_user" | grep -q -E '(^|[;[:space:]])yol='; then :
  else vparts+=("yol=orkestra"); echo "NOT: --yol ve not'ta yol= yok; varsayılan yol=orkestra yazıldı." >&2; fi
  [ -z "$v_sinif" ] || vparts+=("sinif=$v_sinif")
  [ -z "$v_kacak" ] || vparts+=("kacak=$v_kacak")
  [ -z "$v_dogr" ] || vparts+=("dogrulandi=$(printf '%s' "$v_dogr" | tr ';' ',')")
  v_not_final="$(IFS=';'; printf '%s' "${vparts[*]}")"
  pulse_append verdict "$v_proj" "$v_sev" "$v_dalga" "$v_gorev" "$v_model" "$v_tier" verdict "$v_is" "$v_zor" "$v_boy" "-" "-" "-" "-" "-" "-" "-" "-" "-" "$vres" "$v_tur" "$v_bulgu" "$v_not_final"
  # ret → kör tekrar kaydı: verdict'e verilen dosyanın kanonik yolu + güncel sha'sı (son tier ile): aynı dosya + aynı tier'da run engellenir.
  if [ "$vres" = "ret" ] && [ -n "$vfile" ] && [ -n "$vcanon" ]; then
    va_tier="${v_tier_o:-$vap_tier}"; [ -n "$va_tier" ] || va_tier="$v_tier"
    if [ "$va_tier" != "?" ]; then attempts_append "$vcanon" "${vap_sha:-$(sha_of "$vfile")}" "$va_tier" verdict ret; fi
  fi
  echo "== verdict: $v_gorev $v_tier → $vres (tur $v_tur, bulgu $v_bulgu)"
  exit 0
fi

# ---------- status (git/agy gerekmez): son çağrının durumu ----------
if [ "$cmd" = "status" ]; then
  stask="${1:-}"; [ -n "$stask" ] || die "Kullanım: agy-run.sh status <görev>"
  sname="$(basename "$stask")"; sname="${sname%.md}"
  sdir="$STATE_DIR/runs/$sname"
  for sf in "$sdir"/*.running; do
    [ -f "$sf" ] || continue
    spid="$(awk '{print $1; exit}' "$sf" 2>/dev/null)"
    if [ -n "$spid" ] && kill -0 "$spid" 2>/dev/null; then echo "DURUM=calisiyor"; exit 0; fi
  done
  slast="$(ls -t "$sdir"/*.rc "$sdir"/*.running 2>/dev/null | head -n 1)"
  if [ -z "$slast" ]; then echo "DURUM=yok"; exit 0; fi
  sbase="${slast%.*}"
  case "$slast" in
    *.rc) echo "DURUM=bitti exit=$(tr -d '[:space:]' < "$slast") out=$sbase.out.txt" ;;
    *)    echo "DURUM=bitti exit=? out=$sbase.out.txt" ;;   # .running var ama süreç ölü (öldürülmüş)
  esac
  exit 0
fi

# ---------- pending (git/agy gerekmez): verdict'siz run/swarm görevleri ----------
if [ "$cmd" = "pending" ]; then
  pusage='Kullanım: agy-run.sh pending [--since YYYY-MM-DD] [--proje ad] [--dalga ad]'
  p_since=""; p_proje=""; p_dalga=""
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || die "$pusage"
    case "$1" in --since) p_since="$2" ;; --proje) p_proje="$2" ;; --dalga) p_dalga="$2" ;; *) die "$pusage" ;; esac
    shift 2
  done
  since_ts=0
  if [ -n "$p_since" ]; then
    printf '%s' "$p_since" | grep -q -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' || die "--since YYYY-MM-DD olmalı: $p_since"
    since_ts="$(date -d "$p_since 00:00:00" +%s 2>/dev/null)" || die "--since tarihi çözülemedi: $p_since"
  fi
  plist=""
  if [ -s "$PULSE_FILE" ]; then
    # Aynı proje+görev için son run/swarm agy satırının SONRASINDA (pulse.tsv SATIR SIRASI; saniye çözünürlüklü ts değil) verdict satırı yoksa listelenir.
    plist="$(awk -F'\t' -v since="$since_ts" -v pr="$p_proje" -v dl="$p_dalga" '
      NR==1 { next }
      $NF ~ /(^|;)(not=)?test(;|$)/ { next }
      $2=="verdict" { k=$3 SUBSEP $6; vline[k]=NR; next }
      $2=="agy" && ($9=="run" || $9=="swarm") {
        if ($1+0<since) next; if (pr!="" && $3!=pr) next; if (dl!="" && $5!=dl) next
        k=$3 SUBSEP $6; lline[k]=NR; info[k]=$1 "\t" $3 "\t" $5 "\t" $6 "\t" $8 "\t" $14
      }
      END { for (k in info) if (!(k in vline) || vline[k]<lline[k]) print info[k] }' "$PULSE_FILE" | sort -n)"
  fi
  pn=0
  if [ -n "$plist" ]; then
    while IFS=$'\t' read -r pts pproj pdal pgor ptier pexit; do
      echo "$(date -d "@$pts" '+%Y-%m-%d %H:%M') proje=$pproj dalga=$pdal gorev=$pgor tier=$ptier exit=$pexit"
      pn=$((pn+1))
    done <<< "$plist"
  fi
  echo "VERDICTSIZ=$pn"
  exit 0
fi

# ---------- attach-diff (git/agy gerekmez): görev dosyasının SONUNA diff ekle ----------
if [ "$cmd" = "attach-diff" ]; then
  adt="${1:-}"; add="${2:-}"
  [ -n "$adt" ] && [ -n "$add" ] || die "Kullanım: agy-run.sh attach-diff <görev.md> <diff-dosyası>"
  guard_write_target "$adt" md
  [ -f "$adt" ] || die "Görev dosyası yok: $adt"
  [ -f "$add" ] || die "Diff dosyası yok: $add"
  ad_hdr=$'\n## DIFF\n'
  ad_old="$(wc -c < "$adt" | tr -d '[:space:]')"; ad_dsz="$(wc -c < "$add" | tr -d '[:space:]')"
  ad_new=$(( ad_old + ${#ad_hdr} + ad_dsz ))
  ad_max=15360; [ "${AGY_DIFF_BUYUK:-}" = "1" ] && ad_max=28000   # inceleme parçası ≤15 KB; bilinçli istisna AGY_DIFF_BUYUK=1
  [ "$ad_new" -le "$ad_max" ] || die "Sonuç dosya $ad_new bayt (> $ad_max): diff'i modül başına böl, her modül için ayrı görev/inceleme dosyası kullan (bilinçli istisna: AGY_DIFF_BUYUK=1 → 28000)."
  ad_sha="$(sha_of "$adt")"; ad_bak="$(mktemp)"
  cp -f -- "$adt" "$ad_bak" || { rm -f -- "$ad_bak"; die "Yedek alınamadı."; }
  # Ekleme başarısızsa (yazma hatası) ya da sonuç boyutu/başı beklenenle uyuşmazsa eski içerik geri yüklenir, exit 1.
  ad_ok=1
  { printf '%s' "$ad_hdr"; cat -- "$add"; } 2>/dev/null >> "$adt" || ad_ok=0
  [ "$ad_ok" -eq 1 ] && [ "$(wc -c < "$adt" 2>/dev/null | tr -d '[:space:]')" = "$ad_new" ] || ad_ok=0
  [ "$ad_ok" -eq 1 ] && [ "$(head -c "$ad_old" -- "$adt" 2>/dev/null | sha256sum | cut -d' ' -f1)" = "$ad_sha" ] || ad_ok=0
  if [ "$ad_ok" -ne 1 ]; then
    cp -f -- "$ad_bak" "$adt" 2>/dev/null || cat -- "$ad_bak" > "$adt" 2>/dev/null
    rm -f -- "$ad_bak"
    echo "HATA: diff eklenemedi ya da ekleme sonrası görev dosyası beklenenle uyuşmadı (yazma hatası?); eski içerik geri yüklenmeye çalışıldı." >&2; exit 1
  fi
  rm -f -- "$ad_bak"
  echo "== attach-diff: $(basename -- "$adt") $ad_old → $ad_new bayt (başlık/içerik korundu)"
  exit 0
fi

# ---------- install-hooks: commit-msg kancası ----------
if [ "$cmd" = "install-hooks" ]; then
  ih_repo=""; ih_force=0
  for a in "$@"; do case "$a" in --force) ih_force=1 ;; *) [ -z "$ih_repo" ] && ih_repo="$a" || die "Kullanım: agy-run.sh install-hooks [repo-dizini] [--force]" ;; esac; done
  [ -n "$ih_repo" ] || ih_repo="."
  [ -d "${ih_repo//\\//}" ] || die "Dizin yok: $ih_repo"
  ih_repo="$(winpath "$ih_repo")" || die "Dizin çözülemedi: $ih_repo"   # MSYS_NO_PATHCONV açık: git.exe Windows yolu ister
  ih_src="$DIR/hooks/commit-msg"
  [ -f "$ih_src" ] || die "Kanca kaynağı yok: $ih_src"
  ih_top="$(git -C "$ih_repo" rev-parse --show-toplevel 2>/dev/null)" || die "Git deposu değil: $ih_repo"
  ih_top="${ih_top%$'\r'}"
  ih_hp="$(git -C "$ih_repo" config --get core.hooksPath 2>/dev/null || true)"
  ih_hp="${ih_hp%$'\r'}"
  [ -z "$ih_hp" ] || die "core.hooksPath ayarlı; kanca kurulmadı"
  ih_cdir="$(git -C "$ih_repo" rev-parse --git-common-dir 2>/dev/null)" || die "Git ortak dizini bulunamadı: $ih_repo"
  ih_cdir="${ih_cdir%$'\r'}"
  ih_cdir="${ih_cdir//\\//}"
  [ -n "$ih_cdir" ] || die "Git ortak dizini bulunamadı: $ih_repo"
  case "$ih_cdir" in /*|[A-Za-z]:*) ;; *) ih_cdir="$ih_repo/$ih_cdir" ;; esac   # göreli yol -C dizinine göredir
  ih_hd="$ih_cdir/hooks"
  ih_dst="$ih_hd/commit-msg"
  guard_write_target "$ih_dst" hooks "$ih_cdir"
  if [ "$ih_force" -ne 1 ] && { [ ! -f "$ih_top/AGENTS.md" ] || [ ! -f "$ih_top/docs/AI_WORKFLOW.md" ]; }; then
    die "Şablon projesi değil (kökte AGENTS.md ve docs/AI_WORKFLOW.md yok): kanca kurulmadı. Yine de kurmak için --force."
  fi
  if [ -f "$ih_dst" ] && ! grep -q '# orkestra-commit-msg' "$ih_dst"; then
    die "Var olan commit-msg kancası orkestra işaretini taşımıyor; üzerine yazılmadı: $ih_dst"
  fi
  mkdir -p -- "$ih_hd" || die "Kancalar dizini oluşturulamadı: $ih_hd"
  guard_write_target "$ih_dst" hooks "$ih_cdir"
  cp -f -- "$ih_src" "$ih_dst" || die "Kanca kopyalanamadı: $ih_dst"
  chmod +x "$ih_dst" 2>/dev/null || echo "UYARI: kanca çalıştırılabilir yapılamadı (chmod): $ih_dst" >&2
  echo "== commit-msg kancası kuruldu: $ih_dst"
  exit 0
fi

# ---------- split-plan: planı Tn görev dosyalarına böl + doğrula (git/agy gerekmez) ----------
if [ "$cmd" = "split-plan" ]; then
  spusage='Kullanım: agy-run.sh split-plan <plan.md> [--brief <brief.md>] [--out <dizin>]'
  sp_plan="${1:-}"; [ -n "$sp_plan" ] || die "$spusage"; shift
  sp_brief="-"; sp_out=""
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || die "$spusage"
    case "$1" in --brief) sp_brief="$2" ;; --out) sp_out="$2" ;; *) die "$spusage" ;; esac
    shift 2
  done
  command -v node >/dev/null 2>&1 || die "node bulunamadı (split-plan node ister)."
  sp_out_check="$sp_out"
  [ -n "$sp_out_check" ] || sp_out_check="$(dirname -- "${sp_plan//\\//}")"
  guard_write_target "$sp_plan" md
  [ "$sp_brief" = "-" ] || guard_write_target "$sp_brief" file
  guard_write_target "$sp_out_check" dir
  [ -f "${sp_plan//\\//}" ] || die "Plan dosyası yok: $sp_plan"
  [ "$sp_brief" = "-" ] || [ -f "${sp_brief//\\//}" ] || die "Brief dosyası yok: $sp_brief"
  sp_plan="$(winpath "$sp_plan")" || die "Plan yolu çözülemedi: $sp_plan"
  [ "$sp_brief" = "-" ] || sp_brief="$(winpath "$sp_brief")" || die "Brief yolu çözülemedi: $sp_brief"
  if [ -z "$sp_out" ]; then sp_out="$(dirname -- "$sp_plan")"; else mkdir -p -- "${sp_out//\\//}" || die "Çıktı dizini açılamadı: $sp_out"; sp_out="$(winpath "$sp_out")" || die "Çıktı dizini çözülemedi: $sp_out"; fi
  guard_write_target "$sp_out" dir
  sp_js="$(mktemp)" || die "geçici dosya açılamadı"
  cat > "$sp_js" <<'JSEOF'
const fs = require("fs"), path = require("path"), os = require("os");
const [planF, briefF, outDir] = process.argv.slice(2);
const MAP = {"İ":"I","ı":"I","Ş":"S","ş":"S","Ğ":"G","ğ":"G","Ü":"U","ü":"U","Ö":"O","ö":"O","Ç":"C","ç":"C"};
const norm = s => s.replace(/[İıŞşĞğÜüÖöÇç]/g, c => MAP[c]).toUpperCase().replace(/\s+/g, " ").trim();
const FIELDS = ["KRİTİK","DALGA","İŞ TÜRÜ","ZORLUK","BOYUT","HEDEF","KAPSAM DIŞI","REFERANS","DOSYALAR","BAĞIMLILIK","SÖZLEŞME EŞLEMESİ","ADIMLAR","KISITLAR","İZİNLİ KOMUTLAR","KABUL","DOĞRULAMA","ÇIKTI"];
const FN = new Map(FIELDS.map(f => [norm(f), f]));
const SHORT = new Set(["KRİTİK","DALGA","İŞ TÜRÜ","ZORLUK","BOYUT"].map(norm));
const DROP = new Set(["TIER","MODEL","ONERILEN TIER","TIER ONERISI"]);
const ENUM = { "İŞ TÜRÜ": ["crud","dto","test","ui","backend","kritik","migration","belge","review","plan","tarama","e2e","mekanik"], "ZORLUK": ["kolay","orta","zor"], "BOYUT": ["S","M","L"] };
const read = f => fs.readFileSync(f, "utf8").replace(/^﻿/, "").replace(/\r/g, "");
// Alan başlığı YALNIZ sütun 0'da (en fazla "- " / "* " öneki); girintili satırlar önceki alanın devamıdır.
// Gruplar: 1=açılış vurgusu 2=ad 3=kapanış vurgusu 4=iki noktadan sonrası.
const HEAD = /^(?:[-*]\s+)?(\*\*|__)?\s*([^:*_\s][^:*_]*?)\s*(\*\*|__)?\s*:(.*)$/;
const FENCE = /^\s*(```|~~~)/;
// Değerin iki yanındaki ** / __ temizlenir: "**ALAN:** değer" (stray: iki noktadan sonra kalan açılış vurgusu), "ALAN: **değer**".
const unbold = s => { s = s.trim(); const m = /^(\*\*|__)(.+?)\1$/.exec(s); return m && !m[2].includes(m[1]) ? m[2].trim() : s; };
const cleanVal = (v, stray) => { v = v.trim(); if (stray) v = v.replace(/^(?:\*\*|__)\s*/, ""); return unbold(v); };
const errs = []; let dropped = 0;
const lines = read(planF).split("\n");
const blocks = []; let cur = null; let inFence = false;
for (const ln of lines) {
  const isF = FENCE.test(ln);
  if (!inFence && !isF) {
    const h = /^###\s+(T\d+)\b/.exec(ln);
    if (h) { cur = { id: h[1], lines: [] }; blocks.push(cur); continue; }
    if (/^#{1,3}\s/.test(ln)) { cur = null; continue; }
  }
  if (isF) inFence = !inFence;
  if (cur) cur.lines.push(ln);
}
if (!blocks.length) { console.log("HATA: planda ### Tn bloğu yok"); console.log("PLAN_GECERLI=0"); process.exit(1); }
const seen = new Set();
const parsed = [];
for (const b of blocks) {
  if (seen.has(b.id)) errs.push(`${b.id}: blok birden çok kez var`); seen.add(b.id);
  const fields = []; let f = null; let sink = false; let fence = false;
  const open = (name, value) => { f = { name, value: value.trim(), cont: [] }; fields.push(f); sink = false; };
  for (const ln of b.lines) {
    const isF = FENCE.test(ln);
    if (fence || isF) {   // kod çiti içinde başlık/alan algısı yok: satır önceki alanın devamıdır
      if (isF) fence = !fence;
      if (!sink && f) f.cont.push(ln.replace(/\s+$/, ""));
      continue;
    }
    const m = /^\s/.test(ln) ? null : HEAD.exec(ln);
    const key = m ? norm(m[2]) : null;
    if (m && FN.has(key)) {
      const canon = FN.get(key);
      const rest = m[4]; const stray = !!(m[1] && !m[3]);
      // aynı satırda birden çok kısa alan: "DALGA: X   İŞ TÜRÜ: backend ..." / "**DALGA:** X | **İŞ TÜRÜ:** backend"
      const re = /(?:\s{2,}|\s*[·|]\s*)(\*\*|__)?\s*([^\s:*_|·]+(?: [^\s:*_|·]+)*)\s*(\*\*|__)?\s*:/g; let mm; const cuts = [];
      while ((mm = re.exec(rest))) { if (SHORT.has(norm(mm[2]))) cuts.push({ at: mm.index, end: re.lastIndex, name: FN.get(norm(mm[2])), stray: !!(mm[1] && !mm[3]) }); }
      if (SHORT.has(key) && cuts.length) {
        open(canon, cleanVal(rest.slice(0, cuts[0].at), stray));
        cuts.forEach((c, i) => open(c.name, cleanVal(rest.slice(c.end, i + 1 < cuts.length ? cuts[i + 1].at : undefined), c.stray)));
      } else open(canon, cleanVal(rest, stray));
    } else if (m && DROP.has(key)) { dropped++; f = null; sink = true; }
    else if (sink) { /* atılan TIER satırının devamı */ }
    else if (f) f.cont.push(ln.replace(/\s+$/, ""));
  }
  const byName = new Map(); let n = 0;
  for (const x of fields) { if (byName.has(x.name)) errs.push(`${b.id}: alan birden çok kez: ${x.name}`); else byName.set(x.name, x); }
  const text = x => [x.value, ...x.cont].join("\n").trim();
  for (const name of FIELDS) {
    const x = byName.get(name);
    if (!x) errs.push(`${b.id}: zorunlu alan yok: ${name}`);
    else if (!text(x)) errs.push(`${b.id}: alan boş: ${name}`);
  }
  const first = name => { const x = byName.get(name); return x ? text(x).split(/[\s,;(]/)[0] : ""; };
  const kr = byName.get("KRİTİK");
  if (kr && text(kr) && !/^(evet|hay[ıi]r)(?![\p{L}])/iu.test(text(kr))) errs.push(`${b.id}: KRİTİK evet|hayır olmalı: ${text(kr).slice(0, 30)}`);
  for (const name of Object.keys(ENUM)) {
    const x = byName.get(name); if (!x || !text(x)) continue;
    let v = first(name).replace(/İ/g, "i"); v = name === "BOYUT" ? v.toUpperCase() : v.toLowerCase();
    if (!ENUM[name].includes(v)) errs.push(`${b.id}: ${name} geçersiz '${first(name)}' (${ENUM[name].join("|")})`);
  }
  // REFERANS: virgülle ayrılmış yollar, çalışma dizinine göre var olmalı
  const rf = byName.get("REFERANS");
  if (rf && text(rf) && !/^(yok|-)$/i.test(text(rf))) {
    for (let it of text(rf).replace(/\n/g, ",").split(",")) {
      it = it.trim().replace(/^[-*]\s+/, "").replace(/`/g, "").replace(/\s*\([^)]*\)\s*$/, "").replace(/(?::\d+(?:-\d+)?|#L\d+.*)$/, "").trim();
      if (!it) continue;
      const p = it.startsWith("~") ? path.join(os.homedir(), it.slice(1)) : path.resolve(process.cwd(), it);
      if (!fs.existsSync(p)) errs.push(`${b.id}: REFERANS yok: ${it}`);
    }
  }
  // ADIMLAR numaraları + SÖZLEŞME EŞLEMESİ
  const steps = new Set(); const ad = byName.get("ADIMLAR");
  if (ad) for (const l of [ad.value, ...ad.cont]) { const m = /^\s*(\d+)\./.exec(l); if (m) steps.add(m[1]); }
  if (ad && text(ad) && !steps.size) errs.push(`${b.id}: ADIMLAR'da numaralı adım yok (1. 2. ...)`);
  const mapped = new Set(); const se = byName.get("SÖZLEŞME EŞLEMESİ");
  if (se && text(se) && !/^yok\b/i.test(text(se))) {
    for (let e of text(se).split(/[;\n]/)) {
      e = e.trim().replace(/^[-*]\s+/, "").replace(/\*\*/g, "").trim(); if (!e) continue;
      const m = /^(S\d+)\s*(?:→|->)\s*(\d+(?:\s*,\s*\d+)*)$/.exec(e);
      if (!m) { errs.push(`${b.id}: SÖZLEŞME EŞLEMESİ biçimi geçersiz: '${e.slice(0, 40)}' (S3→2,4; S5→3 ya da yok)`); continue; }
      mapped.add(m[1]);
      for (const s of m[2].split(",")) if (!steps.has(s.trim())) errs.push(`${b.id}: SÖZLEŞME EŞLEMESİ ${m[1]} → adım ${s.trim()} ADIMLAR'da yok`);
    }
  }
  parsed.push({ id: b.id, fields, mapped });
}
// brief: SÖZLEŞME MADDELERİ listesindeki her madde en az bir görevde eşlenmiş olmalı.
// Başlık harf duyarsız (norm); maddeler başlık satırında ("S1, S2") ya da altındaki "- S1 ...", "S1 ...", "S1: ..." satırlarında.
let briefNote = "";
if (briefF !== "-") {
  const req = new Set(); const HNORM = norm("SÖZLEŞME MADDELERİ"); let inList = false;
  for (const raw of read(briefF).split("\n")) {
    const ln = raw.replace(/\*\*/g, "").trim();
    const hm = /^(?:[-*]\s+)?([^:]+?)\s*:\s*(.*)$/.exec(ln);
    if (hm && norm(hm[1]) === HNORM) { inList = true; for (const t of hm[2].match(/S\d+/g) || []) req.add(t); continue; }
    if (inList) {
      if (!ln) continue;
      const im = /^(?:[-*]\s+)?(S\d+)\b/.exec(ln);
      if (im) { req.add(im[1]); continue; }
      inList = false;
    }
    const m2 = /^(?:[-*]\s+)?(S\d+)\s*:/.exec(ln); if (m2) req.add(m2[1]);
  }
  if (!req.size) briefNote = "NOT: brief'te sözleşme maddesi bulunamadı; eşleme denetimi atlandı";
  const all = new Set(); parsed.forEach(p => p.mapped.forEach(s => all.add(s)));
  const miss = [...req].filter(s => !all.has(s));
  if (miss.length) errs.push(`sözleşme maddesi hiçbir görevde eşlenmemiş: ${miss.join(", ")}`);
}
if (briefNote) console.log(briefNote);
if (errs.length) { errs.forEach(e => console.log("HATA: " + e)); console.log("PLAN_GECERLI=0"); process.exit(1); }
const base = path.basename(planF).replace(/-plan\.md$/i, "").replace(/\.md$/i, "");
if (!base || base === "." || base === "..") { console.error("HATA: izinli klasör dışına yazma reddedildi: " + planF); process.exit(2); }
for (const p of parsed) {
  const file = path.join(outDir, `${base}-${p.id}.md`);
  if (!/\.md$/i.test(file) || path.dirname(path.resolve(file)) !== path.resolve(outDir)) {
    console.error("HATA: izinli klasör dışına yazma reddedildi: " + file); process.exit(2);
  }
  try {
    if (fs.lstatSync(file).isSymbolicLink()) {
      console.error("HATA: izinli klasör dışına yazma reddedildi: " + file); process.exit(2);
    }
  } catch (e) { if (e.code !== "ENOENT") throw e; }
}
let count = 0;
for (const p of parsed) {
  const out = [];
  for (const x of p.fields) { out.push(x.value ? `${x.name}: ${x.value}` : `${x.name}:`); for (const c of x.cont) out.push(c); }
  const file = path.join(outDir, `${base}-${p.id}.md`);
  fs.writeFileSync(file, out.join("\n").replace(/\n+$/, "") + "\n");
  console.log("YAZILDI=" + file); count++;
}
console.log("DOSYA_SAYISI=" + count);
console.log("TIER_ATILDI=" + dropped);
console.log("PLAN_GECERLI=1");
JSEOF
  node "$(winpath "$(dirname -- "$sp_js")")/$(basename -- "$sp_js")" "$sp_plan" "$sp_brief" "$sp_out"; sp_rc=$?
  rm -f -- "$sp_js"
  exit "$sp_rc"
fi


{ command -v "$AGY_BIN" >/dev/null 2>&1 || [ -x "$AGY_BIN" ]; } || die "agy bulunamadı (PATH ve bilinen kurulum yerleri denendi; AGY_BIN ile yol verebilirsin)."

# ---------- usage (git gerekmez) ----------
if [ "$cmd" = "usage" ]; then
  tmp_out="$(mktemp)"; tmp_err="$(mktemp)"
  run_agy "$tmp_out" "$tmp_err" -p "/usage"; rc=$?
  now_ts="$(date +%s)"
  echo "$now_ts $rc" > "$STATE_DIR/agy-usage.attempt"     # last_attempt_at + rc (her denemede)
  # Önbellek yalnızca başarılı ve yüzde içeren veride güncellenir; başarısızlıkta son iyi veri korunur.
  if [ "$rc" -eq 0 ] && strip_ansi < "$tmp_out" | grep -q '[0-9]%'; then
    { echo "# fetched_at=$now_ts rc=0"; strip_ansi < "$tmp_out"; } > "$USAGE_CACHE.tmp" && mv -f "$USAGE_CACHE.tmp" "$USAGE_CACHE"
    rm -f "$tmp_out" "$tmp_err"; head -n 60 "$USAGE_CACHE"; exit 0
  fi
  echo "UYARI: /usage alınamadı (rc=$rc); önbellek DEĞİŞTİRİLMEDİ." >&2
  strip_ansi < "$tmp_err" | redact | tail -n 5 >&2
  rm -f "$tmp_out" "$tmp_err"; exit 1
fi

root="$(git rev-parse --show-toplevel 2>/dev/null)" || die "Git deposu içinde değilsin."
cd "$root" || die "Depo köküne geçilemedi."

# ---------- permcheck (salt okuma; dosya yazmaz/silmez) ----------
# Headless agy'nin izin listesinde gerekli salt okuma komutları açık mı? Hydrogen-low kullanır.
if [ "$cmd" = "permcheck" ]; then
  pc_out="$(mktemp)"; pc_err="$(mktemp)"
  pc_prompt='İZİN TESTİ. Dosya yazma, silme yok. Sırayla şu iki komutu çalıştır:
1) git grep -c -e "a" -- README.md
2) dotnet --version
Her komut için tek satır yaz: "git_grep=OK" ya da "git_grep=DENIED", "dotnet=OK" ya da "dotnet=DENIED". Başka bir şey yazma.'
  run_agy "$pc_out" "$pc_err" -p "$pc_prompt" --model "$(slug_for hydrogen-low)"; rc=$?
  res="$(strip_ansi < "$pc_out" | grep -Eo '(git_grep|dotnet)=(OK|DENIED)' | sort -u | tr '\n' ' ')"
  [ -n "$res" ] || res="belirsiz (rc=$rc)"
  echo "$(date +%s) $res" > "$STATE_DIR/permcheck.txt"
  printf '%s\tpermcheck\thydrogen-low\t%s\t0\t%s\t%s\t-\n' "$(date +%s)" "$(slug_for hydrogen-low)" "$rc" "$rc" >> "$LOG"
  rm -f "$pc_out" "$pc_err"
  echo "== permcheck: $res"
  case "$res" in *DENIED*|belirsiz*) exit 1 ;; esac
  exit 0
fi

# ---------- rollback ----------
if [ "$cmd" = "rollback" ]; then
  task="${1:-}"; yes="${2:-}"
  [ -n "$task" ] || die "Kullanım: agy-run.sh rollback <görev> [--yes]"
  [ -z "$yes" ] || [ "$yes" = "--yes" ] || die "Bilinmeyen argüman: $yes (yalnızca --yes)"
  [ -f "${task//\\//}" ] || die "Görev dosyası yok: $task"
  [ -L "${task//\\//}" ] && die "izinli klasör dışına yazma reddedildi: $task"
  task="$(canon_file "$task")" || die "Görev dosyası yolu çözülemedi: $task"
  guard_write_target "$task" md
  guard_sidecar_symlinks "$task"
  rb_log() { printf '%s\trollback\t-\t-\t0\t0\t%s\t%s\n' "$(date +%s)" "$1" "$(basename -- "$task")" >> "$LOG"; }
  if [ -f "$task.patch.applied" ]; then
    echo "== Worktree modu: yalnızca bu görevin yaması geri alınacak ($task.patch):"
    git apply --stat "$task.patch"
    [ "$yes" = "--yes" ] || { echo "== KURU ÇALIŞMA. Uygulamak için: rollback <görev> --yes"; exit 0; }
    git apply -R --check --whitespace=nowarn "$task.patch" 2>/dev/null \
      || die "Yama temiz geri alınamıyor (dosyalar sonradan değişmiş). Hiçbir şey yapılmadı; elle incele."
    git apply -R --whitespace=nowarn "$task.patch" && rm -f "$task.patch.applied"
    rb_log yama; git status --short; exit 0
  fi
  if [ ! -f "$task.base" ] && [ -f "$task.patch" ]; then
    echo "== Worktree modu: ana ağaca uygulanmış yama yok; geri alınacak bir şey yok."; exit 0
  fi
  [ -f "$task.base" ] || die "$task.base yok; rollback noktası bilinmiyor."
  base="$(cat "$task.base")"
  [ "$(git rev-parse HEAD)" = "$base" ] || die "HEAD görev başından beri ilerlemiş ($base → $(git rev-parse --short HEAD)); araya commit girmiş. Otomatik geri alma yok: git log $base..HEAD ile incele."
  rb_valid_st_char() {
    case "$1" in
      " "|M|A|D|R|C|U|T|"?"|"!") return 0 ;;
      *) return 1 ;;
    esac
  }
  rb_check_rel() {
    local p="$1" raw_line="$2" rest seg lc trimmed
    [ -n "$p" ] || die "envanterde geçersiz yol: $raw_line"
    [ -n "${p// /}" ] || die "envanterde geçersiz yol: $raw_line"
    case "$p" in
      *$'\r'*|*$'\n'*|*$'\t'*|/*|*\\*|*:*|*//*|*/|*\**|*\?*|*\[*) die "envanterde geçersiz yol: $raw_line" ;;
    esac
    if [[ "$p" =~ ^[A-Za-z]: ]]; then
      die "envanterde geçersiz yol: $raw_line"
    fi
    rest="$p"
    [ -n "$rest" ] || die "envanterde geçersiz yol: $raw_line"
    while :; do
      case "$rest" in
        */*) seg="${rest%%/*}"; rest="${rest#*/}" ;;
        *)   seg="$rest"; rest="" ;;
      esac
      [ -n "$seg" ] || die "envanterde geçersiz yol: $raw_line"
      [ "$seg" != "." ] && [ "$seg" != ".." ] || die "envanterde geçersiz yol: $raw_line"
      lc="$(printf '%s' "$seg" | LC_ALL=C tr 'A-Z' 'a-z')"
      trimmed="$lc"
      while [ "${trimmed%.}" != "$trimmed" ] || [ "${trimmed% }" != "$trimmed" ]; do
        trimmed="${trimmed%.}"; trimmed="${trimmed% }"
      done
      [ "$trimmed" != ".git" ] || die "envanterde geçersiz yol: $raw_line"
      [ -n "$rest" ] || break
    done
  }
  rb_is_quoted() {
    [ "${#1}" -ge 2 ] && [ "${1#\"}" != "$1" ] && [ "${1%\"}" != "$1" ]
  }
  rb_raw_lines=(); rb_sts=(); rb_files=()
  rb_parse_inv() {
    local line st sep f rb_old rb_new
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\r'}"
      [ "${#line}" -ge 4 ] || die "envanterde geçersiz yol: $line"
      st="${line:0:2}"; sep="${line:2:1}"
      [ "$sep" = " " ] || die "envanterde geçersiz yol: $line"
      [ "$st" != "  " ] || die "envanterde geçersiz yol: $line"
      rb_valid_st_char "${st:0:1}" && rb_valid_st_char "${st:1:1}" || die "envanterde geçersiz yol: $line"
      f="${line:3}"
      case "$f" in
        *' -> '*)
          rb_old="${f%% -> *}"; rb_new="${f#* -> }"
          case "$rb_new" in *' -> '*) die "envanterde geçersiz yol: $line" ;; esac
          if rb_is_quoted "$rb_old" || rb_is_quoted "$rb_new"; then
            die "eski biçim envanter; elle geri al: $line"
          fi
          rb_check_rel "$rb_old" "$line"
          rb_check_rel "$rb_new" "$line"
          ;;
        *)
          if rb_is_quoted "$f"; then
            die "eski biçim envanter; elle geri al: $line"
          fi
          rb_check_rel "$f" "$line"
          ;;
      esac
      rb_raw_lines+=("$line")
      rb_sts+=("$st")
      rb_files+=("$f")
    done
  }
  # Envanter: koşu sonunda kaydedilen, bu görevin değiştirdiği/oluşturduğu dosyalar.
  if [ -f "$task.files" ]; then
    [ -s "$task.files" ] || { echo "== Geri alınacak değişiklik yok."; exit 0; }
    rb_parse_inv < "$task.files"
  else
    inv="$(git_porcelain_inv)" || die "git status başarısız; çalışma ağacı okunamadı."
    echo "UYARI: envanter yok ($task.files); mevcut değişikliklerin hepsi listeleniyor, dikkatle incele."
    [ -n "$inv" ] || { echo "== Geri alınacak değişiklik yok."; exit 0; }
    rb_parse_inv <<< "$inv"
  fi
  [ "${#rb_files[@]}" -gt 0 ] || { echo "== Geri alınacak değişiklik yok."; exit 0; }
  rb_skip=()
  rb_tmp="$(mktemp)" || die "geçici dosya açılamadı."
  rb_has_check=0
  for (( rb_i=0; rb_i<${#rb_files[@]}; rb_i++ )); do
    rb_skip+=("0")
    case "${rb_files[$rb_i]}" in
      *' -> '*) continue ;;
    esac
    printf '%s\0%s\0' "$rb_i" "${rb_files[$rb_i]}" >> "$rb_tmp"
    rb_has_check=1
  done
  if [ "$rb_has_check" -eq 1 ]; then
    rb_root="$(hostpath "${root%$'\r'}")" || rb_root="${root%$'\r'}"
    rb_rc=0
    rb_val_out="$(RB_ROOT="$rb_root" node -e '
      const fs = require("fs"), path = require("path");
      const rootRaw = process.env.RB_ROOT || "";
      if (!rootRaw) process.exit(2);
      const isWin = process.platform === "win32";
      const norm = p => {
        let r = p.replace(/\\/g, "/");
        if (isWin) r = r.replace(/^\/\/\?\/unc\//i, "//").replace(/^\/\/\?\//, "").toLowerCase();
        if (r.length > 1 && !/^[a-z]:\/$/i.test(r)) r = r.replace(/\/+$/, "");
        return r;
      };
      const hasBadColon = p => {
        const s = p.replace(/^[a-zA-Z]:(?=[\\/])/, "");
        return s.includes(":") || s.includes("\uf03a");
      };
      let canonRootDisk, canonRoot;
      try {
        if (!fs.statSync(rootRaw).isDirectory()) process.exit(2);
        canonRootDisk = fs.realpathSync.native(rootRaw);
        canonRoot = norm(canonRootDisk);
        if (hasBadColon(canonRoot)) process.exit(2);
      } catch (_) { process.exit(2); }
      const lstatOrNull = p => {
        try { return fs.lstatSync(p); }
        catch (e) { if (e && (e.code === "ENOENT" || e.code === "ENOTDIR")) return null; throw e; }
      };
      const rootBase = canonRoot.replace(/\/+$/, "");
      const isUnderRepo = canon => {
        if (!canon.startsWith(rootBase + "/")) return false;
        const sub = canon.slice(rootBase.length + 1);
        return Boolean(sub) && sub !== ".git" && !sub.startsWith(".git/");
      };
      const fail = (kind, idx, code) => {
        process.stdout.write(kind + " " + idx + "\n");
        process.exit(code);
      };
      const buf = fs.readFileSync(0);
      const partsBuf = [];
      let start = 0;
      for (let i = 0; i < buf.length; i++) {
        if (buf[i] === 0) { partsBuf.push(buf.subarray(start, i)); start = i + 1; }
      }
      if (partsBuf.length % 2 !== 0) process.exit(2);
      for (let k = 0; k < partsBuf.length; k += 2) {
        const idx = partsBuf[k].toString("utf8");
        const relRaw = partsBuf[k + 1].toString("utf8");
        if (!relRaw || relRaw.includes("\\") || relRaw.includes("\0") || relRaw.includes(":") || relRaw.includes("\uf03a") || /[\r\n\t]/.test(relRaw) || /[*?\[]/.test(relRaw) || relRaw.endsWith("/") || relRaw.startsWith("/") || /^[a-zA-Z]:/.test(relRaw)) {
          fail("INVALID", idx, 11);
        }
        const parts = relRaw.split("/");
        if (parts.some(p => !p || p === "." || p === ".." || (isWin && /[. ]$/.test(p)))) fail("INVALID", idx, 11);
        if (parts.some(p => { let t = p.toLowerCase(); while (t.endsWith(".") || t.endsWith(" ")) t = t.slice(0, -1); return t === ".git"; })) fail("INVALID", idx, 11);
        let curDisk = canonRootDisk;
        for (let i = 0; i < parts.length; i++) {
          const seg = parts[i];
          const nextDisk = path.join(curDisk, seg);
          const st = lstatOrNull(nextDisk);
          const isLast = i === parts.length - 1;
          if (!st) {
            try {
              const realBase = norm(fs.realpathSync.native(curDisk));
              const tail = parts.slice(i).map(s => isWin ? s.toLowerCase() : s).join("/");
              const full = realBase.replace(/\/+$/, "") + "/" + tail;
              if (!isUnderRepo(full)) fail("UNSAFE", idx, 2);
              break;
            } catch (_) { fail("UNSAFE", idx, 2); }
          }
          if (st.isSymbolicLink()) {
            if (isLast) { process.stdout.write("SKIP " + idx + "\n"); break; }
            fail("UNSAFE", idx, 2);
          }
          const expected = norm(curDisk).replace(/\/+$/, "") + "/" + (isWin ? seg.toLowerCase() : seg);
          if (!isLast) {
            if (!st.isDirectory()) fail("UNSAFE", idx, 2);
            try {
              const rp = fs.realpathSync.native(nextDisk);
              if (norm(rp) !== expected) fail("UNSAFE", idx, 2);
              curDisk = rp;
            } catch (_) { fail("UNSAFE", idx, 2); }
          } else {
            if (st.isDirectory()) fail("INVALID", idx, 11);
            try {
              const realTarget = norm(fs.realpathSync.native(nextDisk));
              if (realTarget !== expected || !isUnderRepo(realTarget)) fail("UNSAFE", idx, 2);
            } catch (_) { fail("UNSAFE", idx, 2); }
          }
        }
      }
      process.exit(0);
    ' < "$rb_tmp" 2>/dev/null)" || rb_rc=$?
    rm -f -- "$rb_tmp"
    while IFS= read -r rb_line; do
      [ -n "$rb_line" ] || continue
      case "$rb_line" in
        SKIP\ *)
          rb_idx="${rb_line#SKIP }"
          case "$rb_idx" in ''|*[!0-9]*) die "envanter doğrulanamadı" ;; esac
          rb_skip["$rb_idx"]=1
          ;;
        INVALID\ *)
          rb_idx="${rb_line#INVALID }"
          case "$rb_idx" in ''|*[!0-9]*) die "envanterde geçersiz yol" ;; esac
          die "envanterde geçersiz yol: ${rb_raw_lines[$rb_idx]}"
          ;;
        UNSAFE\ *)
          rb_idx="${rb_line#UNSAFE }"
          case "$rb_idx" in ''|*[!0-9]*) die "envanterde depo dışı veya güvensiz yol" ;; esac
          die "envanterde depo dışı veya güvensiz yol: ${rb_files[$rb_idx]}"
          ;;
      esac
    done <<< "$rb_val_out"
    [ "$rb_rc" -eq 0 ] || die "envanterde depo dışı veya güvensiz yol: ${rb_files[0]:-}"
  else
    rm -f -- "$rb_tmp"
  fi
  for (( rb_i=0; rb_i<${#rb_files[@]}; rb_i++ )); do
    [ "${rb_skip[$rb_i]}" -eq 0 ] || continue
    case "${rb_files[$rb_i]}" in *' -> '*) continue ;; esac
    if [ "$(git --literal-pathspecs cat-file -t "$base:${rb_files[$rb_i]}" 2>/dev/null || true)" = "tree" ]; then
      die "envanterde geçersiz yol: ${rb_raw_lines[$rb_i]}"
    fi
  done
  echo "== Geri alınacak dosyalar (yalnızca bu görevinkiler; diğer değişiklikler korunur):"
  printf '%s\n' "${rb_raw_lines[@]}"
  [ "$yes" = "--yes" ] || { echo "== KURU ÇALIŞMA. Uygulamak için: rollback <görev> --yes"; exit 0; }
  for (( rb_i=0; rb_i<${#rb_files[@]}; rb_i++ )); do
    st="${rb_sts[$rb_i]}"; f="${rb_files[$rb_i]}"
    case "$f" in *' -> '*) echo "ATLANDI (güvensiz/yeniden adlandırma; elle bak): $f"; continue ;; esac
    if [ "${rb_skip[$rb_i]}" -eq 1 ] || [ -L "$f" ]; then
      echo "UYARI: symlink hedef atlandı: $f" >&2
      continue
    fi
    if [ -d "$f" ]; then
      die "envanterde geçersiz yol: ${rb_raw_lines[$rb_i]}"
    fi
    if [ "$st" = "??" ]; then
      [ -f "$f" ] && rm -f -- "$f" && echo "silindi (görevin oluşturduğu): $f"
    elif git --literal-pathspecs cat-file -e "$base:$f" 2>/dev/null; then
      git --literal-pathspecs restore --source="$base" --staged --worktree -- "$f" && echo "geri alındı: $f"
    else
      git --literal-pathspecs rm -q -f --cached -- "$f" 2>/dev/null; [ -f "$f" ] && rm -f -- "$f"; echo "silindi (görevin eklediği): $f"
    fi
  done
  rm -f "$task.files"; rb_log envanter
  echo "== Tamam. Durum:"; git status --short
  exit 0
fi

# ---------- run / consult / swarm ----------
# Çağrı sonu (trap EXIT): arşive kopya + .rc (her durumda) + .running silme + kilit bırakma + SON satır AGY_SONUC.
ARCH=""; ARCH_OUT="-"; AGY_RAN=0; sonuc_basildi=0; p_e3="-"; secs=0; result=2; RUN_T0="$(date +%s)"
task=""; out=""; err=""
archive_copy() {
  { [ -n "$ARCH" ] && [ "$AGY_RAN" -eq 1 ]; } || return 0
  [ -f "$out" ] && [ ! -L "$out" ] && cp -f -- "$out" "$ARCH.out.txt" 2>/dev/null
  [ -f "$err" ] && [ ! -L "$err" ] && cp -f -- "$err" "$ARCH.err.log" 2>/dev/null
  if [ "${AGY_JSON:-1}" != "0" ] && [ -f "$task.out.json" ] && [ ! -L "$task.out.json" ]; then cp -f -- "$task.out.json" "$ARCH.out.json" 2>/dev/null; fi
  return 0
}
on_exit() {
  local ec=$? sure
  trap '' INT TERM HUP   # temizlik sırasında ikinci sinyal kilit/.rc/AGY_SONUC adımlarını yarıda kesmesin
  trap - EXIT
  if [ -n "$ARCH" ]; then archive_copy; printf '%s\n' "$ec" > "$ARCH.rc"; rm -f "$ARCH.running"; fi
  if [ "$LOCK_HELD" -eq 1 ]; then rm -rf "$LOCK_DIR"; LOCK_HELD=0; fi
  if [ "$sonuc_basildi" -eq 0 ]; then
    sure="$secs"; [ "$sure" -gt 0 ] 2>/dev/null || sure=$(( $(date +%s) - RUN_T0 ))
    printf 'AGY_SONUC exit=%s sinif=%s sure=%s out=%s\n' "$ec" "${p_e3:--}" "$sure" "$ARCH_OUT"
  fi
  exit "$ec"
}
trap on_exit EXIT
trap 'exit 130' INT; trap 'exit 143' TERM HUP
use_wt=0
case "$cmd" in
  run)     [ "${1:-}" = "--worktree" ] && { use_wt=1; shift; }
           tier="${1:-}"; task="${2:-}"; mode="accept-edits" ;;
  consult) task="${1:-}"; tier="${2:-carbon-medium}"; mode="consult" ;;
  swarm)   # DENEYSEL: yalnızca kalibrasyon projesi (SKILL.md §1). --worktree ve temiz ağaç zorunlu.
           [ "${1:-}" = "--worktree" ] && { use_wt=1; shift; }
           [ "$use_wt" -eq 1 ] || die "swarm için --worktree ZORUNLU: agy-run.sh swarm --worktree <şef-tier> <brief>"
           tier="${1:-}"; task="${2:-}"; mode="accept-edits"
           TIMEOUT_SECS="${AGY_TIMEOUT:-5400}" ;;
  *) die "Kullanım: agy-run.sh run [--worktree] <tier> <task> | consult <task> [tier] | swarm --worktree <şef-tier> <brief> | rollback <task> | verdict <görev> kabul|ret|duzeltme [seçenekler] | status <görev> | pending | split-plan <plan.md> | attach-diff <görev> <diff> | install-hooks [repo] | usage | permcheck | which" ;;
esac
[ -f "${task//\\//}" ] || die "Görev dosyası yok: $task"
[ -L "${task//\\//}" ] && die "izinli klasör dışına yazma reddedildi: $task"
task="$(canon_file "$task")" || die "Görev dosyası yolu çözülemedi: $task"   # kanonik: mutlak, / ayraçlı (attempts/verdict eşlemesi)
guard_write_target "$task" md
guard_sidecar_symlinks "$task"
if [ "$cmd" = "swarm" ]; then
  case "$tier" in
    neon|neon-high)     slug="gemini-pro-orchestrator-neon" ;;
    carbon|carbon-high) slug="gemini-pro-orchestrator" ;;
    *) die "swarm şef-tier'ı yalnızca neon|neon-high|carbon|carbon-high olabilir: $tier" ;;
  esac
  # Tüm depo (kök üzerinden, alt dizinden çağrılsa da); git hatası → exit 2.
  swarm_st="$(git -C "$root" status --porcelain -- . ':(exclude).claude' 2>/dev/null)" || die "swarm: git status başarısız ($root); çalışma ağacı doğrulanamadı."
  [ -z "$swarm_st" ] || die "swarm için çalışma ağacı temiz olmalı (commit/stash)."
else
  slug="$(slug_for "$tier")" || die "Geçersiz tier: $tier"
fi

# Ön koşullar (exit 2): inceleme görev dosyası, xhigh tavanı, kör tekrar, kilit.
if [ "$cmd" = "consult" ] && [ "$(task_field 'İŞ TÜRÜ|IS TURU|İŞ TURU|IS TÜRÜ' "$task" '^(crud|dto|test|ui|backend|kritik|migration|belge|review|plan|tarama|e2e|mekanik)$' lower)" = "review" ]; then
  { grep -aq '^KONTROL LİSTESİ:' "$task" && grep -aq '^BAĞLAM:' "$task"; } \
    || die "inceleme görev dosyasında KONTROL LİSTESİ/BAĞLAM yok (İŞ TÜRÜ: review; her ikisi de satır başında 'KONTROL LİSTESİ:' ve 'BAĞLAM:' olmalı): $task"
  [ -n "${AGY_TIMEOUT:-}" ] || TIMEOUT_SECS=600   # review consult varsayılan 600 sn (aşım = exit 1, mevcut timeout yolu)
fi
x_neden=""
if [ "$cmd" = "run" ]; then
  case "$tier" in
    *-xhigh)
      x_line="$(tr -d '\r' < "$task" | grep -a -m1 -E '^XHIGH NEDENİ:[[:space:]]*[^[:space:]]' | sed -E 's/^XHIGH NEDENİ:[[:space:]]*//')"
      x_env="$(oneline "${AGY_XHIGH_NEDEN:-}")"
      if [ -n "$x_line" ]; then x_neden="$x_line"
      elif [ -n "${x_env//[[:space:]]/}" ]; then x_neden="$x_env"   # yalnız boşluktan ibaret AGY_XHIGH_NEDEN geçersiz sayılır
      elif [ "$(task_kritik "$task")" = "evet" ]; then x_neden="kritik"
      else die "xhigh tier ($tier) için görevde KRİTİK: evet ya da 'XHIGH NEDENİ: <neden>' satırı (ya da boşluktan ibaret olmayan AGY_XHIGH_NEDEN) şart; yoksa bir alt tier'ı (high) kullan."; fi
      # tek satır, ';' → ',', baş/son boşluk kırp, ilk 60 KARAKTER (UTF-8 güvenli)
      x_neden="$(oneline "$x_neden")"; x_neden="${x_neden//;/,}"
      x_neden="$(printf '%s' "$x_neden" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
      x_neden="$(utf8_trunc "$x_neden" 60)" ;;
  esac
fi
t_sha=""; tekrar_used=0
if [ "$cmd" = "run" ]; then
  t_sha="$(sha_of "$task")"
  t_prev=""
  # Eşleme kanonik yol + sha + tier; değerler -v yerine ENVIRON ile (ters eğik çizgi kaçışı açılmaz).
  [ -s "$ATTEMPTS" ] && t_prev="$(AP="$task" AS="$t_sha" AT="$tier" awk -F'\t' 'NR>1 && $2==ENVIRON["AP"] && $3==ENVIRON["AS"] && $4==ENVIRON["AT"] {r=$6} END{print r}' "$ATTEMPTS")"
  case "$t_prev" in
    1|ret)   # yalnız exit 1 (başarısız) ve verdict ret engeller; exit 3 (belirsiz) / 4 (kota) kaydedilir ama yeniden denemeyi engellemez
      if [ "${AGY_TEKRAR:-}" = "1" ]; then echo "NOT: AGY_TEKRAR=1: kör tekrar koruması atlandı (önceki sonuç: $t_prev)." >&2; tekrar_used=1
       else die "aynı görev dosyası bu tier'da başarısız oldu (önceki sonuç: $t_prev); görev dosyasını düzelt (ÖNCEKİ DENEME notu ekle) ya da tier değiştir; zorlamak için AGY_TEKRAR=1."; fi ;;
    *) ;;
  esac
fi
if [ "$cmd" != "run" ] || [ "$use_wt" -eq 0 ]; then acquire_lock "$cmd"; fi

# Dosya başına özet (yol + içerik özeti). consult yalnızca kendi süresince DEĞİŞEN dosyaları raporlar.
file_snapshot() {
  git status --porcelain -- . ':(exclude).claude' | cut -c4- | sed 's/.* -> //' | while IFS= read -r f; do
    if [ -f "$f" ]; then printf '%s %s\n' "$(cksum < "$f" | cut -d' ' -f1)" "$f"; else printf 'yok %s\n' "$f"; fi
  done | sort
}

wt=""
if [ "$mode" = "accept-edits" ] && [ "$use_wt" -eq 1 ]; then
  rm -f "$task.patch" "$task.patch.applied"
  mkdir -p "$STATE_DIR/wt"
  wt="$(winpath "$STATE_DIR/wt")/$(basename "$task" .md)-$$"
  git worktree add --detach "$wt" HEAD >/dev/null 2>&1 || die "Worktree açılamadı: $wt"
  rm -f "$task.base"   # worktree modunda ana ağaç asla reset edilmez; rollback yalnızca yamayı geri alır
  cd "$wt" || die "Worktree'ye geçilemedi."
  agy_mode=( --mode accept-edits )
elif [ "$mode" = "accept-edits" ]; then
  if git status --porcelain -- . ':(exclude).claude' | grep -q .; then
    die "Çalışma ağacı kirli. Önce commit veya stash yap, ya da run --worktree kullan."
  fi
  git rev-parse HEAD > "$task.base" || die "HEAD okunamadı."
  rm -f "$task.patch" "$task.patch.applied" "$task.files"
  agy_mode=( --mode accept-edits )
else
  before="$(file_snapshot)"
  # Bilerek --mode verilmez (default mod: headless'ta onay isteyen düzenlemeler reddedilir).
  # plan modu headless'ta plan onayını otomatik geçip uygulamaya başlayabildiği için kullanılmaz.
  agy_mode=()
fi

# Çağrı arşivi: runs/<görev>/<YYYYmmdd-HHMMSS>-<cmd>-<tier>.*; .running işaretçisi noclobber ile atomik rezerve edilir (aynı saniyede ezilmez).
tname="$(basename "$task")"; tname="${tname%.md}"
mkdir -p "$STATE_DIR/runs/$tname" || die "Arşiv dizini açılamadı: $STATE_DIR/runs/$tname"
arch_ts="$(date +%Y%m%d-%H%M%S)"; arch_n=1
while :; do
  arch_c="$STATE_DIR/runs/$tname/$arch_ts-$cmd-$tier"; [ "$arch_n" -le 1 ] || arch_c="$arch_c-$arch_n"
  if [ ! -e "$arch_c.rc" ] && [ ! -e "$arch_c.out.txt" ] && ( set -C; printf '%s %s\n' "$$" "$cmd" > "$arch_c.running" ) 2>/dev/null; then ARCH="$arch_c"; break; fi
  arch_n=$((arch_n+1)); [ "$arch_n" -le 999 ] || die "Arşiv adı ayrılamadı: $arch_c"
done
ARCH_OUT="$ARCH.out.txt"

out="$task.out.txt"; err="$task.err.log"
prompt="$(cat -- "$task")"
[ "$mode" = "consult" ] && prompt="SADECE DANIŞMA: Hiçbir dosyayı değiştirme, komut çalıştırma. Yalnızca görüşünü yaz.

$prompt"

# Bulgu biçimi (AUDIT C/G, PLAN 24): betik BULGU_SAYISI'nı bu biçimden sayar; yalnız inceleme/tarama consult'u ve iş görevi içindir
# (AGY_CONSULT_FULL=1 plan consult'unda kullanılmaz).
REPLY_FORMAT="$(cat <<'RFEOF'
---
YANIT BİÇİMİ (zorunlu; yanıtın Claude tarafına aktarılır, token tasarrufu için kısa ve profesyonel yaz):
- İş görevi yanıtı en fazla 12 satır ve 1500 karakter. Giriş/kapanış cümlesi, tekrar, düşünce süreci, kod/diff/log yapıştırma YOK.
- İş görevi sırası: DURUM: tamam|kısmi|başarısız / DOSYALAR: yol (tek kelimelik not) / DOĞRULAMA: komut -> sonuç (ör. 551/551 geçti) / RİSK: madde / SİLİNECEK: yollar / SORU: varsa. Boş başlığı yazma.
- Danışma/inceleme: yalnızca bulgu satırları (satır sınırı geçerli değil; en fazla 15 bulgu, önem sırasına göre). Her bulgu TEK satır ve şu biçimde:
  R<n> [kritik|yüksek|orta|düşük] dosya:satır | sorun | nasıl oluşur | etki | sözleşme maddesi ya da - | doğrulama yolu | güven: kesin|şüphe
  Bulgu yoksa tek satır: BULGU YOK
- Projedeki ortak davranışı (BAĞLAM bölümü) okumadan hata ilan etme; emin değilsen güven: şüphe yaz; stil konusunu yazma; aynı bulguyu tekrarlama.
- Belge veya rapor dosyaya yazıldıysa içeriğini tekrar etme; yalnızca yol + tek satır özet.
- Görev dosyasındaki ÇIKTI bölümü bu kurallarla çelişirse, daha kısa olan geçerlidir.
RFEOF
)"
if [ "$mode" = "consult" ] && [ "${AGY_CONSULT_FULL:-}" = "1" ]; then
  prompt="$prompt
Yanıtını kırpma; istenen biçimde eksiksiz yaz. Kod yazma."
else
  prompt="$prompt
$REPLY_FORMAT"
fi

pool_before="$(pool_snapshot "$slug")"
start=$(date +%s)
# JSON çıktı modu: token sayısı (girdi/çıktı/düşünme) yalnızca bu modda var (2026-11-21 tespiti; CLI log'unda yok).
# Yanıt metni JSON'dan $out'a çıkarılır (j.error varsa metne eklenir, kota tespiti için); sonraki akış düz metinle aynı kalır.
# JSON hiç yoksa (düz metin) ham çıktı $out'a kopyalanır; JSON var ama bozuksa $out boşaltılır → rc 0 ise exit 3 (belirsiz).
rawout="$out"; fmt_args=(); p_jstat="plain"
if [ "${AGY_JSON:-1}" != "0" ]; then rawout="$task.out.json"; fmt_args=( --output-format json ); fi
AGY_RAN=1
run_agy "$rawout" "$err" -p "$prompt" --model "$slug" ${agy_mode[@]+"${agy_mode[@]}"} ${fmt_args[@]+"${fmt_args[@]}"}; rc=$?
secs=$(( $(date +%s) - start ))
p_token="?"
if [ "$rawout" != "$out" ]; then
  if [ -L "$out" ] || [ -d "$out" ]; then die "izinli klasör dışına yazma reddedildi: $out"; fi
  nodeout="$(node -e '
const fs=require("fs");let t=fs.readFileSync(process.argv[1],"utf8");
const tryp=s=>{try{const o=JSON.parse(s);return(o&&typeof o==="object")?o:null}catch(e){return null}};
let j=tryp(t);
if(!j){const ls=t.split(/\r?\n/).filter(x=>x.trim());for(let i=ls.length-1;i>=0&&!j;i--)j=tryp(ls[i]);}
if(!j){const a=t.indexOf("{"),b=t.lastIndexOf("}");if(a>=0&&b>a)j=tryp(t.slice(a,b+1));}
if(!j)process.exit(t.indexOf("{")<0?4:3);
let resp=typeof j.response==="string"?j.response:"";
const hasErr=j.error!==undefined&&j.error!==null;
const bad=hasErr||(typeof j.status==="string"&&j.status!=="SUCCESS");
if(bad)resp+=(resp?"\n":"")+JSON.stringify(hasErr?j.error:{status:j.status});
fs.writeFileSync(process.argv[2],resp);
const u=j.usage||{},n=v=>Number.isFinite(v)?v:"?";
process.stdout.write((u.input_tokens===undefined&&u.output_tokens===undefined?"?":n(u.input_tokens)+"/"+n(u.output_tokens)+"/"+n(u.thinking_tokens))+"\n"+(bad?"error":"ok"));
' "$rawout" "$out" 2>/dev/null)"; nrc=$?
  case "$nrc" in
    0) p_token="$(printf '%s\n' "$nodeout" | sed -n 1p)"; p_jstat="$(printf '%s\n' "$nodeout" | sed -n 2p)" ;;
    4) cp -f -- "$rawout" "$out" 2>/dev/null || : > "$out"; p_jstat="plain" ;;
    *) : > "$out"; p_jstat="parse" ;;
  esac
  [ -n "$p_token" ] || p_token="?"
fi
archive_copy
pool_after="$(pool_snapshot "$slug")"

result=1
if grep -Eiq "$QUOTA_RE" "$err" 2>/dev/null || { [ "$rc" -ne 0 ] && grep -Eiq "$QUOTA_RE" "$out" 2>/dev/null; }; then
  result=4
elif [ "$p_jstat" = "error" ]; then
  # JSON j.error / status≠SUCCESS: rc 0 olsa da başarı sayılmaz; kota izi varsa exit 4, yoksa exit 1.
  if grep -Eiq "$QUOTA_RE" "$out" 2>/dev/null; then result=4; else result=1; fi
elif [ "$rc" -eq 0 ] && [ -s "$out" ]; then
  result=0
elif [ "$rc" -eq 0 ]; then
  result=3
fi
changed=""
if [ "$mode" = "consult" ] && [ "$result" -eq 0 ]; then
  changed="$(comm -13 <(printf '%s\n' "$before") <(file_snapshot) | cut -d' ' -f2-)"
  [ -n "$changed" ] && result=3
fi

# Worktree modu: sonucu yama olarak al, ana ağaca uygula, worktree'yi kaldır.
wt_note=""
if [ -n "$wt" ]; then
  if [ -L "$task.patch" ] || [ -d "$task.patch" ]; then cd "$root" 2>/dev/null || true; git worktree remove --force "$wt" >/dev/null 2>&1 || true; die "izinli klasör dışına yazma reddedildi: $task.patch"; fi
  git add -A -- . ':(exclude).claude' >/dev/null 2>&1
  git diff --cached --binary HEAD -- . ':(exclude).claude' > "$task.patch"
  cd "$root" || die "Depo köküne dönülemedi."
  if [ "$result" -eq 0 ] && [ -s "$task.patch" ]; then
    if git apply --check --whitespace=nowarn "$task.patch" 2>/dev/null && git apply --whitespace=nowarn "$task.patch"; then
      if [ -L "$task.patch.applied" ] || [ -d "$task.patch.applied" ]; then git worktree remove --force "$wt" >/dev/null 2>&1 || true; die "izinli klasör dışına yazma reddedildi: $task.patch.applied"; fi
      touch "$task.patch.applied"; wt_note="yama ana ağaca uygulandı"
    else
      wt_note="YAMA UYGULANAMADI (çakışma). Yama: $task.patch — elle uygula ya da yeniden devret"; result=3
    fi
  else
    wt_note="yama uygulanmadı (sonuç $result); yama dosyası: $task.patch"
  fi
  git worktree remove --force "$wt" >/dev/null 2>&1 || echo "UYARI: worktree kaldırılamadı: $wt"
fi

# Normal run: rollback envanteri (ağaç başta temizdi; bu liste görevin dokunduğu dosyalardır).
if [ "$mode" = "accept-edits" ] && [ -z "$wt" ]; then
  if [ -L "$task.files" ] || [ -d "$task.files" ]; then die "izinli klasör dışına yazma reddedildi: $task.files"; fi
  inv_tmp="$(mktemp)" || { rm -f -- "$task.files"; die "envanter ($task.files) oluşturulamadı."; }
  if git_porcelain_inv > "$inv_tmp"; then
    cat -- "$inv_tmp" > "$task.files" || { rm -f -- "$inv_tmp" "$task.files"; die "envanter ($task.files) yazılamadı."; }
    rm -f -- "$inv_tmp"
  else
    rm -f -- "$inv_tmp" "$task.files"
    die "envanter ($task.files) oluşturulamadı; git status başarısız."
  fi
fi

# Hata sınıfı (tekrar kararı için; SKILL.md §9)
if [ "$result" -eq 4 ]; then class=RATE_LIMIT
elif [ "$rc" -eq 124 ]; then class=TIMEOUT
elif [ "$result" -eq 0 ]; then class=OK
elif grep -Eiq 'permission denied|not allowed|denied by|requires approval|is not permitted|auto-denied|cannot prompt for' "$err" "$out" 2>/dev/null; then class=PERMISSION
elif [ "$result" -eq 3 ]; then class=UNKNOWN
else class=EXECUTION; fi

printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$start" "$cmd" "$tier" "$slug" "$secs" "$rc" "$result" "$(basename "$task")" "$class" >> "$LOG"
# Kör tekrar kaydı (yalnız run): sonraki aynı sha+tier çağrısı exit≠0 ise engellenir.
if [ "$cmd" = "run" ] && [ -n "$t_sha" ]; then attempts_append "$task" "$t_sha" "$tier" run "$result"; fi

# Nabız satırı (pulse.tsv). Hiçbir adım exit kodunu etkilemez.
{
  p_dosya="-"; p_ekl="-"; p_sil="-"
  if [ "$mode" = "accept-edits" ]; then
    p_stat=""
    if [ -n "$wt" ]; then
      [ -s "$task.patch" ] && p_stat="$(git apply --numstat "$task.patch" 2>/dev/null | numstat_sum)"
    elif [ -f "$task.base" ]; then
      p_stat="$({ git diff --numstat "$(cat "$task.base")" -- . ':(exclude).claude' 2>/dev/null
                  git -c core.quotepath=false ls-files --others --exclude-standard -- . ':(exclude).claude' 2>/dev/null | while IFS= read -r uf; do
                    [ -f "$uf" ] && printf '%s\t0\t%s\n' "$(awk 'END{print NR}' "$uf")" "$uf"; done; } | numstat_sum)"
    fi
    [ -n "$p_stat" ] || p_stat="0 0 0"
    read -r p_dosya p_ekl p_sil <<< "$p_stat"
  fi
  p_e3="-"
  if [ "$result" -eq 3 ]; then
    if [ "$class" = PERMISSION ]; then p_e3="PERM_DENIED"
    elif [ "$mode" = "accept-edits" ]; then
      if [ "${p_dosya:-0}" -gt 0 ] 2>/dev/null; then p_e3="EMPTY_WITH_DIFF"; else p_e3="EMPTY_NO_DIFF"; fi
    else p_e3="?"; fi
  fi
  p_is="$(task_field 'İŞ TÜRÜ|IS TURU|İŞ TURU|IS TÜRÜ' "$task" '^(crud|dto|test|ui|backend|kritik|migration|belge|review|plan|tarama|e2e|mekanik)$' lower)"
  p_zor="$(task_field 'ZORLUK' "$task" '^(kolay|orta|zor)$' lower)"
  p_boy="$(task_field 'BOYUT' "$task" '^[SML]$' upper)"
  p_dal="$(task_field 'DALGA' "$task" '^[A-Za-z0-9._-]{1,40}$' none)"
  p_parts=()
  [ -z "$x_neden" ] || p_parts+=("xhigh_neden=$x_neden")
  [ "$tekrar_used" -eq 0 ] || p_parts+=("tekrar=1")
  p_note="-"; [ "${#p_parts[@]}" -eq 0 ] || p_note="$(IFS=';'; printf '%s' "${p_parts[*]}")"
  PULSE_TS="$start" pulse_append agy "$(pulse_project "$root")" "$(pulse_seviye "$root")" "$p_dal" "$(basename "$task")" "$slug" "$tier" "$cmd" \
    "$p_is" "$p_zor" "$p_boy" "$secs" "$result" "$p_e3" "$p_dosya" "$p_ekl" "$p_sil" "$p_token" "$pool_before" "$pool_after" - - - "$p_note"
} || true

echo "== agy-run: $cmd tier=$tier model=$slug rc=$rc exit=$result sınıf=$class süre=${secs}s"
if [ "$class" = PERMISSION ]; then
  echo "== İZİN REDDİ: tekrar deneme; izin listesini kendiliğinden genişletme, kullanıcıya sor ya da görevi izin gerektirmeyecek şekilde yeniden yaz."
  # Reddedilen araç: agy mesajından ('required the "<araç>" permission'); komut metni: best-effort,
  # bu çalıştırma sırasında güncellenen en yeni agy konuşma veritabanındaki son "CommandLine" (paralel işte yanılabilir).
  den_tool="$(cat "$err" "$out" 2>/dev/null | sed -n 's/.*required the "\([^"]*\)" permission.*/\1/p' | head -n 1)"
  [ -z "$den_tool" ] && den_tool="-"
  den_cmd="-"
  if [ "$den_tool" = "command" ] || [ "$den_tool" = "-" ]; then
    den_db="$(find "$HOME/.gemini/antigravity-cli/conversations" -maxdepth 1 -name '*.db' -newermt "@$start" -printf '%T@ %p
' 2>/dev/null | sort -rn | head -n 1 | cut -d' ' -f2-)"
    if [ -n "$den_db" ]; then
      den_cmd="$(grep -a -o -E '"CommandLine":"([^"\\]|\\.)*"' "$den_db" 2>/dev/null | tail -n 1 | sed 's/^"CommandLine":"//; s/"$//' | tr '\t\r\n' '   ' | cut -c1-300)"
      den_cmd="$(printf '%s' "$den_cmd" | redact)"
      [ -z "$den_cmd" ] && den_cmd="-"
    fi
  fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$(basename "$task")" "$tier" "$den_tool" "$den_cmd" >> "$STATE_DIR/permission-denials.log"
  echo "== REDDEDİLEN: $den_tool $den_cmd"
fi
echo "== çıktı: $out | hata günlüğü: $err | arşiv: $ARCH.*"
[ -n "$wt_note" ] && echo "== worktree: $wt_note"

# Consult konsol çıktısı: tam çıktı arşiv dosyasında; konsola yalnız ayıklanmış bulgular (tail -c ile kırpma YOK).
consult_report() {
  local txt n by cr fl
  txt="$(strip_ansi < "$out" | redact)"
  if [ "${AGY_CONSULT_FULL:-}" = "1" ]; then
    echo "SATIR=$(printf '%s\n' "$txt" | awk 'END{print NR}')"
    echo "TAM_CIKTI=$ARCH_OUT"
    # `#`/`##`/`###` ÖZET başlığından, aynı ya da üst seviye bir başlığa kadar (alt başlıklar dahil); kod çitine duyarlı.
    printf '%s\n' "$txt" | awk '
      BEGIN { p = 0; f = 0 }
      /^[[:space:]]*(```|~~~)/ { if (p) print; fence = !fence; next }
      fence { if (p) print; next }
      /^#+[[:space:]]/ {
        match($0, /^#+/); l = RLENGTH
        if (p && l <= pl) exit
        if (!p && l <= 3 && $0 ~ /^#+[[:space:]]+(ÖZET|Özet|özet)/) { p = 1; f = 1; pl = l; print; next }
      }
      p { print }
      END { if (!f) print "OZET_YOK=1" }'
    return 0
  fi
  # Bulgu ayıklama: kod çiti içi sayılmaz; satır başında `- `/`* `/`> ` öneki ve ** vurgusu kabul. 1. satır=bulgu sayısı, 2. satır=BULGU YOK görüldü mü.
  cr="$(printf '%s\n' "$txt" | awk '
    /^[[:space:]]*(```|~~~)/ { fence = !fence; next }
    fence { next }
    {
      t = $0; sub(/^[[:space:]]+/, "", t)
      while (t ~ /^[-*>][[:space:]]+/) sub(/^[-*>][[:space:]]+/, "", t)
      sub(/^(\*\*|__)[[:space:]]*/, "", t)
      if (t ~ /^(R[0-9]+[[:space:]]+)?\[(kritik|yüksek|orta|düşük)\]/) { n++; f[n] = $0; next }
      s = $0; gsub(/[*_`]/, "", s); sub(/^[[:space:][:punct:]]+/, "", s); sub(/[[:space:][:punct:]]+$/, "", s)
      if (s == "BULGU YOK") by = 1
    }
    END { print n + 0; print by + 0; for (i = 1; i <= n; i++) print f[i] }')"
  n="$(printf '%s\n' "$cr" | sed -n 1p)"; by="$(printf '%s\n' "$cr" | sed -n 2p)"
  fl="$(printf '%s\n' "$cr" | sed '1,2d')"
  if [ "$n" -gt 0 ] 2>/dev/null; then
    echo "BULGU_SAYISI=$n"; printf '%s\n' "$fl"
  elif [ "$by" = "1" ]; then
    echo "BULGU_SAYISI=0"
  else   # biçim dışı: 0 DEĞİL, bilinmiyor
    echo "BULGU_SAYISI=?"; echo "BICIM_DISI=1"; printf '%s\n' "$txt" | head -n 80
  fi
  echo "TAM_CIKTI=$ARCH_OUT"
}

case "$result" in
  0)
    if [ "$mode" = "consult" ]; then consult_report
    else strip_ansi < "$out" | redact | tail -c "$MAX_REPLY_BYTES"; echo; fi
    [ "$mode" = "accept-edits" ] && { echo "== git diff --stat"; git diff --stat; git status --short; }
    ;;
  3)
    if [ "$mode" = "consult" ] && [ -s "$out" ]; then
      echo "== UYARI: consult süresince şu dosyalar değişti (paralel bir iş de olabilir; kontrol et):"
      printf '%s\n' "$changed"
      consult_report
    else
      echo "== BELİRSİZ: çıkış 0 ama çıktı boş (bilinen non-TTY sorunu olabilir; agy update)."
      echo "== Transcript: ~/.gemini/antigravity-cli/brain/<conversation-id>/"
      [ "$mode" = "accept-edits" ] && { echo "== git status"; git status --short; }
    fi
    ;;
  4)
    echo "== KOTA/KAPASİTE: $tier kullanılamıyor. Aynı komutu TEKRARLAMA; fallback zincirine geç."
    strip_ansi < "$err" | redact | tail -n 3
    [ "$mode" = "accept-edits" ] && { echo "== Yarım değişiklik varsa: agy-run.sh rollback $task (önce kuru çalışma, sonra --yes)"; git status --short; }
    ;;
  *)
    [ "$rc" -eq 124 ] && echo "== ZAMAN AŞIMI (${TIMEOUT_SECS}s)."
    echo "== BAŞARISIZ. stderr sonu:"; strip_ansi < "$err" | redact | tail -n 5
    [ "$mode" = "accept-edits" ] && { echo "== Yarım değişiklikler:"; git status --short; echo "== Geri almak için: agy-run.sh rollback $task (önce kuru çalışma, sonra --yes)"; }
    ;;
esac
exit "$result"
