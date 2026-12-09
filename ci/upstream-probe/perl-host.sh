#!/bin/sh
# 素の blead の Configure が MidnightBSD を sysv と取るのは、ホスト名が
# uname の OS 名と同じときだけかを測る。ホスト名だけを変えて二度回す。
set -u
REV=$1
W=/var/tmp/plhost; rm -rf "$W"; mkdir -p "$W"; cd "$W" || exit 1
echo "RESULT uname -a: $(uname -a)"
echo "RESULT hostname: $(hostname)"
fetch -q -o p.tgz "https://github.com/Perl/perl5/archive/$REV.tar.gz" || curl -sSL -o p.tgz "https://github.com/Perl/perl5/archive/$REV.tar.gz"
orig=$(hostname)
for h in "$orig" midnight; do
	hostname "$h"
	d=$W/h-$h; mkdir -p "$d"; tar -xzf p.tgz -C "$d" --strip-components 1; cd "$d" || exit 1
	sh Configure -des -Dusedevel -Dprefix=$W/inst < /dev/null > configure.log 2>&1
	echo "RESULT host=$h configure rc=$? hostname now: $(hostname)"
	grep -m2 -i "operating system name\|Which of these apply" configure.log | sed "s/^/RESULT host=$h: /"
	grep "^osname=\|^myuname=" config.sh 2>/dev/null | sed "s/^/RESULT host=$h config.sh: /"
	cd "$W"
done
hostname "$orig"
