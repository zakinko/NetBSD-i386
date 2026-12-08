#!/bin/sh
# 上流 CMake (master) を当て物の前と後で bootstrap する。
#   DragonFly:   cmInstrumentationInterrupt.cxx の SA_RESETHAND (cmake-df)
#   MidnightBSD: Platform/MidnightBSD と同梱 libuv (cmake-mbsd)
# 引数: 上流の commit
set -u
REV=$1
case "$(uname -s)" in
DragonFly)	P=$GITHUB_WORKSPACE/ci/upstream-probe/cmake-df; BOPT="--system-libuv --system-curl --system-libarchive" ;;
FreeBSD|NetBSD)	P=; BOPT= ;;   # 対照: 当て物なしで全試験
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
# DragonFly: 箱の libuv は libc の posix_spawn の不具合 (SETSIGDEF と signal 128) を踏み、
# bootstrap が子を起こせない。DragonFlyBSD/DragonFlyBSD#83 の直しを当てた posix_spawn.c を
# 共有ライブラリにして前と後の両方で LD_PRELOAD し、CMake の当て物だけの差を見る。
PRELOAD=
if [ "$(uname -s)" = DragonFly ]; then
	G=https://raw.githubusercontent.com/DragonFlyBSD/DragonFlyBSD/9845348088/lib/libc
	mkdir -p "$W/ps/lib/libc/gen" && (
		cd "$W/ps" &&
		fetch -q -o lib/libc/gen/posix_spawn.c $G/gen/posix_spawn.c &&
		for f in namespace.h un-namespace.h libc_private.h; do fetch -q -o $f $G/include/$f || exit 1; done &&
		patch -f -s -p1 < "$GITHUB_WORKSPACE/ci/upstream-probe/df-libc-posix_spawn.patch" &&
		cc -I. -shared -fPIC -o libps.so lib/libc/gen/posix_spawn.c "$GITHUB_WORKSPACE/ci/upstream-probe/df-execvpe-path.c"
	) && PRELOAD=$W/ps/libps.so
	echo "RESULT preload: ${PRELOAD:-FAILED}"
	[ -n "$PRELOAD" ] && export LD_PRELOAD=$PRELOAD
fi
run() {
	d=$W/$1; mkdir -p "$d"; tar -xzf c.tgz -C "$d" --strip-components 1; cd "$d" || return
	[ "$1" = after ] && for p in "$P"/*.patch; do patch -f -s -p1 < "$p" || echo "RESULT $1 patch-failed $p"; done
	./bootstrap --parallel=4 $BOPT > bootstrap.log 2>&1; r=$?
	echo "RESULT $1 bootstrap rc=$r"
	grep -m3 -E "SA_RESETHAND|unknown to CMake|System is unknown|Undefined symbol|undefined reference" bootstrap.log | sed "s/^/RESULT $1 bootstrap: /"
	[ $r -eq 0 ] || { grep -B3 -A12 "CMake Error" bootstrap.log | head -60 | sed "s/^/RESULT $1 bserr: /"; cd "$W"; return; }
	gmake -j4 > build.log 2>&1; r=$?
	[ $r -eq 0 ] || grep -m8 -E 'error|Error' build.log | sed "s/^/RESULT $1 gmake-err: /"
	echo "RESULT $1 build rc=$r"; [ $r -eq 0 ] || { tail -15 build.log; cd "$W"; return; }
	rm -rf "$W/pb-$1"; ./bin/cmake -S "$W/proj" -B "$W/pb-$1" 2>&1 | grep -E "probe:|unknown|Warning" | sed "s/^/RESULT $1 project: /"
	if [ "$1" != before ]; then
		./bin/ctest -j4 -R '^(CMakeLib\.|kwsys\.|RunCMake\.(CommandLine|install|find_library|Platform|file-GET_RUNTIME_DEPENDENCIES))' > ctest.log 2>&1
		echo "RESULT $1 ctest rc=$?"; grep -E "tests passed|tests failed" ctest.log
		grep -E "\*\*\*Failed|Not Run|Timeout" ctest.log | sed "s/^/RESULT $1 selfail: /"
		# 全試験。落ちた物の名前を全部出す (対照と突き合わせる)
		./bin/ctest -j4 --timeout 600 > ctest-all.log 2>&1
		echo "RESULT $1 ctest-all rc=$?"; grep -E '\*\*\*(Failed|Exception)|Timeout' ctest-all.log | sed "s/^/RESULT $1 allfail2: /"; grep -E "tests passed|tests failed" ctest-all.log | sed "s/^/RESULT $1 all: /"
		sed -n '/The following tests FAILED/,$p' ctest-all.log | grep -E '^[[:space:]]+[0-9]+ - ' | sed "s/^/RESULT $1 allfail: /"
		./bin/ctest --rerun-failed --output-on-failure > ctest-re.log 2>&1
		grep -E -B2 -A6 'FAILED:|actual-stderr|Error' ctest-re.log | head -150 | sed "s/^/RESULT $1 refail: /"
	fi
	cd "$W"
}
case "$(uname -s)" in
FreeBSD|NetBSD)	run ctrl ;;
*)	run before; run after ;;
esac
