#!/bin/sh
# DragonFly の libc の posix_spawn.c を program に直接 link して、SETSIGDEF の全集合で
# spawn が通るかを測る。直しの形 (before / after=#83 / skip=SIGTHR を飛ばす /
# sys=__sys_sigaction を呼ぶ) と link の仕方 (plain / -pthread / static -pthread) の組で。
set -u
W=$HOME/dflibc; rm -rf "$W"; mkdir -p "$W"; cd "$W" || exit 1
P=$GITHUB_WORKSPACE/ci/upstream-probe
G=https://raw.githubusercontent.com/DragonFlyBSD/DragonFlyBSD/9845348088/lib/libc
uname -sr
fetch -q -o ps.c $G/gen/posix_spawn.c || exit 1
for f in namespace.h un-namespace.h libc_private.h; do fetch -q -o $f $G/include/$f || exit 1; done
grep -n '__sys_sigaction' libc_private.h namespace.h | sed 's/^/RESULT decl: /'
nm -D /lib/libc.so.* 2>/dev/null | grep -E ' (__sys_sigaction|_sigaction|sigaction)$' | sed 's/^/RESULT libc nm: /'
nm -D /usr/lib/libpthread.so* /usr/lib/libthread_xu.so* 2>/dev/null | grep -E ' (_sigaction|sigaction)$' | sed 's/^/RESULT pthread nm: /'
mkdir -p lib/libc/gen
mk() {	# $1=variant
	cp ps.c lib/libc/gen/posix_spawn.c
	[ $1 = before ] && return 0
	patch -f -s -p1 < $P/df-libc-posix_spawn.patch || { echo "RESULT $1 patch-failed"; return 1; }
	case $1 in
	skip)	sed -i '' 's/^\(\t*\)if (sigismember(&sa->sa_sigdefault, i))$/\1if (i != SIGTHR \&\& sigismember(\&sa->sa_sigdefault, i))/' lib/libc/gen/posix_spawn.c ;;
	sys)	sed -i '' 's/_sigaction(i, &sigact, NULL)/__sys_sigaction(i, \&sigact, NULL)/' lib/libc/gen/posix_spawn.c
		grep -q '__sys_sigaction' libc_private.h || sed -i '' 's|^#include "un-namespace.h"|&\nint __sys_sigaction(int, const struct sigaction *, struct sigaction *);|' lib/libc/gen/posix_spawn.c ;;
	esac
	grep -n -A5 'SETSIGDEF) {' lib/libc/gen/posix_spawn.c | sed "s/^/RESULT $1 src: /"
}
for v in before after skip sys; do
	mk $v || continue
	cc -I. -c -o ps-$v.o lib/libc/gen/posix_spawn.c 2> cc-$v.log; echo "RESULT $v compile rc=$?"; head -5 cc-$v.log
	for l in plain pthread static; do
		case $l in plain) F= ;; pthread) F=-pthread ;; static) F="-static -pthread" ;; esac
		cc -Wall $F -o t-$v-$l "$P/df-spawn-sigdef.c" "$P/df-execvpe-shim.c" ps-$v.o > link.log 2>&1; r=$?
		[ $r = 0 ] || { echo "RESULT $v $l link rc=$r"; head -5 link.log | sed "s/^/RESULT $v $l link: /"; continue; }
		./t-$v-$l | sed "s/^RESULT /RESULT $v $l /"
	done
done
exit 0
