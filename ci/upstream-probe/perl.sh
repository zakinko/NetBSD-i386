#!/bin/sh
# 上流 perl (blead) を MidnightBSD で、当て物の前と後で Configure から建てる。
#   前: osname が決まらず hints が読まれない
#   後: osname=midnightbsd、-Duseshrplib で入れた perl が libperl.so を見つける。make test
set -u
REV=$1
P=$GITHUB_WORKSPACE/ci/upstream-probe/perl
W=/var/tmp/plprobe; rm -rf "$W"; mkdir -p "$W"; cd "$W" || exit 1
echo "### uname: $(uname -srm)"
fetch -q -o p.tgz "https://github.com/Perl/perl5/archive/$REV.tar.gz" || curl -sSL -o p.tgz "https://github.com/Perl/perl5/archive/$REV.tar.gz"
ls -l p.tgz
run() {
	d=$W/$1; mkdir -p "$d"; tar -xzf p.tgz -C "$d" --strip-components 1; cd "$d" || return
	[ "$1" != before ] && for p in "$P"/*.patch; do patch -f -s -p1 < "$p" || echo "RESULT $1 patch-failed"; done
	# osonly: osname の行だけ当て、run path の case からは midnightbsd を外す
	[ "$1" = osonly ] && sed -i '' 's/freebsd|midnightbsd|minix/freebsd|minix/' Configure && echo "RESULT $1 rpath-case: $(grep -c 'freebsd|midnightbsd|minix' Configure)"
	sh Configure -des -Dusedevel -Duseshrplib -Dprefix=$W/inst-$1 < /dev/null > configure.log 2>&1
	r=$?; echo "RESULT $1 configure rc=$r"
	[ $r = 0 ] || tail -25 configure.log | sed "s/^/RESULT $1 configure-tail: /"
	grep -m3 -i "operating system name\|hints/midnightbsd\|hints/sysv\|Which of these apply" configure.log | sed "s/^/RESULT $1 configure: /"
	grep "^osname=\|^libs=\|^shrpenv=\|^ccdlflags=" config.sh 2>/dev/null | sed "s/^/RESULT $1 config.sh: /"
	make -j4 > build.log 2>&1; echo "RESULT $1 make rc=$?"; tail -5 build.log
	make install > install.log 2>&1; echo "RESULT $1 install rc=$?"
	pb=$(ls "$W/inst-$1/bin/"perl5.* 2>/dev/null | head -1); echo "RESULT $1 perl binary: $pb"; out=$("${pb:-$W/inst-$1/bin/perl}" -e 'print "perl ok $^O $]\n"' 2>&1); echo "RESULT $1 installed perl: $out"
	if [ "$1" = after ]; then
		TEST_JOBS=4 make test > test.log 2>&1; r=$?
		echo "RESULT $1 make test rc=$r"
		grep -E '^(Result|Failed|All tests|Files=)|^[^ ].*\.t +\(Wstat' test.log | head -30
		grep -E 'FAILED|not ok' test.log | head -20
	fi
	cd "$W"
}
run before; run osonly; run after
