#!/bin/sh
# abseil の cctz time_zone_format.cc が _XOPEN_SOURCE 500 を立てる件を、
# MidnightBSD と DragonFly で前後に建てて比べる。
#   master  = abseil master (f6fe6530)
#   honest  = abseil#2160 の枝の先 (07846a55、DragonFly 分は入っている)
#   *.diff  = それぞれに __MidnightBSD__ を足す差分
# 一本の TU を建て、続けて cmake で abseil 全体を make -k して error を数える。
set -u
D=$(cd "$(dirname "$0")" && pwd)
MASTER=f6fe6530cb2625bdad59f16a4902e5aa62445b84
HONEST=07846a550e49adc3bd5c8bb403d887f2266c9d2a
W=$HOME/small3
mkdir -p "$W" && cd "$W" || exit 1

uname -a
CXX=${CXX:-c++}
echo "CXX=$CXX"
$CXX --version 2>&1 | head -2
echo "== predefined BSD macros"
$CXX -dM -E -x c++ /dev/null | grep -iE 'bsd|dragon|midnight' | sort

get() {
	if command -v fetch >/dev/null 2>&1; then fetch -q -o "$2" "$1"
	else curl -fsSL -o "$2" "$1"; fi
}
get https://github.com/abseil/abseil-cpp/archive/$MASTER.tar.gz master.tgz || exit 1
get https://github.com/abseil/abseil-cpp/archive/$HONEST.tar.gz honest.tgz || exit 1

prep() {	# prep <name> <tgz> [diff]
	rm -rf "$1"; mkdir "$1"
	tar xzf "$2" -C "$1" --strip-components 1 || exit 1
	if [ -n "${3:-}" ]; then
		(cd "$1" && patch -p1 -s < "$3") || { echo "$1: patch failed"; exit 1; }
	fi
}
tu() {		# tu <dir>
	(cd "$1" && $CXX -std=c++17 -I. -c \
	    absl/time/internal/cctz/src/time_zone_format.cc -o /dev/null) \
	    > "$1.tu.log" 2>&1
	echo "TU $1 rc=$?"
	grep -m6 'error' "$1.tu.log"
}

prep master-before master.tgz
prep master-after  master.tgz "$D/absl-master.diff"
prep honest-before honest.tgz
prep honest-after  honest.tgz "$D/absl-honest.diff"
echo "== time_zone_format.cc alone"
for t in master-before master-after honest-before honest-after; do tu $t; done

[ "${FULL:-0}" = 1 ] || exit 0
echo "== whole abseil, cmake + make -k"
NCPU=$(sysctl -n hw.ncpu)
full() {	# full <dir>
	cmake -S "$1" -B "$1.b" -DCMAKE_BUILD_TYPE=Release \
	    -DCMAKE_CXX_STANDARD=17 > "$1.cmake.log" 2>&1 || {
		echo "FULL $1 cmake failed"; tail -20 "$1.cmake.log"; return; }
	make -C "$1.b" -k -j"$NCPU" > "$1.make.log" 2>&1
	echo "FULL $1 rc=$? errors=$(grep -c 'error:' "$1.make.log")"
	grep 'error:' "$1.make.log" | sed 's/^.*absl-[^/]*\///' | sort | uniq -c | head -20
	grep -E '^\*\*\* .*Error' "$1.make.log" | head -10
}
for t in $FULLSET; do full $t; done
