#!/bin/sh
# DragonFly の libc の posix_spawn.c を、当て物の前と後で program に直接 link して、
# SETSIGDEF の全集合で spawn が通るかを測る。
set -u
W=$HOME/dflibc; rm -rf "$W"; mkdir -p "$W"; cd "$W" || exit 1
P=$GITHUB_WORKSPACE/ci/upstream-probe
uname -sr
fetch -q -o ps.c https://raw.githubusercontent.com/DragonFlyBSD/DragonFlyBSD/9845348088/lib/libc/gen/posix_spawn.c || exit 1
for f in namespace.h un-namespace.h libc_private.h; do
	fetch -q -o $f https://raw.githubusercontent.com/DragonFlyBSD/DragonFlyBSD/9845348088/lib/libc/include/$f || exit 1
done
mkdir -p lib/libc/gen; cp ps.c lib/libc/gen/posix_spawn.c
for v in before after; do
	[ $v = after ] && { patch -f -s -p1 < $P/df-libc-posix_spawn.patch || echo "RESULT after patch-failed"; }
	cc -I. -c -o ps-$v.o lib/libc/gen/posix_spawn.c 2> cc-$v.log; echo "RESULT $v compile rc=$?"; head -5 cc-$v.log
	cc -Wall -o t-$v "$P/df-spawn-sigdef.c" "$P/df-execvpe-shim.c" ps-$v.o > link-$v.log 2>&1; echo "RESULT $v link rc=$?"; sed "s/^/RESULT $v link: /" link-$v.log | head -15
	[ -x t-$v ] && ./t-$v | sed "s/^RESULT /RESULT $v /"
	nm ps-$v.o | sed "s/^/RESULT $v nm: /" | head -20
done
exit 0
