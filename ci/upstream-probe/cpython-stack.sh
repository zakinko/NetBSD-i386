#!/bin/sh
# 前と今のパッチで Python を建てて、深い再帰を起こし方ごとに数える。
set -eu
cd "$GITHUB_WORKSPACE"
uname -a
ulimit -s
export PATH=/usr/pkg/bin:$PATH

for t in old new; do
	mkdir $t
	xz -dc Python-3.15.3.tar.xz | tar -xf - -C $t --strip-components 1
	for p in patches-$t/patch-*; do
		(cd $t && patch -f -s -p0) < $p
	done
done

build()
{
	cd $1
	./configure -q --without-ensurepip OPT="-O2" LIBS=-lcrypt \
	    > ../configure-$1.log 2>&1
	make -j2 > ../make-$1.log 2>&1
	./python -VV
}
for t in old new; do
	(build $t) > build-$t.log 2>&1 &
done
wait
for t in old new; do
	echo "== build $t"
	cat build-$t.log
	test -x $t/python || { tail -40 configure-$t.log make-$t.log; exit 1; }
done

cat > deep.py <<'P'
import sys, threading
def deep():
    x = []
    for _ in range(1000000):
        x = [x]
    try:
        repr(x)
        r = "no error"
    except RecursionError:
        r = "RecursionError"
    # 百万段を一段ずつ外す
    while x:
        x = x.pop()
    print(r, flush=True)
if sys.argv[1] == "thread":
    t = threading.Thread(target=deep); t.start(); t.join()
else:
    deep()
P
cat > count.py <<'P'
# 同じ python を三通りに起こし、終わり方を数える
import collections, os, subprocess, sys
exe = sys.executable
for where in ("main", "thread"):
    for how in ("fork", "posix_spawn"):
        c = collections.Counter()
        for _ in range(30):
            r, w = os.pipe()
            argv = [exe, "deep.py", where]
            if how == "fork":
                pid = os.fork()
                if pid == 0:
                    os.dup2(w, 1)
                    os.execv(exe, argv)
            else:
                pid = os.posix_spawn(exe, argv, os.environ,
                    file_actions=[(os.POSIX_SPAWN_DUP2, w, 1)])
            os.close(w)
            out = os.read(r, 100).decode().strip()
            os.close(r)
            rc = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
            c[(rc, out)] += 1
        print(f"{where:7}{how:12}", dict(c), flush=True)
P
for t in old new; do
	echo "== run $t"
	./$t/python count.py
done
