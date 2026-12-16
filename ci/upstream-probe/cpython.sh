#!/bin/sh
# 上流 CPython (main) を MidnightBSD で、当て物の前と後で --enable-shared で建てる。
#   前: 拡張 module が素の ld で link され落ちる  後: 建ち、関係する test を回す
set -u
REV=$1
# 二つ目の引数は当て物の組 (3.14 などの backport)。無ければ main 向け
P=$GITHUB_WORKSPACE/ci/upstream-probe/cpython${2:+-$2}
W=/var/tmp/pyprobe; rm -rf "$W"; mkdir -p "$W"; cd "$W" || exit 1
echo "### uname: $(uname -srm)"
echo "### cc macros: $(printf '' | cc -dM -E - | grep -E '__(FreeBSD|MidnightBSD)__' | tr '\n' ' ')"
fetch -q -o c.tgz "https://github.com/python/cpython/archive/$REV.tar.gz" || curl -sSL -o c.tgz "https://github.com/python/cpython/archive/$REV.tar.gz"
ls -l c.tgz
run() {
	d=$W/$1; mkdir -p "$d"; tar -xzf c.tgz -C "$d" --strip-components 1; cd "$d" || return
	[ "$1" = after ] && for p in "$P"/*.patch; do patch -f -s -p1 < "$p" || echo "RESULT $1 patch-failed"; done
	./configure --enable-shared CPPFLAGS=-I/usr/local/include LDFLAGS=-L/usr/local/lib > configure.log 2>&1
	echo "RESULT $1 configure rc=$?"
	grep -E "^(LDLIBRARY|LDSHARED|CCSHARED|LINKFORSHARED)=" Makefile | sed "s/^/RESULT $1 Makefile: /"
	gmake -j4 > build.log 2>&1; echo "RESULT $1 gmake rc=$?"
	grep -m5 -E "undefined symbol|Error|failed to build|Failed to build" build.log | sed "s/^/RESULT $1 build: /"
	grep -A3 -E "^The necessary bits|^Following modules built successfully but were removed|^Failed to build these modules|could not be imported" build.log | head -12
	if [ "$1" != before ] && [ -x ./python ]; then
		LD_LIBRARY_PATH=. ./python -c 'import sys, sysconfig, ctypes; print("python ok", sys.version.split()[0], sys.platform, sysconfig.get_config_var("LDSHARED"))' 2>&1 | sed "s/^/RESULT $1 run: /"
		# root では落ちる試験が多いので、木を開けて nobody で回し、落ちた試験は -W で中身を出す
		chmod -R a+rwX "$d"
		su -m nobody -c "cd '$d' && LD_LIBRARY_PATH=. HOME='$d' ./python -m test -j4 -W --timeout 900 test_sysconfig test_ctypes test_capi test_embed test_import test_os test_subprocess test_build_details" > test.log 2>&1
		echo "RESULT $1 tests rc=$?"; grep -E "^(Total tests|.*(skipped|failed|ERROR|FAIL))|^(Total tests|Result|== Tests result|[0-9]+ tests? (OK|failed|skipped))|failed:|^ +test_" test.log | tail -15
		grep -E '^(FAIL|ERROR): ' test.log | sort -u | sed "s/^/RESULT $1 case: /"
	fi
	cd "$W"
}
case "$(uname -s)" in
FreeBSD)	run ctrl ;;   # 対照: 当て物の要らない FreeBSD で同じ版・同じ試験
*)	run before; run after ;;
esac
