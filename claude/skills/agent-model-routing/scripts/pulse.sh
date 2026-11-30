#!/usr/bin/env bash
# pulse.sh: orkestra nabzı. Tek log (~/.claude/orchestra/pulse.tsv) için ortak yazıcı + CLI.
#
# Kullanım (CLI):
#   pulse.sh claude <ajan> <görev> <token> <sure_ms> [is_turu] [zorluk] [boyut] [--not ".."] [--dalga d]
#       Claude alt ajan çağrısı → `claude` satırı. Opus her alt ajan bildiriminin usage'ından çağırır.
#       Bilinmeyen sayı için "?" ver. wave-runner için <görev> yerine <dalga> verilir (dalga alanına da yazılır).
#   pulse.sh wave start|end <dalga> <claude5s%> <claude7g%> <opus_ctx_token> [gemini7g_kalan%] [--not "gun_g=.."]
#       Dalga başı/sonu → `wave` satırı (Opus get_usage ile okuyup çağırır). İlk üç sayı zorunlu: tamsayı/ondalık ya da ?;
#       eksik/geçersiz → exit 2, satır yazılmaz. `end`te `agy-run.sh pending --dalga <d>` sonucu (VERDICTSIZ=n) stderr'e basılır.
#   claude: token ve sure_ms sayı ya da ? olmalı (aksi exit 2); ajan wave-runner|haiku-scout|sonnet-dev|? dışındaysa uyarı.
# Kütüphane: `source pulse.sh` → pulse_append, pulse_project, pulse_seviye (agy-run.sh ve quota-check.sh kullanır).
#
# Şema (sekmeyle ayrılmış, 25 sütun; bilinmeyen "?", uygulanamaz "-", boş bırakılmaz):
#   ts kaynak proje seviye dalga gorev model tier cmd is_turu zorluk boyut sure_sn exit exit3_sinif
#   dosya eklenen silinen token havuz_once havuz_sonra sonuc tur_no bulgu not
#   kaynak: agy | claude | quota | verdict | wave
#   test satırları `not=test` ile işaretlenir; pulse-report.sh bunları süzer.

PULSE_STATE_DIR="${ORCH_STATE_DIR:-$HOME/.claude/orchestra}"
PULSE_FILE="${PULSE_FILE:-$PULSE_STATE_DIR/pulse.tsv}"
PULSE_HEADER=$'ts\tkaynak\tproje\tseviye\tdalga\tgorev\tmodel\ttier\tcmd\tis_turu\tzorluk\tboyut\tsure_sn\texit\texit3_sinif\tdosya\teklenen\tsilinen\ttoken\thavuz_once\thavuz_sonra\tsonuc\ttur_no\tbulgu\tnot'

pulse_init() {
  mkdir -p "$PULSE_STATE_DIR" "$(dirname "$PULSE_FILE")" 2>/dev/null || return 1
  [ -s "$PULSE_FILE" ] || printf '%s\n' "$PULSE_HEADER" > "$PULSE_FILE"
}

# pulse_append: 24 konumsal alan (ts otomatik; PULSE_TS ile ezilebilir):
#   kaynak proje seviye dalga gorev model tier cmd is_turu zorluk boyut sure_sn exit exit3 dosya
#   eklenen silinen token havuz_once havuz_sonra sonuc tur bulgu not
pulse_append() {
  pulse_init || return 1
  local line="${PULSE_TS:-$(date +%s)}" i v
  for i in {1..24}; do
    v="${!i:-}"; v="${v//$'\t'/ }"; v="${v//$'\n'/ }"; v="${v//$'\r'/}"
    [ -n "$v" ] || v="?"
    line+=$'\t'"$v"
  done
  printf '%s\n' "$line" >> "$PULSE_FILE"
}

# Git kökünün klasör adı (depo dışındaysa ?). İsteğe bağlı $1 = kök yolu.
# Worktree içinde ana deponun adı döner (git ortak dizini ".git" ise onun üst dizini): bench/paralel worktree'ler ayrı
# proje adıyla yazılmaz. Submodule/çıplak depoda ortak dizin ".git" değilse çalışma kökü adı kullanılır.
pulse_project() {
  local r="${1:-}" c="" base="."
  [ -z "$r" ] || base="$r"
  c="$(git -C "$base" rev-parse --git-common-dir 2>/dev/null)" || c=""
  if [ -n "$c" ]; then
    c="$(cd "$base" 2>/dev/null && cd "$c" 2>/dev/null && pwd)" || c=""
    if [ -n "$c" ] && [ "$(basename "$c")" = ".git" ]; then basename "$(dirname "$c")"; return 0; fi
  fi
  [ -n "$r" ] || r="$(git rev-parse --show-toplevel 2>/dev/null)" || true
  [ -n "$r" ] && basename "$r" || echo "?"
}

# Proje kökündeki CLAUDE.md "Seviye:" satırındaki ilk S1..S5 (yoksa ?). İsteğe bağlı $1 = kök yolu.
pulse_seviye() {
  local r="${1:-}" s=""
  [ -n "$r" ] || r="$(git rev-parse --show-toplevel 2>/dev/null)" || true
  if [ -n "$r" ] && [ -f "$r/CLAUDE.md" ]; then
    # POSIX ERE (GNU-özel \< \> yok); set -e altında boş eşleşme betiği düşürmesin
    s="$(grep -a -m1 'Seviye:' "$r/CLAUDE.md" 2>/dev/null | grep -a -oE '(^|[^A-Za-z0-9])S[1-5]([^0-9A-Za-z]|$)' | grep -a -oE 'S[1-5]' | head -n1)" || true
  fi
  [ -n "$s" ] && echo "$s" || echo "?"
}

# Tamsayı ya da ondalık (12 / 12.5) aynen yazılır; diğer her şey "?".
pulse_num_or_q() { case "${1:-}" in ''|*[!0-9.]*|.*|*.|*.*.*) echo "?" ;; *) echo "$1" ;; esac; }

# Tamsayı, ondalık (12 / 12.5) ya da açıkça "?" ise 0.
pulse_is_numq() { case "${1:-}" in "?") return 0 ;; ''|*[!0-9.]*|.*|*.|*.*.*) return 1 ;; *) return 0 ;; esac; }
# Tamsayı ya da "?" ise 0 (token, sure_ms).
pulse_is_intq() { case "${1:-}" in "?") return 0 ;; ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

PULSE_SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

pulse_cli() {
  local sub="${1:-}"; shift || true
  case "$sub" in
    claude)
      local pos=() note="-" dalga_opt=""
      while [ $# -gt 0 ]; do
        case "$1" in
          --not)   [ $# -ge 2 ] || { echo "HATA: --not değer ister" >&2; return 2; }; note="$2"; shift 2 ;;
          --dalga) [ $# -ge 2 ] || { echo "HATA: --dalga değer ister" >&2; return 2; }; dalga_opt="$2"; shift 2 ;;
          *) pos+=("$1"); shift ;;
        esac
      done
      [ "${#pos[@]}" -ge 4 ] || { echo "Kullanım: pulse.sh claude <ajan> <görev> <token> <sure_ms> [is_turu] [zorluk] [boyut] [--not \"..\"] [--dalga d]" >&2; return 2; }
      local ajan="${pos[0]}" gorev="${pos[1]}" token ms="${pos[3]}" sure
      pulse_is_intq "${pos[2]}" || { echo "HATA: <token> sayı ya da ? olmalı (argüman kaymış olabilir): '${pos[2]}'" >&2; return 2; }
      pulse_is_intq "$ms" || { echo "HATA: <sure_ms> sayı ya da ? olmalı (argüman kaymış olabilir): '$ms'" >&2; return 2; }
      token="${pos[2]}"
      case "$ajan" in wave-runner|haiku-scout|sonnet-dev|"?") ;; *) echo "UYARI: bilinmeyen ajan '$ajan' (beklenen: wave-runner|haiku-scout|sonnet-dev|?); yine de yazılıyor." >&2 ;; esac
      case "$ms" in "?") sure="?" ;; *) sure=$(( (10#$ms + 500) / 1000 )) ;; esac
      local dalga="${dalga_opt:-?}"
      [ "$ajan" = "wave-runner" ] && [ -z "$dalga_opt" ] && dalga="$gorev"
      pulse_append claude "$(pulse_project)" "$(pulse_seviye)" "$dalga" "$gorev" "$ajan" "-" subagent \
        "${pos[4]:-?}" "${pos[5]:-?}" "${pos[6]:-?}" "$sure" "-" "-" "-" "-" "-" "$token" "-" "-" "-" "-" "-" "$note" || return 1
      echo "Kaydedildi: claude $ajan $gorev token=$token sure_sn=$sure"
      ;;
    wave)
      local wusage="Kullanım: pulse.sh wave start|end <dalga> <claude5s%> <claude7g%> <opus_ctx_token> [gemini7g_kalan%] [--not \"..\"]  (sayılar tamsayı/ondalık ya da ?)"
      local wpos=() wnote=""
      while [ $# -gt 0 ]; do
        case "$1" in
          --not) [ $# -ge 2 ] || { echo "HATA: --not değer ister" >&2; return 2; }; wnote="$2"; shift 2 ;;
          *) wpos+=("$1"); shift ;;
        esac
      done
      local ph="${wpos[0]:-}" dalga="${wpos[1]:-}"
      case "$ph" in start|end) ;; *) echo "$wusage" >&2; return 2 ;; esac
      [ -n "$dalga" ] || { echo "HATA: dalga adı gerekli. $wusage" >&2; return 2; }
      [ "${#wpos[@]}" -ge 5 ] || { echo "HATA: claude5s%, claude7g% ve opus_ctx_token zorunlu (bilinmiyorsa ?). $wusage" >&2; return 2; }
      [ "${#wpos[@]}" -le 6 ] || { echo "HATA: fazla argüman. $wusage" >&2; return 2; }
      local c5="${wpos[2]}" c7="${wpos[3]}" ctx="${wpos[4]}" g7="?" wn
      [ "${#wpos[@]}" -ge 6 ] && g7="${wpos[5]}"
      for wn in "c5:$c5" "c7:$c7" "ctx:$ctx" "g7:$g7"; do
        pulse_is_numq "${wn#*:}" || { echo "HATA: ${wn%%:*} sayı ya da ? olmalı: '${wn#*:}'. $wusage" >&2; return 2; }
      done
      local wnot="c5=$c5;c7=$c7;ctx=$ctx;g7=$g7"
      [ -z "$wnote" ] || wnot="$wnot;$wnote"
      pulse_append wave "$(pulse_project)" "$(pulse_seviye)" "$dalga" "-" "-" "-" "$ph" "?" "?" "?" "-" "-" "-" "-" "-" "-" \
        "$(pulse_num_or_q "$ctx")" "$(pulse_num_or_q "$g7")" "-" "-" "-" "-" "$wnot" || return 1
      echo "Kaydedildi: wave $ph $dalga c5=$c5 c7=$c7 ctx=$ctx g7=$g7"
      if [ "$ph" = "end" ] && [ -f "$PULSE_SELF_DIR/agy-run.sh" ]; then
        local pproj pargs=(pending --dalga "$dalga") pout plast pn
        pproj="$(pulse_project)"
        [ "$pproj" = "?" ] || pargs+=(--proje "$pproj")
        pout="$(bash "$PULSE_SELF_DIR/agy-run.sh" "${pargs[@]}" 2>/dev/null)" || true
        plast="$(printf '%s\n' "$pout" | tail -n 1)"
        case "$plast" in
          VERDICTSIZ=*)
            echo "$plast" >&2
            pn="${plast#VERDICTSIZ=}"
            case "$pn" in ''|*[!0-9]*) ;; *) if [ "$pn" -gt 0 ]; then echo "UYARI: verdict'siz run var ($pn); agy-run.sh pending --dalga $dalga ile bak." >&2; fi ;; esac ;;
          *) echo "UYARI: verdict'siz run sayısı okunamadı (agy-run.sh pending)." >&2 ;;
        esac
      fi
      ;;
    *) echo "Kullanım: pulse.sh claude ... | pulse.sh wave start|end ..." >&2; return 2 ;;
  esac
}

# Doğrudan çalıştırıldıysa CLI; source edildiyse yalnızca fonksiyonlar tanımlanır.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -uo pipefail
  pulse_cli "$@"
  exit $?
fi
