#!/usr/bin/env bash
# Orkestra Stop hook (doğrulama kapısı): commitlenmemiş değişiklik varken
# yalnızca onaylı .claude/orchestra/verify.sh kırmızıysa durmayı bir kez engeller.
# verify.sh yoksa, ağaç temizse ya da stop_hook_active=true ise hiçbir şey yapmaz.
# Onay kaydı: check.sh --onayla [proje-kökü]

onay_file="$HOME/.claude/orchestra/verify-onay.tsv"

winpath_dir() {
  local p="${1//\\//}"
  [ -n "$p" ] || return 1
  CDPATH= cd -- "$p" 2>/dev/null && { pwd -W 2>/dev/null || pwd; }
}

winpath_file() {
  local p="${1//\\//}" d
  d="$(winpath_dir "$(dirname -- "$p")")" || return 1
  [ -n "$d" ] || return 1
  printf '%s/%s\n' "${d%/}" "$(basename -- "$p")"
}

# Ortak yardımcı (node): kanonik proje yolu (fs.realpathSync.native, win32 küçük harf, "/" ayraç)
# ve verify.sh SHA-256 özeti; python/jq/sha256sum/realpath kullanmaz.
run_onay_node() {
  node -e '
const fs = require("fs");
const crypto = require("crypto");
const [mode, rootWin, fileWin, onayWin, tmpOnayWin] = process.argv.slice(1);

function canonRoot(p) {
  let r = fs.realpathSync.native(p).replace(/\\/g, "/");
  if (process.platform === "win32") r = r.toLowerCase();
  if (r.length > 1 && !/^[a-z]:\/$/i.test(r)) r = r.replace(/\/+$/, "");
  return r;
}

function sha256Buf(buf) {
  return crypto.createHash("sha256").update(buf).digest("hex");
}

function parseValidLine(line) {
  if (!line || line.includes("\0")) return null;
  const cols = line.split("\t");
  if (cols.length !== 3) return null;
  if (!cols[0] || !/^[0-9a-f]{64}$/.test(cols[1]) || !/^\d{4}-\d{2}-\d{2}T/.test(cols[2]) || Number.isNaN(Date.parse(cols[2]))) return null;
  return cols;
}

function escapeControl(s) {
  let out = "";
  for (const ch of s) {
    const cp = ch.codePointAt(0);
    if (cp === 0x09) {
      out += ch;
    } else if (cp < 0x20) {
      out += "^" + String.fromCharCode(cp + 64);
    } else if (cp === 0x7f) {
      out += "^?";
    } else if (cp >= 0x80 && cp <= 0x9f) {
      out += "M-^" + String.fromCharCode(cp - 64);
    } else if ((cp >= 0x202a && cp <= 0x202e) || (cp >= 0x2066 && cp <= 0x2069) || cp === 0x200e || cp === 0x200f || cp === 0x061c) {
      out += "\\u{" + cp.toString(16) + "}";
    } else {
      out += ch;
    }
  }
  return out;
}

if (mode === "stale") {
  try {
    if (!rootWin) process.exit(1);
    const st = fs.lstatSync(rootWin);
    process.exit(st.isDirectory() && (Date.now() - st.mtimeMs) > 60000 ? 0 : 1);
  } catch (e) {
    process.exit(1);
  }
}

if (mode === "approve") {
  let realRoot, buf;
  try {
    realRoot = canonRoot(rootWin);
    buf = fs.readFileSync(fileWin);
  } catch (e) {
    process.stderr.write("HATA: proje kökü veya verify.sh okunamadı.\n");
    process.exit(1);
  }
  if (!realRoot || realRoot.includes("\t") || realRoot.includes("\n") || realRoot.includes("\r") || realRoot.includes("\0")) {
    process.stderr.write("HATA: geçersiz proje yolu.\n");
    process.exit(1);
  }
  const hash = sha256Buf(buf);
  let existing = "";
  try {
    existing = fs.readFileSync(onayWin, "utf8");
  } catch (e) {
    if (!e || e.code !== "ENOENT") {
      process.stderr.write("HATA: onay dosyası okunamadı: " + onayWin + "\n");
      process.exit(1);
    }
  }
  const kept = [];
  let invalidCount = 0;
  for (const raw of existing.split(/\r?\n/)) {
    if (!raw) continue;
    const cols = parseValidLine(raw);
    if (!cols) {
      invalidCount++;
      kept.push(raw);
    } else if (cols[0] !== realRoot) {
      kept.push(raw);
    }
  }
  kept.push(realRoot + "\t" + hash + "\t" + new Date().toISOString());

  const rawLines = buf.toString("utf8").split("\n");
  if (rawLines.length > 0 && rawLines[rawLines.length - 1] === "") rawLines.pop();
  const escapedLines = rawLines.map(escapeControl);
  const previewBody = escapedLines.length > 0 ? escapedLines.join("\n") + "\n" : "";
  process.stdout.write("verify.sh içeriği (" + rawLines.length + " satır):\n" + previewBody);

  if (invalidCount > 0) {
    process.stderr.write("UYARI: onay dosyasında " + invalidCount + " geçersiz satır korundu\n");
  }
  try {
    fs.writeFileSync(tmpOnayWin, kept.join("\n") + "\n", "utf8");
  } catch (e) {
    process.stderr.write("HATA: geçici onay dosyası yazılamadı.\n");
    process.exit(1);
  }
  process.exit(0);
}

if (mode === "check") {
  let realRoot = "";
  try {
    realRoot = canonRoot(rootWin);
  } catch (e) {
    process.stdout.write("SKIP\t" + String(rootWin || "").replace(/\\/g, "/"));
    process.exit(0);
  }
  if (!fileWin) {
    process.stdout.write("SKIP\t" + realRoot);
    process.exit(0);
  }
  let hash = "";
  try {
    hash = sha256Buf(fs.readFileSync(fileWin));
  } catch (e) {
    process.stdout.write("SKIP\t" + realRoot);
    process.exit(0);
  }
  if (!onayWin) {
    process.stdout.write("SKIP\t" + realRoot);
    process.exit(0);
  }
  let content = "";
  try {
    content = fs.readFileSync(onayWin, "utf8");
  } catch (e) {
    process.stdout.write("SKIP\t" + realRoot);
    process.exit(0);
  }
  if (!content || content.includes("\0")) {
    process.stdout.write("SKIP\t" + realRoot);
    process.exit(0);
  }
  let matched = false;
  let seenHash = null;
  for (const raw of content.split(/\r?\n/)) {
    if (!raw) continue;
    const cols = parseValidLine(raw);
    if (!cols) continue;
    if (cols[0] === realRoot) {
      if (seenHash !== null && seenHash !== cols[1]) {
        matched = false;
        break;
      }
      seenHash = cols[1];
      matched = cols[1] === hash;
    }
  }
  process.stdout.write((matched ? "OK\t" : "SKIP\t") + realRoot);
  process.exit(0);
}
' "$@"
}

# --- ONAY MODU: check.sh --onayla [proje-kökü] (stdin okunmaz) ---
if [ "${1:-}" = "--onayla" ]; then
  if [ "$#" -gt 2 ]; then
    echo "HATA: fazla argüman (yolda boşluk varsa tırnak içine alın). Kullanım: check.sh --onayla [proje-kökü]" >&2
    exit 1
  fi
  if [ -z "${HOME:-}" ]; then
    echo "HATA: HOME tanımlı değil." >&2
    exit 1
  fi
  target_root="${2:-$PWD}"
  [ -n "$target_root" ] || target_root="$PWD"
  verify="$target_root/.claude/orchestra/verify.sh"
  if [ ! -f "$verify" ]; then
    echo "HATA: verify.sh bulunamadı: $verify" >&2
    exit 1
  fi
  root_win="$(winpath_dir "$target_root")" || {
    echo "HATA: proje kökü çözülemedi: $target_root" >&2
    exit 1
  }
  verify_win="${root_win%/}/.claude/orchestra/verify.sh"
  onay_dir="$(dirname -- "${onay_file//\\//}")"
  mkdir -p -- "$onay_dir" 2>/dev/null || {
    echo "HATA: onay klasörü oluşturulamadı: $onay_dir" >&2
    exit 1
  }
  onay_win="$(winpath_file "$onay_file")" || {
    echo "HATA: onay dosyası yolu çözülemedi: $onay_file" >&2
    exit 1
  }

  tmp_onay=""
  lock_dir="$onay_dir/.kilit"
  lock_acquired=0
  cleanup_onay() {
    if [ -n "${tmp_onay:-}" ]; then
      rm -f -- "$tmp_onay" 2>/dev/null || :
      tmp_onay=""
    fi
    if [ "${lock_acquired:-0}" = "1" ]; then
      rmdir -- "$lock_dir" 2>/dev/null || :
      lock_acquired=0
    fi
  }
  trap 'cleanup_onay' EXIT
  trap 'cleanup_onay; exit 1' INT TERM HUP

  tries=0
  while ! { mkdir -- "$lock_dir" 2>/dev/null && lock_acquired=1; }; do
    tries=$((tries + 1))
    if [ "$tries" -ge 25 ]; then
      lock_win="$(winpath_file "$lock_dir" 2>/dev/null)" || lock_win=""
      if [ -n "$lock_win" ] && run_onay_node stale "$lock_win" 2>/dev/null && rmdir -- "$lock_dir" 2>/dev/null; then
        echo "UYARI: bayat kilit kaldırıldı" >&2
        if mkdir -- "$lock_dir" 2>/dev/null && lock_acquired=1; then
          break
        fi
      fi
      echo "HATA: onay kilidi alınamadı: $lock_dir" >&2
      exit 1
    fi
    sleep 0.2
  done

  tmp_onay="$(mktemp "$onay_dir/verify-onay.XXXXXXXXXX" 2>/dev/null)" || {
    echo "HATA: geçici onay dosyası oluşturulamadı: $onay_dir" >&2
    exit 1
  }
  tmp_onay_win="$(winpath_file "$tmp_onay")" || {
    echo "HATA: geçici onay dosyası yolu çözülemedi: $tmp_onay" >&2
    exit 1
  }
  if ! run_onay_node approve "$root_win" "$verify_win" "$onay_win" "$tmp_onay_win"; then
    exit 1
  fi
  last_line=""
  while IFS= read -r _line || [ -n "$_line" ]; do
    [ -n "$_line" ] && last_line="$_line"
  done < "$tmp_onay"
  tab=$'\t'
  onay_root="${last_line%%${tab}*}"
  _rest="${last_line#*${tab}}"
  onay_hash="${_rest%%${tab}*}"
  if ! mv -f -- "$tmp_onay" "${onay_file//\\//}" 2>/dev/null; then
    echo "HATA: onay dosyası güncellenemedi: $onay_file" >&2
    exit 1
  fi
  tmp_onay=""
  printf 'Onaylandı: %s (%s)\n' "$onay_root" "${onay_hash:0:12}"
  cleanup_onay
  exit 0
fi

# --- HOOK MODU ---
tmp_verify=""
cleanup_hook() {
  if [ -n "${tmp_verify:-}" ]; then
    rm -f -- "$tmp_verify" 2>/dev/null || :
    tmp_verify=""
  fi
}
trap 'cleanup_hook' EXIT
trap 'cleanup_hook; exit 0' INT TERM HUP

input=$(cat)
active=$(printf '%s' "$input" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{process.stdout.write(String(JSON.parse(s).stop_hook_active===true))}catch(e){process.stdout.write("false")}})')
[ "$active" = "true" ] && exit 0

root="${CLAUDE_PROJECT_DIR:-$PWD}"
verify="$root/.claude/orchestra/verify.sh"
[ -f "$verify" ] || exit 0
onay_win=""
[ -n "${HOME:-}" ] && [ -e "${onay_file//\\//}" ] && onay_win="$(winpath_file "$onay_file" 2>/dev/null)"
CDPATH= cd -- "$root" >/dev/null 2>&1 || exit 0
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0
[ -z "$(git status --porcelain)" ] && exit 0   # temiz ağaç: test koşma

root_win="$(pwd -W 2>/dev/null || pwd)"
skip_warn() {
  local p="$1" q_p=""
  [ -n "$p" ] || p="${root_win//\\//}"
  printf -v q_p '%q' "$p"
  printf 'Orkestra doğrulama kapısı atlandı: verify.sh onaylı değil veya değişmiş (%s). İçeriği kontrol edip onaylamak için: bash ~/.claude/skills/agent-model-routing/scripts/check.sh --onayla %s\n' "$p" "$q_p" >&2
  exit 0
}

tmp_verify_win=""
if [ -n "${HOME:-}" ]; then
  tmp_dir="${HOME//\\//}/.claude/orchestra/tmp"
  if mkdir -p -- "$tmp_dir" 2>/dev/null; then
    chmod 700 -- "$tmp_dir" 2>/dev/null || :
    tmp_verify="$(mktemp "$tmp_dir/orch-verify.XXXXXXXXXX" 2>/dev/null)" || tmp_verify=""
  fi
fi
if [ -n "$tmp_verify" ] && cp -- ".claude/orchestra/verify.sh" "$tmp_verify" 2>/dev/null; then
  tmp_verify_win="$(winpath_file "$tmp_verify" 2>/dev/null)" || tmp_verify_win=""
fi

check_res="$(run_onay_node check "$root_win" "$tmp_verify_win" "$onay_win" 2>/dev/null)" || check_res=""
check_res="${check_res%$'\r'}"
check_status="${check_res%%$'\t'*}"
canon_root=""
case "$check_res" in *$'\t'*) canon_root="${check_res#*$'\t'}" ;; esac

if [ "$check_status" != "OK" ]; then
  cleanup_hook
  skip_warn "$canon_root"
fi

out=$(bash "$tmp_verify" 2>&1)
rc=$?
cleanup_hook

if [ "$rc" -ne 0 ]; then
  printf '%s' "$out" | tail -n 30 | node -e '
let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{
  const reason="Orkestra doğrulama kapısı: build/test kırmızı ve commitlenmemiş değişiklik var. "+
    "Opus kod düzeltmez. Şunlardan birini yap: (a) düzeltmeyi zincirde bir üst basamağa görev olarak ver, "+
    "(b) rollback yap, (c) kullanıcı onayı bekleniyorsa ya da Claude DUR ise STATE.md görevine DOĞRULANAMADI/BEKLİYOR yaz ve dur.\n"+s;
  process.stdout.write(JSON.stringify({decision:"block",reason}));
});'
fi
exit 0
