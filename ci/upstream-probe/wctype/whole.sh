#!/bin/sh
# 引数: 作業 dir。/usr/src の libstdc++ を丸ごと、素の形と直した形で建てて試す
set -e
W=$1
cat /etc/release | head -1; c++ --version | head -1
D=/usr/src/external/gpl3/gcc/lib/libstdc++-v3
M="make -j4 USETOOLS=never MKUPDATE=no MKMAN=no MKINFO=no MKDOC=no MKHTML=no MKDEBUG=no MKCOMPAT=no MKLINT=no"
build()
{
	cd $D
	n=0
	until $M dependall > "$W/$1.log" 2>&1; do
		# 木の中の他の library は、入っている物を写して代える
		a=$(sed -n "s/.*don't know how to make \(\/usr\/src\/[^ ]*\)\/lib\([a-z_]*\)\.a\..*/\1 \2/p" "$W/$1.log" | head -1)
		n=$((n + 1))
		if [ -z "$a" ] || [ $n -gt 6 ]; then
			grep -nE 'error|\*\*\*|know how' "$W/$1.log" | cut -c1-300 | head -30
			tail -15 "$W/$1.log" | cut -c1-300
			exit 1
		fi
		set -- "$1" $a
		echo "copy lib$3 to $2"; cp -p /usr/lib/lib$3.* "$2"/
	done
	grep -nE '(warning|error):' "$W/$1.log" | head -20 || true
	so=$(find $D -name 'libstdc++.so.*.*' ! -name '*.map*' -type f | head -1)
	mkdir -p /lib-$1; cp "$so" /lib-$1/libstdc++.so.9
	ls -l "$so"; file -L /lib-$1/libstdc++.so.9 | grep -q 'ELF.*shared object' || exit 1
	nm -D "$so" | awk '{print $(NF-1), $NF}' | sort > /lib-$1/syms
	wc -l /lib-$1/syms
}
run()
{
	echo "== $1"
	for t in r t; do
		LD_LIBRARY_PATH=/lib-$1 ldd /$t.bin | grep "=> /lib-$1/libstdc" || exit 1
		LD_LIBRARY_PATH=/lib-$1 /$t.bin || true
	done
}
c++ -O2 -std=c++17 "$W/r.cc" -o /r.bin
c++ -O2 -std=c++17 "$W/t.cc" -o /t.bin
build orig
(cd /usr/src && patch -p0 -F0 -f < "$W/wctype.diff")
build fix
grep -E 'ctype_members' "$W/fix.log" | grep -oE '(-std=[^ ]*|-W[^ ]*)' | sort | uniq -c
run orig; run fix
echo "== exported symbols"; diff /lib-orig/syms /lib-fix/syms && echo same
