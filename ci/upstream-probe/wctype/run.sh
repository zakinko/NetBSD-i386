#!/bin/sh
# 引数: 作業 dir。素の libstdc++、元の file、直した file の三通りで走らせる
cd "$1" || exit 1
uname -a; cat /etc/release | head -2; c++ --version | head -1
W="-Wall -Wextra -Wno-unused-parameter"
c++ -O2 -std=c++17 t.cc -o t.sys || exit 1
echo "== system library"; ./t.sys
for v in orig fix; do
	# base は gnu++98 と gnu++11 の両方の指定を持つので、どれでも通るか見る
	for s in gnu++98 gnu++11 gnu++17; do
		c++ -O2 -std=$s $W -fno-implicit-templates -c -I. \
		    ctype_members.$v.cc -o $v.$s.o && echo "$v $s compiled"
	done
	c++ -O2 -std=c++17 -rdynamic t.cc $v.gnu++17.o -o t.$v || exit 1
	echo "== $v"; ./t.$v
done
