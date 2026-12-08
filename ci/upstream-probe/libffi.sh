#!/bin/sh
# 上流 libffi を OpenBSD で、当て物の前と後で建てて closure を確かめる。
#   前: ffi_closure_alloc が NULL を返す (W|X の mmap が ENOTSUP)
#   後: closure が呼べる。make check (dejagnu) の closures は前後、全体は後
set -u
REV=$1
P=$GITHUB_WORKSPACE/ci/upstream-probe/libffi
W=/var/tmp/ffiprobe; rm -rf "$W"; mkdir -p "$W"; cd "$W" || exit 1
echo "### uname: $(uname -srm)"
export AUTOCONF_VERSION=$(ls /usr/local/bin/autoconf-2.* | sed 's,.*autoconf-,,' | sort | tail -1)
export AUTOMAKE_VERSION=$(ls /usr/local/bin/automake-1.* | sed 's,.*automake-,,' | sort | tail -1)
echo "### autoconf $AUTOCONF_VERSION automake $AUTOMAKE_VERSION"
ftp -o f.tgz "https://github.com/libffi/libffi/archive/$REV.tar.gz" > /dev/null 2>&1 || curl -sSL -o f.tgz "https://github.com/libffi/libffi/archive/$REV.tar.gz"
ls -l f.tgz
cat > $W/cl.c <<'C'
#include <stdio.h>
#include <ffi.h>
static void h(ffi_cif *c, void *r, void **a, void *u) { *(ffi_arg *)r = *(int *)a[0] * 2; }
int main(void) {
	ffi_cif cif; ffi_type *at[1] = { &ffi_type_sint }; void *code;
	ffi_closure *cl = ffi_closure_alloc(sizeof(ffi_closure), &code);
	if (cl == NULL) { perror("ffi_closure_alloc"); return 1; }
	if (ffi_prep_cif(&cif, FFI_DEFAULT_ABI, 1, &ffi_type_sint, at) != FFI_OK ||
	    ffi_prep_closure_loc(cl, &cif, h, NULL, code) != FFI_OK) { puts("prep failed"); return 1; }
	printf("closure(21) = %d\n", ((int (*)(int))code)(21));
	return 0;
}
C
run() {
	d=$W/$1; mkdir -p "$d.x"; tar -xzf f.tgz -C "$d.x" && mv "$d.x"/* "$d" && rmdir "$d.x"; cd "$d" || return
	[ "$1" = after ] && for p in "$P"/*.patch; do patch -f -s -p1 < "$p" || echo "RESULT $1 patch-failed"; done
	{ sh autogen.sh && MAKE=gmake ./configure --prefix=$W/inst-$1; } > configure.log 2>&1 &&
		gmake -j4 > build.log 2>&1 && gmake install > install.log 2>&1
	rc=$?; echo "RESULT $1 build rc=$rc"; [ $rc -eq 0 ] || { tail -20 configure.log build.log; cd "$W"; return; }
	cc -I$W/inst-$1/include -o $W/cl-$1 $W/cl.c -L$W/inst-$1/lib -lffi -Wl,-rpath,$W/inst-$1/lib
	echo "RESULT $1 closure test: $($W/cl-$1 2>&1); rc=$?"
	gmake check RUNTESTFLAGS="closure.exp" > check-closures.log 2>&1
	echo "RESULT $1 check closures rc=$?"; grep -h '^# of\|^FAIL' $(find . -name libffi.sum) check-closures.log 2>/dev/null | sort | uniq -c | head -12
	if [ "$1" = after ]; then
		gmake check > check.log 2>&1; echo "RESULT $1 check all rc=$?"
		grep -h '^# of' $(find . -name libffi.sum) | sort | uniq -c; grep -h '^FAIL' $(find . -name libffi.sum) | head -20
	fi
	cd "$W"
}
run before; run after
