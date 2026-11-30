#!/usr/bin/env bash
# Orkestra Stop hook (doğrulama kapısı): commitlenmemiş değişiklik varken
# .claude/orchestra/verify.sh kırmızıysa durmayı bir kez engeller.
# verify.sh yoksa, ağaç temizse ya da stop_hook_active=true ise hiçbir şey yapmaz.
input=$(cat)
active=$(printf '%s' "$input" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{process.stdout.write(String(JSON.parse(s).stop_hook_active===true))}catch(e){process.stdout.write("false")}})')
[ "$active" = "true" ] && exit 0

root="${CLAUDE_PROJECT_DIR:-$PWD}"
verify="$root/.claude/orchestra/verify.sh"
[ -f "$verify" ] || exit 0
cd "$root" || exit 0
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0
[ -z "$(git status --porcelain)" ] && exit 0   # temiz ağaç: test koşma

if ! out=$(bash "$verify" 2>&1); then
  printf '%s' "$out" | tail -n 30 | node -e '
let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{
  const reason="Orkestra doğrulama kapısı: build/test kırmızı ve commitlenmemiş değişiklik var. "+
    "Opus kod düzeltmez. Şunlardan birini yap: (a) düzeltmeyi zincirde bir üst basamağa görev olarak ver, "+
    "(b) rollback yap, (c) kullanıcı onayı bekleniyorsa ya da Claude DUR ise STATE.md görevine DOĞRULANAMADI/BEKLİYOR yaz ve dur.\n"+s;
  process.stdout.write(JSON.stringify({decision:"block",reason}));
});'
fi
exit 0
