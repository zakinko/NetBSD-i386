#!/bin/sh
# 上流 zstd (dev) を MidnightBSD で、当て物の前と後で gmake install する。
#   前: No rule to make target 'install'   後: 入る。後で gmake check も回す
set -u
REV=$1
P=$GITHUB_WORKSPACE/ci/upstream-probe/zstd
W=/var/tmp/zsprobe; rm -rf "$W"; mkdir -p "$W"; cd "$W" || exit 1
echo "### uname: $(uname -srm)"
fetch -q -o z.tgz "https://github.com/facebook/zstd/archive/$REV.tar.gz" || curl -sSL -o z.tgz "https://github.com/facebook/zstd/archive/$REV.tar.gz"
ls -l z.tgz
run() {
	d=$W/$1; mkdir -p "$d"; tar -xzf z.tgz -C "$d" --strip-components 1; cd "$d" || return
	[ "$1" = after ] && for p in "$P"/*.patch; do patch -s -p1 < "$p" || echo "RESULT $1 patch-failed"; done
	gmake -j4 > build.log 2>&1; echo "RESULT $1 build rc=$?"
	gmake install PREFIX=/usr/local DESTDIR=$W/inst-$1 > install.log 2>&1; r=$?
	echo "RESULT $1 install rc=$r"; grep -i 'no rule\|error' install.log | head -5 | sed "s/^/RESULT $1 install: /"
	( cd $W/inst-$1 2>/dev/null && find . -type f | sort | sed "s/^/RESULT $1 file: /" )
	[ -x "$W/inst-$1/usr/local/bin/zstd" ] && echo "RESULT $1 run: $(LD_LIBRARY_PATH=$W/inst-$1/usr/local/lib $W/inst-$1/usr/local/bin/zstd --version)"
	if [ "$1" = after ]; then gmake -j4 check > check.log 2>&1; echo "RESULT $1 gmake check rc=$?"; tail -5 check.log; fi
	cd "$W"
}
run before; run after
