#!/bin/sh
# linkme (dtolnay/linkme 2a63c08) を DragonFly で、直す前 (before) と
# NetBSD/DragonFly を足した後 (after) で測る。ld は base の ld.bfd・ld.gold と、
# pkg の llvm が入れば lld。二 crate (lib が宣言、bin が要素を足す) も。
set -u
W=$HOME/linkme-probe; rm -rf "$W"; mkdir -p "$W"; cd "$W" || exit 1
P=$GITHUB_WORKSPACE/ci/upstream-probe
uname -sr
pkg install -y rust git > pkg.log 2>&1; echo "RESULT pkg rust rc=$?"; tail -3 pkg.log
rustc -vV | sed 's/^/RESULT rustc: /'
ld --version | head -1 | sed 's/^/RESULT ld: /'
ld.gold --version 2>/dev/null | head -1 | sed 's/^/RESULT gold: /'
cc --version | head -1 | sed 's/^/RESULT cc: /'
pkg install -y llvm > llvm.log 2>&1; echo "RESULT pkg llvm rc=$?"; tail -2 llvm.log
LLD=$(ls /usr/local/bin/ld.lld* 2>/dev/null | head -1)
CLANG=$(ls /usr/local/bin/clang 2>/dev/null || ls /usr/local/bin/clang[0-9]* 2>/dev/null | head -1)
echo "RESULT lld=$LLD clang=$CLANG"
[ -n "$LLD" ] && $LLD --version | sed 's/^/RESULT lld: /'

git clone -q https://github.com/dtolnay/linkme.git src || exit 1
cd src && git checkout -q 2a63c08 && git log -1 --format='RESULT linkme %h %s' && cd ..

# 各 linker の RUSTFLAGS
lflags() {
	case $1 in
	bfd)  echo "" ;;
	gold) echo "-Clink-arg=-fuse-ld=gold" ;;
	lld)  echo "-Clinker=$CLANG -Clink-arg=-fuse-ld=lld" ;;
	esac
}
lks="bfd gold"; [ -n "$LLD" ] && [ -n "$CLANG" ] && lks="$lks lld"

# before
cp -R src before
(cd before && cargo test -p linkme -p linkme-impl > ../before.log 2>&1); echo "RESULT before cargo test rc=$?"
echo "RESULT before errors: $(grep -c 'not implemented for this platform' before.log)"
grep -m3 -B2 -A4 'not implemented' before.log

# after
cp -R src after
(cd after && git apply "$P/linkme-nd.diff") || { echo "RESULT after apply failed"; exit 0; }
cd after
cargo check --manifest-path tests/crate/Cargo.toml > ../check.log 2>&1; echo "RESULT after check tests/crate rc=$?"; tail -3 ../check.log
for lk in $lks; do
	for m in debug release; do
		[ $m = release ] && R=--release || R=
		rm -rf target
		RUSTFLAGS="$(lflags $lk)" cargo test $R -p linkme -p linkme-impl > ../t-$lk-$m.log 2>&1; r=$?
		echo "RESULT after test $lk $m rc=$r $(grep '^test result' ../t-$lk-$m.log | awk '{p+=$4;f+=$6;i+=$8} END{print p" passed "f" failed "i" ignored"}')"
		[ $r = 0 ] || tail -30 ../t-$lk-$m.log
		t=$(ls target/*/deps/distributed_slice-* 2>/dev/null | grep -v '\.d$' | head -1)
		[ -n "$t" ] && readelf -p .comment "$t" 2>/dev/null | grep -iE 'linker|lld|gold' | head -2 | sed "s/^/RESULT after $lk $m comment: /"
		[ -n "$t" ] && readelf -S -W "$t" | grep linkme_ | head -3 | sed "s/^/RESULT after $lk $m sect: /"
	done
done
cd ..

# 二 crate
mkdir -p two/reg/src two/app/src
cat > two/Cargo.toml <<EOT
[workspace]
members = ["reg", "app"]
resolver = "2"
EOT
cat > two/reg/Cargo.toml <<EOT
[package]
name = "reg"
version = "0.0.0"
edition = "2021"
[dependencies]
linkme = { path = "$W/after" }
EOT
cat > two/reg/src/lib.rs <<'EOT'
use linkme::distributed_slice;
#[distributed_slice]
pub static ITEMS: [(&'static str, u32)];
#[distributed_slice(ITEMS)]
static FROM_REG: (&'static str, u32) = ("from_reg", 1);
EOT
cat > two/app/Cargo.toml <<EOT
[package]
name = "app"
version = "0.0.0"
edition = "2021"
[dependencies]
linkme = { path = "$W/after" }
reg = { path = "../reg" }
EOT
cat > two/app/src/main.rs <<'EOT'
use linkme::distributed_slice;
use reg::ITEMS;
#[distributed_slice(ITEMS)]
static FROM_APP: (&'static str, u32) = ("from_app", 2);
fn main() {
    let mut v: Vec<_> = ITEMS.iter().copied().collect();
    v.sort();
    println!("{:?}", v);
    assert_eq!(v, [("from_app", 2), ("from_reg", 1)]);
}
EOT
cd two
for lk in $lks; do
	for m in debug release; do
		[ $m = release ] && R=--release || R=
		rm -rf target
		out=$(RUSTFLAGS="$(lflags $lk)" cargo run -q $R -p app 2> ../two-$lk-$m.log); r=$?
		echo "RESULT two-crate $lk $m rc=$r $out"
		[ $r = 0 ] || tail -20 ../two-$lk-$m.log
	done
done
exit 0
