#!/usr/bin/env bash
# Orkestra Stop hook (doğrulama kapısı): commitlenmemiş değişiklik varken
# yalnızca onaylı .claude/orchestra/verify.sh kırmızıysa durmayı bir kez engeller.
# verify.sh yoksa, ağaç temizse ya da stop_hook_active=true ise hiçbir şey yapmaz.
# Onay kaydı: check.sh --onayla [proje-kökü]

onay_file="${ORCH_ONAY_FILE:-$HOME/.claude/orchestra/verify-onay.tsv}"

winpath_dir() {
  local p="${1//\\//}"
  CDPATH= cd -- "$p" 2>/dev/null && { pwd -W 2>/dev/null || pwd; }
}

winpath_file() {
  local p="${1//\\//}" d
  d="$(winpath_dir "$(dirname -- "$p")")" || return 1
  [ -n "$d" ] || return 1
  printf '%s/%s\n' "${d%/}" "$(basename -- "$p")"
}

# Ortak yardımcı (node): kanonik proje yolu (fs.realpathSync, win32 küçük harf, "/" ayraç)
# ve verify.sh SHA-256 özeti; python/jq/sha256sum/realpath kullanmaz.
run_onay_node() {
  node -e '
const fs = require("fs");
const crypto = require("crypto");
const [mode, rootWin, fileWin, onayWin, tmpOnayWin] = process.argv.slice(1);

function canonRoot(p) {
  let r = fs.realpathSync(p).replace(/\\/g, "/");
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
  for (const raw of existing.split(/\r?\n/)) {
    if (!raw) continue;
    const cols = parseValidLine(raw);
    if (cols && cols[0] !== realRoot) kept.push(raw);
  }
  kept.push(realRoot + "\t" + hash + "\t" + new Date().toISOString());
  try {
    fs.writeFileSync(tmpOnayWin, kept.join("\n") + "\n", "utf8");
  } catch (e) {
    process.stderr.write("HATA: geçici onay dosyası yazılamadı.\n");
    process.exit(1);
  }
  const lines = buf.toString("utf8").replace(/\r\n/g, "\n").split("\n");
  if (lines.length > 0 && lines[lines.length - 1] === "") lines.pop();
  const preview = lines.slice(0, 20).join("\n");
  process.stdout.write(
    "Onaylandı: " + realRoot + " (" + hash.slice(0, 12) + ")\n" +
    "verify.sh içeriği:\n" +
    (preview ? preview + "\n" : "")
  );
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
    if (!cols) {
      matched = false;
      break;
    }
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
  verify_win="$root_win/.claude/orchestra/verify.sh"
  onay_dir="$(dirname -- "${onay_file//\\//}")"
  mkdir -p -- "$onay_dir" 2>/dev/null || {
    echo "HATA: onay klasörü oluşturulamadı: $onay_dir" >&2
    exit 1
  }
  onay_win="$(winpath_file "$onay_file")" || {
    echo "HATA: onay dosyası yolu çözülemedi: $onay_file" >&2
    exit 1
  }
  tmp_onay="${onay_file//\\//}.tmp.$$"
  tmp_onay_win="$onay_win.tmp.$$"
  approve_out="$(run_onay_node approve "$root_win" "$verify_win" "$onay_win" "$tmp_onay_win")" || {
    rm -f -- "$tmp_onay" 2>/dev/null
    exit 1
  }
  if ! mv -f -- "$tmp_onay" "$onay_file" 2>/dev/null; then
    rm -f -- "$tmp_onay" 2>/dev/null
    echo "HATA: onay dosyası güncellenemedi: $onay_file" >&2
    exit 1
  fi
  printf '%s\n' "$approve_out"
  exit 0
fi

# --- HOOK MODU ---
input=$(cat)
active=$(printf '%s' "$input" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{process.stdout.write(String(JSON.parse(s).stop_hook_active===true))}catch(e){process.stdout.write("false")}})')
[ "$active" = "true" ] && exit 0

root="${CLAUDE_PROJECT_DIR:-$PWD}"
verify="$root/.claude/orchestra/verify.sh"
[ -f "$verify" ] || exit 0
onay_win=""
[ -e "${onay_file//\\//}" ] && onay_win="$(winpath_file "$onay_file" 2>/dev/null)"
CDPATH= cd -- "$root" >/dev/null 2>&1 || exit 0
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0
[ -z "$(git status --porcelain)" ] && exit 0   # temiz ağaç: test koşma

root_win="$(pwd -W 2>/dev/null || pwd)"
skip_warn() {
  local p="$1"
  [ -n "$p" ] || p="${root_win//\\//}"
  printf 'Orkestra doğrulama kapısı atlandı: verify.sh onaylı değil veya değişmiş (%s). İçeriği kontrol edip onaylamak için: bash ~/.claude/skills/agent-model-routing/scripts/check.sh --onayla %s\n' "$p" "$p" >&2
  exit 0
}

tmp_dir="${TMPDIR:-/tmp}"
tmp_dir="${tmp_dir%/}"
[ -n "$tmp_dir" ] || tmp_dir="/tmp"
tmp_verify=""
trap '[ -z "$tmp_verify" ] || rm -f -- "$tmp_verify" 2>/dev/null; :' EXIT

tmp_verify_win=""
tmp_verify="$(mktemp "$tmp_dir/orch-verify.XXXXXXXXXX" 2>/dev/null)" || tmp_verify=""
[ -n "$tmp_verify" ] || tmp_verify="$(mktemp 2>/dev/null)" || tmp_verify=""
if [ -n "$tmp_verify" ] && cp -- ".claude/orchestra/verify.sh" "$tmp_verify" 2>/dev/null; then
  tmp_verify_win="$(winpath_file "$tmp_verify" 2>/dev/null)" || tmp_verify_win=""
fi

check_res="$(run_onay_node check "$root_win" "$tmp_verify_win" "$onay_win" 2>/dev/null)" || check_res=""
check_res="${check_res%$'\r'}"
check_status="${check_res%%$'\t'*}"
canon_root=""
case "$check_res" in *$'\t'*) canon_root="${check_res#*$'\t'}" ;; esac

if [ "$check_status" != "OK" ]; then
  rm -f -- "$tmp_verify" 2>/dev/null
  tmp_verify=""
  skip_warn "$canon_root"
fi

out=$(bash "$tmp_verify" 2>&1)
rc=$?
rm -f -- "$tmp_verify" 2>/dev/null
tmp_verify=""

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
