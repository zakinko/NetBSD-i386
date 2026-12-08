#!/bin/sh
# 上流 CMake (master) を当て物の前と後で bootstrap する。
#   DragonFly:   cmInstrumentationInterrupt.cxx の SA_RESETHAND (cmake-df)
#   MidnightBSD: Platform/MidnightBSD と同梱 libuv (cmake-mbsd)
# 引数: 上流の commit
set -u
REV=$1
case "$(uname -s)" in
DragonFly)	P=$GITHUB_WORKSPACE/ci/upstream-probe/cmake-df; BOPT="--system-libuv" ;;
MidnightBSD)	P=$GITHUB_WORKSPACE/ci/upstream-probe/cmake-mbsd; BOPT="" ;;
esac
W=/var/tmp/cmprobe; rm -rf "$W"; mkdir -p "$W"; cd "$W" || exit 1
echo "### uname: $(uname -srm)"
echo "### cc macros: $(printf '' | cc -dM -E - | grep -E '__(FreeBSD|MidnightBSD|DragonFly)__' | tr '\n' ' ')"
fetch -q -o c.tgz "https://github.com/Kitware/CMake/archive/$REV.tar.gz" || curl -sSL -o c.tgz "https://github.com/Kitware/CMake/archive/$REV.tar.gz"
ls -l c.tgz
mkdir proj; cat > proj/CMakeLists.txt <<'C'
cmake_minimum_required(VERSION 3.20)
project(p C)
find_library(M_LIB m)
message(STATUS "probe: CMAKE_SYSTEM_NAME=${CMAKE_SYSTEM_NAME} BSD=${BSD} CMAKE_HOST_BSD=${CMAKE_HOST_BSD} M_LIB=${M_LIB} SHLIB_FLAG=${CMAKE_SHARED_LIBRARY_CREATE_C_FLAGS}")
C
run() {
	d=$W/$1; mkdir -p "$d"; tar -xzf c.tgz -C "$d" --strip-components 1; cd "$d" || return
	[ "$1" = after ] && for p in "$P"/*.patch; do patch -f -s -p1 < "$p" || echo "RESULT $1 patch-failed $p"; done
	# DragonFly: 同梱の libuv は libc の posix_spawn の不具合 (SETSIGDEF と signal 128) を踏む。
	# 前と後の両方に libuv 側の手当てを当て、CMake の当て物だけの差を見る。
	if [ "$(uname -s)" = DragonFly ]; then
		patch -f -s -p1 -d Utilities/cmlibuv < "$GITHUB_WORKSPACE/ci/upstream-probe/libuv/0001-unix-use-fork-instead-of-posix_spawn-on-DragonFly.patch" && echo "RESULT $1 cmlibuv-fork applied" || echo "RESULT $1 cmlibuv-fork FAILED"
	fi
	./bootstrap --parallel=4 $BOPT > bootstrap.log 2>&1; r=$?
	echo "RESULT $1 bootstrap rc=$r"
	grep -m3 -E "SA_RESETHAND|unknown to CMake|System is unknown|Undefined symbol|undefined reference" bootstrap.log | sed "s/^/RESULT $1 bootstrap: /"
	[ $r -eq 0 ] || { grep -B3 -A12 "CMake Error" bootstrap.log | head -60 | sed "s/^/RESULT $1 bserr: /"; cd "$W"; return; }
	gmake -j4 > build.log 2>&1 || make -j4 > build.log 2>&1; r=$?
	echo "RESULT $1 build rc=$r"; [ $r -eq 0 ] || { tail -15 build.log; cd "$W"; return; }
	rm -rf "$W/pb-$1"; ./bin/cmake -S "$W/proj" -B "$W/pb-$1" 2>&1 | grep -E "probe:|unknown|Warning" | sed "s/^/RESULT $1 project: /"
	if [ "$1" = after ]; then
		./bin/ctest -j4 -R '^(CMakeLib\.|kwsys\.|RunCMake\.(CommandLine|install|find_library|Platform))' > ctest.log 2>&1
		echo "RESULT $1 ctest rc=$?"; grep -E "tests passed|tests failed|\*\*\*Failed|Not Run|Timeout" ctest.log | head -20; ./bin/ctest --rerun-failed --output-on-failure 2>&1 | grep -iE "error|fail|expect|actual|unexpected" | head -60 | sed "s/^/RESULT $1 ctfail: /"
	fi
	cd "$W"
}
run before; run after
