#!/bin/sh
# 上流 emacs (master) を MidnightBSD で、当て物の前と後で configure から建てる。
#   前: configure が "does not support" で止まる  後: 建ち、起動し、関係する test を回す
set -u
REV=$1
P=$GITHUB_WORKSPACE/ci/upstream-probe/emacs
W=/var/tmp/emprobe; rm -rf "$W"; mkdir -p "$W"; cd "$W" || exit 1
echo "### uname: $(uname -srm)"
fetch -q -o e.tgz "https://github.com/emacs-mirror/emacs/archive/$REV.tar.gz" || curl -sSL -o e.tgz "https://github.com/emacs-mirror/emacs/archive/$REV.tar.gz"
ls -l e.tgz
run() {
	d=$W/$1; mkdir -p "$d"; tar -xzf e.tgz -C "$d" --strip-components 1; cd "$d" || return
	[ "$1" = after ] && for p in "$P"/*.patch; do patch -s -p1 < "$p" || echo "RESULT $1 patch-failed"; done
	./autogen.sh autoconf > autogen.log 2>&1; echo "RESULT $1 autogen rc=$?"
	./configure --without-x --without-all --with-gnutls=ifavailable MAKE=gmake > configure.log 2>&1
	echo "RESULT $1 configure rc=$?"; tail -3 configure.log | sed "s/^/RESULT $1 configure: /"
	[ -f Makefile ] || { cd "$W"; return; }
	grep -m1 '^opsys\|canonical' src/config.h 2>/dev/null; grep -m2 -E "^#define (SYSTEM_TYPE|EMACS_CONFIGURATION)" src/config.h | sed "s/^/RESULT $1 config.h: /"
	gmake -j4 > build.log 2>&1; echo "RESULT $1 gmake rc=$?"; tail -5 build.log
	echo "RESULT $1 run: $(./src/emacs -Q --batch --eval '(princ (format "%s %s %s" emacs-version system-type system-configuration))' 2>&1)"
	gmake -C test lisp/files-tests src/process-tests src/fileio-tests lisp/net/network-stream-tests > test.log 2>&1
	echo "RESULT $1 tests rc=$?"; grep -E "^(Ran|[0-9]+ (unexpected|skipped))|SUMMARY|unexpected" test.log | head -15
	cd "$W"
}
run before; run after
