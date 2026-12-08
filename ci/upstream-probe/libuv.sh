#!/bin/sh
# 上流 libuv の先頭を、当て物の前と後で建てて test を回す。
#   DragonFly: 前は spawn が EINVAL で落ち、後は通るはず
#   MidnightBSD: 前は autotools でも CMake でも link が落ち、後は通るはず
# 引数: 上流の commit
set -u
REV=$1
P=$GITHUB_WORKSPACE/ci/upstream-probe/libuv
W=/var/tmp/uvprobe; rm -rf "$W"; mkdir -p "$W"; cd "$W" || exit 1
echo "### uname: $(uname -srm)"
fetch -q -o uv.tgz "https://github.com/libuv/libuv/archive/$REV.tar.gz" 2>/dev/null ||
	curl -sSL -o uv.tgz "https://github.com/libuv/libuv/archive/$REV.tar.gz"
ls -l uv.tgz
MK=$(command -v gmake || echo make)
SPAWN="spawn_exit_code spawn_stdout spawn_and_kill spawn_stdout_and_stderr_to_file spawn_inherit_streams"

run() {	# $1=before|after  $2=cmake|autotools
	d=$W/$1-$2; mkdir -p "$d"; tar -xzf uv.tgz -C "$d" --strip-components 1
	cd "$d" || return
	if [ "$1" = after ]; then
		for p in "$P"/*.patch; do patch -s -p1 < "$p" || echo "RESULT $1 $2 patch-failed $p"; done
	fi
	if [ "$2" = cmake ]; then
		mkdir b && cd b && cmake -DLIBUV_BUILD_TESTS=ON .. > ../configure.log 2>&1 &&
			$MK -j4 > ../build.log 2>&1
		rc=$?; T=./uv_run_tests_a
	else
		{ sh autogen.sh && ./configure; } > configure.log 2>&1 &&
			$MK -j4 > build.log 2>&1 && $MK -j4 test/run-tests > build-test.log 2>&1
		rc=$?; T=./test/run-tests
	fi
	echo "RESULT $1 $2 build rc=$rc"
	[ $rc -eq 0 ] || { tail -15 "$d"/build*.log "$d"/configure.log | grep -v '^$' | tail -25; cd "$W"; return; }
	# libuv の試験は root では走らない。build の木を開けて nobody で回す。
	chmod -R a+rwX "$d"; RUNAS="su -m nobody -c"
	for t in $SPAWN; do
		out=$($RUNAS "cd '$PWD' && $T $t" 2>&1); r=$?
		echo "RESULT $1 $2 test $t rc=$r"; echo "$out" | head -8 | sed "s/^/RESULT $1 $2 out: /"
	done
	if [ "$1" = after ] && [ "$3" = full ]; then
		$RUNAS "cd '$PWD' && $T" > full.log 2>&1; r=$?
		echo "RESULT $1 $2 full rc=$r ok=$(grep -c '^ok ' full.log) notok=$(grep -c '^not ok ' full.log)"
		grep '^not ok ' full.log | head -40
	fi
	cd "$W"
}
case "$(uname -s)" in
DragonFly)	run before cmake x; run after cmake full ;;
MidnightBSD)	run before autotools x; run after autotools full
		run before cmake x; run after cmake x ;;
esac
