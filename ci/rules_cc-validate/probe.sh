#!/bin/sh
# rules_cc#997 の validate_static_library.sh.tpl を、旧 (PR の cc7f170) と
# 新 (一時 file の形) で比べる。nm の出力が ARG_MAX を超える archive で、
# 旧が重複を見逃すか、新が捕まえるかを数える。
set -u
D=$(cd "$(dirname "$0")" && pwd)
W=${TMPDIR:-/tmp}/rcv.$$; mkdir -p "$W"; cd "$W" || exit 1
CC=$(command -v cc || command -v gcc || command -v clang)
FILT=$(command -v c++filt || command -v llvm-cxxfilt || echo cat)
echo "uname=$(uname -sr) sh=$(ls -l /bin/sh) cc=$CC filt=$FILT ARG_MAX=$(getconf ARG_MAX)"
gen() { # gen file prefix count extra
  awk -v p="$2" -v n="$3" 'BEGIN{for(i=0;i<n;i++)printf "int %s_a_rather_long_symbol_name_to_fill_the_nm_output_%06d(void){return %d;}\n",p,i,i}' > "$1.c"
  [ -n "${4:-}" ] && echo "$4" >> "$1.c"
  $CC -c -o "$1.o" "$1.c" || exit 1
}
echo "head -c: $(echo x | head -c 1 2>&1)"
gen sa sa 10;  gen sb sb 10
gen sd sd 10 'int dup(void){return 1;}'; gen se se 10 'int dup(void){return 2;}'
gen ba ba 20000 'int dup(void){return 1;}'; gen bb bb 20000 'int dup(void){return 2;}'
ar rc clean.a sa.o sb.o; ar rc small.a sd.o se.o; ar rc big.a ba.o bb.o
echo "nm bytes of big.a: $(nm -A -g -P big.a | wc -c)"
fail=0
for v in old new; do
  sed -e "s|%{nm}|nm|" -e "s|%{nm_extra_args}||" -e "s|%{c++filt}|$FILT|" "$D/$v.sh.tpl" > $v.sh
  for a in clean small big; do
    rm -f out.$v.$a; sh $v.sh $a.a out.$v.$a > log 2>&1; rc=$?
    want=1; [ $a = clean ] && want=0
    ok=ok; [ $rc = $want ] || ok=WRONG
    [ $v = new ] && [ $ok = WRONG ] && fail=1
    echo "$v $a rc=$rc want=$want $ok touched=$([ -e out.$v.$a ] && echo y || echo n) leftover=$(ls out.$v.$a.* 2>/dev/null | wc -l | tr -d ' ') $(dd if=log bs=300 count=1 2>/dev/null | tr '\n' '|')"
  done
done
exit $fail
