#!/bin/sh
# 手元にある dist archive を、$SH_BIN だけで bootstrap し、出来た bazel で smoke test
# まで通す。dist は make-master-dist.sh が枝から作った物 (OS に依らない)。
#
# 使い方: bootstrap-dist-sh.sh <dist.zip>
#   SH_BIN       compile.sh を起動する shell と genrule の shell (既定 /bin/sh)
#   LOG_BASH     1 なら /bin/bash を記録 wrapper に差し替えて、bootstrap の間に
#                誰が bash を呼んだかを数える (root か sudo が要る)
#   NO_VIS       1 なら --check_visibility=false。master の bazel が rules_python
#                1.7.0 を visibility で弾く (bash でも同じ) のを越えるため
#   EXTRA_PATCH  dist に当てる当て物 (Alpine の musl 用など)
#   dist.zip の隣に rj_stub という file が在れば、rules_java の java_binary の
#   起動 stub を POSIX sh にする当て物 (rules_java-posix-stub.patch) を、
#   bootstrap と smoke test の両方の rules_java に差す
#   rc_stub が在れば、rules_cc の generate_system_module_map.sh (clang のとき
#   cc_configure が呼ぶ) を POSIX sh にする当て物を同じく差す
#   JAVA_HOME    必須
set -eu

DIST=$1
# 同梱の当て物と script は cd する前に絶対 path で覚える。相対のままだと
# $WORK へ移ったあとで見つからない (Alpine で rules_java の当て物が見つからず落ちた)。
CI_DIR=$(cd "$(dirname "$0")" && pwd)
SH_BIN=${SH_BIN:-/bin/sh}
LOG_BASH=${LOG_BASH:-0}
NO_VIS=${NO_VIS:-0}
EXTRA_PATCH=${EXTRA_PATCH:-}
WORK=${WORK:-$PWD/dist-sh-work}
OS=$(uname -s)
RJ_STUB=0
[ -f "$(dirname "$DIST")/rj_stub" ] && RJ_STUB=1
RC_STUB=0
[ -f "$(dirname "$DIST")/rc_stub" ] && RC_STUB=1

echo "=== JDK / OS / sh"
"${JAVA_HOME:?JAVA_HOME が要る}/bin/javac" -version
uname -srm; "$SH_BIN" -c 'echo "sh は $0"'
[ -f "$DIST" ] || { echo "$DIST が無い"; exit 1; }

rm -rf "$WORK"; mkdir -p "$WORK/dist"
( cd "$WORK/dist" && unzip -q "$DIST" )
cd "$WORK/dist"
# master のままの枝 (compile.sh が bash) は、sh 化と関係の無い直しを測るための物。
# 箱の bash で走らせる。一部だけ sh の枝は、変更が入り損ねた物なので落とす。
if head -1 compile.sh | grep -q bash; then
	SH_BIN=$(command -v bash) || { echo "compile.sh は bash だが、箱に bash が無い"; exit 1; }
	LOG_BASH=0
	echo "compile.sh が bash の枝: $SH_BIN で走らせる (sh 化の試験ではない)"
else
for f in compile.sh scripts/bootstrap/compile.sh scripts/bootstrap/buildenv.sh scripts/bootstrap/bootstrap.sh; do
	head -1 "$f" | grep -q '^#!/bin/sh$' || { echo "$f の shebang が #!/bin/sh でない (dist に枝の変更が入っていない)"; exit 1; }
done
fi
if [ -n "$EXTRA_PATCH" ]; then
	echo "=== 当て物を当てる ($EXTRA_PATCH)"
	patch -p1 -f -i "$EXTRA_PATCH" </dev/null
fi
# dist の隣に stage1-classes.tar が在れば、Stage 1 の javac を飛ばしてその
# class を使う。aarch64 の箱は KVM の無い runner で TCG で走り、javac だけで
# job の上限 (355 分) を越えた (run 50855183052 の openbsd-arm64)。class は
# CPU に依らないので、x86_64 の Linux の job (stage1-classes.sh) で作る。
if [ -f "$(dirname "$DIST")/stage1-classes.tar" ]; then
	echo "=== Stage 1: 他所で作った Java の class を使う"
	mkdir -p "$WORK/stage1-classes"
	tar -C "$WORK/stage1-classes" -xf "$(dirname "$DIST")/stage1-classes.tar"
	patch -p1 -f -i "$CI_DIR/stage1-classes.patch" </dev/null
	STAGE1_CLASSES=$WORK/stage1-classes; export STAGE1_CLASSES
	echo "class: $(find "$STAGE1_CLASSES" -name '*.class' | wc -l) 個"
fi
# musl の箱 (Alpine, Void musl, Chimera) は unix_jni.h の stat64 で翻訳できない。
# 当て物 (= bazelbuild/bazel へ出す物と同じ) を、ld-musl の有無で自動で当てる。
if [ "$OS" = Linux ] && ls /lib/ld-musl-* >/dev/null 2>&1; then
	if [ "${NO_MUSL_PATCH:-0}" = 1 ]; then
		# 当て物を外して、上流へ出す本文が引用している error を実際に出す。
		# 引用の出所が「昔どこかで見た」では根拠にならない。当て物が入った
		# 木でしか測っていないと、当て物が効いているのか、そもそも問題が
		# 起きないのかも区別できない
		echo "=== musl: NO_MUSL_PATCH=1 なので当て物を当てない (error を出すため)"
	else
		echo "=== musl: unix_jni.h の当て物を当てる"
		patch -p1 -f -i "$CI_DIR/musl-stat-master.patch" </dev/null
	fi
fi

# BSD では rules_python が配る CPython が無く、MODULE.bazel の pip.parse が
# 評価の時点で interpreter を要って module extension ごと落ちる
# (hub_builder.bzl の Traceback)。pip の塊を使うのは bazel_nojdk の graph の
# 外だけなので、踏み台を建てる間は落とす。zakinko/bazel の
# probe/plain-upstream の ci/master-bootstrap.sh と同じ手当て。
case "$OS" in
FreeBSD|GhostBSD|HardenedBSD|MidnightBSD|OpenBSD|NetBSD|DragonFly)
	echo "=== pip の塊を落とす (BSD)"
	python3 "$CI_DIR/drop_pip_dev_deps.py" .
	if grep -rq bazel_pip_dev_deps MODULE.bazel third_party/py 2>/dev/null; then
		echo "pip の塊が残っている"; exit 1
	fi
	# master が固定する protobuf 36 は、_POSIX_C_SOURCE を define するせいで
	# BSD の libc++ の <locale> が isascii を見失って翻訳できない
	# (protocolbuffers/protobuf#29694 で直しを出してある)。bazel は protobuf に
	# 自前の当て物 (third_party/protobuf.patch) を差しているので、その末尾に
	# 同じ 6 行を足す。sh 化とは無関係で、bash で建てても同じ所で落ちる。
	echo "=== protobuf #29694 を third_party/protobuf.patch に足す (BSD)"
	cat "$CI_DIR/protobuf-29694.patch" >> third_party/protobuf.patch ;;
esac

# 32bit x86 も同じ。rules_python は linux の 32bit x86 向けの CPython を配って
# いないので、pip.parse が評価の時点で interpreter を見つけられずに落ちる。
# run 36148686126 の "Expected to find python_3_11_host among registered
# versions:" の後ろが空で、一つも登録されていないことが出ている。
if [ "${I386:-0}" = 1 ]; then
	echo "=== pip の塊を落とす (i386)"
	python3 "$CI_DIR/drop_pip_dev_deps.py" .
	if grep -rq bazel_pip_dev_deps MODULE.bazel third_party/py 2>/dev/null; then
		echo "pip の塊が残っている"; exit 1
	fi
fi

# NetBSD と DragonFly は master が host として未対応 (#31290 が open)。#31290 の
# diff を 2026-10-28 の master に載せ直した物 (#31069 の diff のままでは、
# master が Windows の link option を書き換え、netty の genrule を消し、
# OpenBSD 8.0 の getexecpath の腕を足したので当たらなくなった。run 40721009100)。
# 2026-11-14 に、上流が package-bazel.sh と package_bazel_on_host_platform の
# genrule を消した (6524399f1d) ので、その genrule に netbsd の腕を足す hunk を外して
# master に載せ直した。外さないと src/BUILD で当たらない (run 43606895131)。
# その diff を dist に当て (build_unix_jni.sh の腕は sh 形に写した物、unix_jni.h は
# musl の当て物が代わり)、platforms / rules_java / zstd-jni / rules_go に
# NetBSD の当て物を single_version_override で差す。pkgsrc の bazel9 が
# 9.2.0 に対してしている物と同じ束。
case "$OS" in
NetBSD|DragonFly)
	NB=$CI_DIR/netbsd
	# 枝が #31290 を持っていれば、PR の中身そのものを測りたいので当て物を省く
	if grep -q '"//src/conditions:netbsd"' src/BUILD; then
		[ "$OS" = NetBSD ] || { echo "枝が #31290 を持つときの DragonFly の当て物は無い"; exit 1; }
		echo "=== NetBSD: 枝が #31290 を持っているので、module の当て物だけ差す"
	else
	echo "=== NetBSD/DragonFly: bazel #31290 と module の当て物を差す"
	patch -p1 -f -i "$NB/bazel-31290-netbsd.patch" </dev/null
	# build_unix_jni.sh は、sh 化した枝と master のままの枝で書き方が違う
	# (set -- "$@" と FLAGS+=( ))。master のままの枝には .bash の方を当てる。
	BJ=
	head -1 scripts/bootstrap/build_unix_jni.sh | grep -q bash && BJ=.bash
	patch -p1 -f -i "$NB/build_unix_jni-netbsd$BJ.patch" </dev/null
	patch -p1 -f -i "$NB/build_unix_jni-dragonfly$BJ.patch" </dev/null
	patch -p1 -f -i "$CI_DIR/musl-stat-master.patch" </dev/null
	# DragonFly は master にも #31290 にも入っていないので、NetBSD の分の上に
	# 同じ形で足す (src/conditions から unix_jni_bsd.cc まで)
	if [ "$OS" = DragonFly ]; then
		patch -p1 -f -i "$NB/bazel-dragonfly.patch" </dev/null
	fi
	fi
	# NetBSD の patch(1) は "new file mode 100755" を見ないので、当て物が作った
	# script に実行の印が付かず、sh_binary が「実行できない」と言って落ちる
	# (run 35749586358)。付け直す
	chmod +x src/md5_netbsd.sh
	RJ=$(grep -o 'name = "rules_java", version = "[^"]*"' MODULE.bazel | sed 's/.*version = "//; s/"//')
	RG=$(grep -o 'name = "rules_go", version = "[^"]*"' MODULE.bazel | sed 's/.*version = "//; s/"//')
	[ -f "$CI_DIR/rules_java-$RJ-local.patch" ] || { echo "rules_java $RJ 向けの当て物が無い"; exit 1; }
	mkdir -p toolchain_local
	cp "$NB/platforms-pr142-pr143.patch" "$NB/zstd_jni-netbsd.patch" \
		"$NB/zstd_jni-module.patch" "$NB/rules_go-pr4711.patch" toolchain_local/
	cp "$CI_DIR/rules_java-$RJ-local.patch" toolchain_local/rules_java-local.patch
	cp "$NB/abseil-dragonfly.patch" "$NB/c-ares-dragonfly.patch" \
		"$NB/grpc-dragonfly.patch" toolchain_local/
	cp "$NB/rules_java-dragonfly.patch" toolchain_local/
	printf 'exports_files(glob(["*.patch"]))\n' > toolchain_local/BUILD
	# c-ares は dist の MODULE.bazel が既に single_version_override で版を
	# 決めている。二つ目を足すと "multiple overrides for dep c-ares" になる
	# (run 35774683548) ので、在る方へ patches を差し込む
	awk '
		/module_name = "grpc"/ { ingrpc = 1 }
		# master の grpc の patches は複数行の並び (2026-10 に三本と注記に
		# 増えた)。並びを書き換えると残りが余って構文エラーになる
		# (run 40742778030) ので、bazel 自身の当て物の後ろ、閉じ括弧の
		# 直前に一行差すだけにする
		ingrpc && /patches = \[/ { inlist = 1 }
		inlist && /^    \],/ {
			print "        \"//toolchain_local:grpc-dragonfly.patch\","
			inlist = 0; ingrpc = 0
		}
		# 2026-11 に abseil-cpp も master の override になった。grpc と同じ形
		/module_name = "abseil-cpp"/ { inab = 1 }
		inab && /patches = \[/ { inablist = 1 }
		inablist && /^    \],/ {
			print "        \"//toolchain_local:abseil-dragonfly.patch\","
			inablist = 0; inab = 0
		}
		/module_name = "c-ares"/ { inca = 1 }
		inca && /^\)/ {
			print "    patch_strip = 1,"
			print "    patches = [\"//toolchain_local:c-ares-dragonfly.patch\"],"
			inca = 0
		}
		{ print }
	' MODULE.bazel > MODULE.bazel.new && mv MODULE.bazel.new MODULE.bazel
	# c-ares は 2026-11 に override から外れ、abseil-cpp は逆に入った。
	# 差し込めなかった方は自分で override を足す
	for m in c-ares abseil-cpp; do
		case "$m" in c-ares) pp=c-ares-dragonfly.patch ;; *) pp=abseil-dragonfly.patch ;; esac
		grep -q "$pp" MODULE.bazel && continue
		printf '\nsingle_version_override(\n    module_name = "%s",\n    patch_strip = 1,\n    patches = ["//toolchain_local:%s"],\n)\n' "$m" "$pp" >> MODULE.bazel
	done
	for want in c-ares-dragonfly.patch grpc-dragonfly.patch abseil-dragonfly.patch; do
		grep -q "$want" MODULE.bazel || { echo "override に $want を差せなかった"; exit 1; }
	done
	# DragonFly の triple を挙げた枝は、dist を作る段で platforms に同じ
	# 当て物を差してある (make-master-dist.sh)。二つ目の override は足さない
	grep -q 'module_name = "platforms"' MODULE.bazel ||
		printf '\n# NetBSD is not among the platforms these modules know about (CI only).\nsingle_version_override(\n    module_name = "platforms",\n    patch_strip = 1,\n    patches = ["//toolchain_local:platforms-pr142-pr143.patch"],\n)\n' >> MODULE.bazel
	cat >> MODULE.bazel <<MOD
single_version_override(
    module_name = "rules_java",
    version = "$RJ",
    patch_strip = 1,
    patches = [
        "//toolchain_local:rules_java-local.patch",
        "//toolchain_local:rules_java-dragonfly.patch",
    ],
)
single_version_override(
    module_name = "zstd-jni",
    patch_strip = 1,
    patches = [
        "//toolchain_local:zstd_jni-module.patch",
        "//toolchain_local:zstd_jni-netbsd.patch",
    ],
)
single_version_override(
    module_name = "rules_go",
    version = "$RG",
    patch_strip = 1,
    patches = ["//toolchain_local:rules_go-pr4711.patch"],
)
go_sdk = use_extension("@rules_go//go:extensions.bzl", "go_sdk")
go_sdk.host(name = "go_default_sdk")
MOD
	# smoke test は dist の外の workspace なので、そこでは rules_java の当て物だけを
	# 差す (下の RJ_PATCH の道)。host の go は GOROOT で教える
	EXTRA_BAZEL_ARGS="${EXTRA_BAZEL_ARGS:-} --repo_env=GOROOT=$(go env GOROOT 2>/dev/null || echo /usr/pkg/go126)"
	;;
esac

# 2026-11-20 から bootstrap に Rust が要る。OpenBSD / NetBSD / DragonFly は
# rules_rust の拡張子の表に無い (run 45531987032 の OpenBSD) か、rules_rs が呼ぶ
# bazel_lib の repo_utils が "unrecognized os" で断る (NetBSD と DragonFly)。
case "$OS" in
OpenBSD|NetBSD|DragonFly)
	if grep -q '@rules_rs//rs:rules_rust.bzl' MODULE.bazel; then
		echo "=== rules_rust と bazel_lib に BSD の当て物を差す"
		grep -q 'module_name = "bazel_lib"' MODULE.bazel && { echo "bazel_lib の override が既に在る"; exit 1; }
		mkdir -p toolchain_local
		[ -f toolchain_local/BUILD ] || printf 'exports_files(glob(["*.patch"]))\n' > toolchain_local/BUILD
		cp "$CI_DIR/bazel_lib-bsd.patch" "$CI_DIR/rules_rust-bsd.patch" "$CI_DIR/rules_rust-dragonfly.patch" toolchain_local/
		RR='"//toolchain_local:rules_rust-bsd.patch"'
		# @platforms//os:dragonfly は platforms #143 (上で差している) が足す
		[ "$OS" = DragonFly ] && ! grep -q 'rules_rust-dragonfly.patch' MODULE.bazel &&
			RR="$RR, \"//toolchain_local:rules_rust-dragonfly.patch\""
		# bazel_lib 3.9.0 は NetBSD / OpenBSD / DragonFly を自分で知っている
		# (repo_utils.bzl)。それより前の版にだけ当て物を差す。3.9.0 に差すと
		# 当たらずに落ちる (run 50949530476、#33492 を載せた枝)
		BL=$(grep -o 'name = "bazel_lib", version = "[^"]*"' MODULE.bazel | sed 's/.*version = "//; s/"//')
		case "$BL" in
		[0-2].*|3.[0-8].*)
			printf '\nsingle_version_override(\n    module_name = "bazel_lib",\n    patch_strip = 1,\n    patches = ["//toolchain_local:bazel_lib-bsd.patch"],\n)\n' >> MODULE.bazel ;;
		*)	echo "bazel_lib $BL は BSD を知っているので当て物を差さない" ;;
		esac
		printf '\nrules_rust.patch(\n    patches = [%s],\n    strip = 1,\n)\n' "$RR" >> MODULE.bazel
	fi ;;
esac

# MidnightBSD は __FreeBSD__ も定義する FreeBSD 派生で、JDK は FreeBSD 向けの
# build (include/freebsd)。uname -s だけが違うので、綴りを知る箇所を一つずつ
# 教えて、次にどこで止まるかを見る。
case "$OS" in
MidnightBSD)
	echo "=== MidnightBSD: build_unix_jni.sh に腕を足す"
	# master のままの枝 (bash) は FLAGS+=( ) の書き方なので .bash の方を当てる
	BJ=
	head -1 scripts/bootstrap/build_unix_jni.sh | grep -q bash && BJ=.bash
	patch -p1 -f -i "$CI_DIR/midnightbsd/build_unix_jni-midnightbsd$BJ.patch" </dev/null
	# os.name が "MidnightBSD" なので OS.java が UNKNOWN に落ち、Linux の
	# source と constraint が選ばれて unix_jni_linux.cc が sys/xattr.h を
	# 探して落ちる (run 35736537908)。FreeBSD 派生なので FreeBSD と答えさせる
	patch -p1 -f -i "$CI_DIR/midnightbsd/os-midnightbsd.patch" </dev/null
	# rules_cc の cc_configure は os.name "midnightbsd" を BSD と知らず、gcc を
	# 探して "Cannot find gcc or CC" で落ちる (run 35692632379)。MidnightBSD の
	# C driver は cc (clang) で gcc は無い。CC で教える (rules_cc #862 の BSD の
	# 判定に midnightbsd は無い)。
	EXTRA_BAZEL_ARGS="${EXTRA_BAZEL_ARGS:-} --repo_env=CC=cc"
	# clang は module map を持つので cc_configure が layering_check を立て、
	# grpc がその検査に通らない (wait_for_single_owner.h が absl を export して
	# いないと言って落ちる、run 35741255342)。macOS で既にしているのと同じく、
	# 踏み台を建てる間だけ切る
	EXTRA_BAZEL_ARGS="$EXTRA_BAZEL_ARGS --features=-layering_check"
	# MidnightBSD 4.0 の /usr/bin/ar は elftoolchain の ar で、bazel が渡す
	# @params を "invalid option -- @" と断る (run 51015757814)。FreeBSD は
	# llvm-ar なので通る。@file を一行一引数に開いてから呼ぶ包みを AR にする
	mkdir -p "$HOME/bin"
	cat > "$HOME/bin/ar-params" <<'AR'
#!/bin/sh
for a; do
	shift
	case "$a" in
	@*)	while IFS= read -r l || [ -n "$l" ]; do
			case "$l" in \'*\') l=${l#\'}; l=${l%\'} ;; esac
			set -- "$@" "$l"
		done < "${a#@}" ;;
	*)	set -- "$@" "$a" ;;
	esac
done
exec /usr/bin/ar "$@"
AR
	chmod +x "$HOME/bin/ar-params"
	export AR="$HOME/bin/ar-params"
	EXTRA_BAZEL_ARGS="$EXTRA_BAZEL_ARGS --repo_env=AR=$AR"
	# rules_cc の既定は -lstdc++ で、rustc はそれを -Bstatic の後ろに置く。
	# MidnightBSD の base には繋がる libstdc++ が無く "unable to find library
	# -lstdc++" で落ちる (run 51022929358)。base の C++ は libc++ なので教える
	ls -l /usr/lib/lib*c++* /usr/lib/libcxxrt* 2>/dev/null || :
	export BAZEL_LINKLIBS=-lc++:-lm
	EXTRA_BAZEL_ARGS="$EXTRA_BAZEL_ARGS --repo_env=BAZEL_LINKLIBS=$BAZEL_LINKLIBS"
	# host platform の os 制約は platforms の extension が os.name から決める。
	# "midnightbsd" はどれにも当たらず制約無しになり、select が全部 linux の
	# 既定へ落ちる (run 35745771678)。freebsd と答えさせる
	mkdir -p toolchain_local
	cp "$CI_DIR/midnightbsd/platforms-midnightbsd.patch" toolchain_local/
	printf 'exports_files(glob(["*.patch"]))\n' > toolchain_local/BUILD
	# dist が platforms の override を既に持つ (DragonFly の triple を挙げた
	# 枝) なら、その並びの後ろに差す。二つ目は "multiple overrides" で落ちる。
	# 素の当て物は #142/#143 の後では文脈が合わないので、その上に当てる方を使う
	if grep -q 'module_name = "platforms"' MODULE.bazel; then
		cp "$CI_DIR/midnightbsd/platforms-midnightbsd-after-pr142.patch" toolchain_local/
		awk '
			/module_name = "platforms"/ { inpl = 1 }
			inpl && /patches = \[/ {
				sub(/\]/, ", \"//toolchain_local:platforms-midnightbsd-after-pr142.patch\"]")
				inpl = 0
			}
			{ print }
		' MODULE.bazel > MODULE.bazel.new && mv MODULE.bazel.new MODULE.bazel
		grep -q 'platforms-midnightbsd-after-pr142.patch' MODULE.bazel || { echo "platforms の override に差せなかった"; exit 1; }
	else
	cat >> MODULE.bazel <<MOD

# MidnightBSD is a FreeBSD derivative the host detection does not know (CI only).
single_version_override(
    module_name = "platforms",
    patch_strip = 1,
    patches = ["//toolchain_local:platforms-midnightbsd.patch"],
)
MOD
	fi
	# 次の壁は rules_go (run 35676218786)。JVM の os.name "midnightbsd" を
	# そのまま GOOS にするが、Go に MidnightBSD の port は無く、mports の go は
	# FreeBSD の build。rules_go に midnightbsd → freebsd の一行を差す。
	RG=$(grep -o 'name = "rules_go", version = "[^"]*"' MODULE.bazel | sed 's/.*version = "//; s/"//')
	mkdir -p toolchain_local
	cp "$CI_DIR/midnightbsd/rules_go-midnightbsd.patch" toolchain_local/
	printf 'exports_files(glob(["*.patch"]))\n' > toolchain_local/BUILD
	cat >> MODULE.bazel <<MOD

# MidnightBSD is not a GOOS; use the freebsd SDK (CI only).
single_version_override(
    module_name = "rules_go",
    version = "$RG",
    patch_strip = 1,
    patches = ["//toolchain_local:rules_go-midnightbsd.patch"],
)
MOD
	# bazel_lib の repo_utils も os.name "midnightbsd" を知らず "unrecognized os"
	# で落ちる (run 50956814023)。FreeBSD と答えさせる
	if grep -q 'name = "bazel_lib"' MODULE.bazel; then
		cp "$CI_DIR/midnightbsd/bazel_lib-midnightbsd.patch" toolchain_local/
		cat >> MODULE.bazel <<MOD

# MidnightBSD is a FreeBSD derivative bazel_lib does not know (CI only).
single_version_override(
    module_name = "bazel_lib",
    patch_strip = 1,
    patches = ["//toolchain_local:bazel_lib-midnightbsd.patch"],
)
MOD
	fi
	;;
esac

# 32bit x86。rules_go の detect_host_platform が JRE の os.arch を GOARCH へ
# 翻訳する表に i386 の腕が無く、//go/toolchain:i386 という在りもしない label が
# 組み立てられて解析が止まる (run 36022221000)。GOARCH の綴り 386 自体は
# go/private/platforms.bzl に在るので、翻訳を一つ足すだけ。
# i686 -> 386 の腕は昔は在り、uname から ctx.os.arch へ移す refactor
# (rules_go cf20167d, #3282) で落ちている。
if [ "${I386:-0}" = 1 ]; then
	# singlejar の mmap 実装は 2016 年の最初の checkin から 64bit 限定を
	# #error で宣言している (run 36157607631)。消えた物ではなく設計上の制限
	# なので上流の話とは別。どこまで行くかを見るためだけに外す (CI 限定)。
	# 32bit では 4GB を超える jar を map できないが、bootstrap の jar は届かない。
	f=src/tools/singlejar/mapped_file_posix.inc
	n0=$(grep -c '__SIZEOF_POINTER__ == 8)' "$f" || true)
	sed 's/__SIZEOF_POINTER__ == 8)/(__SIZEOF_POINTER__ == 8 || __SIZEOF_POINTER__ == 4))/' "$f" > "$f.new" && mv "$f.new" "$f"
	n1=$(grep -c '__SIZEOF_POINTER__ == 4' "$f" || true)
	echo "=== i386: singlejar の 64bit guard を緩める (前 $n0 箇所 -> 後 $n1 箇所)"
	[ "$n0" = 1 ] && [ "$n1" = 1 ] || { echo "singlejar の guard が想定と違う"; exit 1; }
	echo "=== i386: rules_go に GOARCH の翻訳を足す"
	RG=$(grep -o 'name = "rules_go", version = "[^"]*"' MODULE.bazel | sed 's/.*version = "//; s/"//')
	mkdir -p toolchain_local
	cp "$CI_DIR/i386/rules_go-386.patch" toolchain_local/
	printf 'exports_files(glob(["*.patch"]))\n' > toolchain_local/BUILD
	cat >> MODULE.bazel <<MOD

# rules_go does not translate a 32-bit x86 os.arch into the GOARCH 386 (CI only).
single_version_override(
    module_name = "rules_go",
    version = "$RG",
    patch_strip = 1,
    patches = ["//toolchain_local:rules_go-386.patch"],
)
MOD
fi

# bootstrap の間の bash は、rules_java が作る java_binary の起動 stub
# (#!/usr/bin/env bash) が package_zipper と adjust_sfx を走らせる所だけに
# 残っていた (run 40653146511 の Alpine で 2 回、Chimera で 3 回)。それを
# POSIX sh にした当て物を差す。NetBSD と DragonFly は上で rules_java の
# override を足しているので、その patches に入れる
if [ "$RJ_STUB" = 1 ]; then
	echo "=== rules_java の起動 stub を POSIX sh にする当て物を差す"
	mkdir -p toolchain_local
	cp "$CI_DIR/rules_java-posix-stub.patch" toolchain_local/
	[ -f toolchain_local/BUILD ] || printf 'exports_files(glob(["*.patch"]))\n' > toolchain_local/BUILD
	if grep -q 'module_name = "rules_java"' MODULE.bazel; then
		awk '
			{ print }
			/"\/\/toolchain_local:rules_java-local.patch",/ {
				print "        \"//toolchain_local:rules_java-posix-stub.patch\","
			}
		' MODULE.bazel > MODULE.bazel.new && mv MODULE.bazel.new MODULE.bazel
		grep -q rules_java-posix-stub.patch MODULE.bazel \
			|| { echo "rules_java の override に stub の当て物を差せなかった"; exit 1; }
	else
		RJ=$(grep -o 'name = "rules_java", version = "[^"]*"' MODULE.bazel | sed 's/.*version = "//; s/"//')
		cat >> MODULE.bazel <<MOD

# The java_binary launcher stub as POSIX sh (CI only).
single_version_override(
    module_name = "rules_java",
    version = "$RJ",
    patch_strip = 1,
    patches = ["//toolchain_local:rules_java-posix-stub.patch"],
)
MOD
	fi
fi

# rules_cc の cc_configure は compiler が clang のとき module map を作るのに
# generate_system_module_map.sh (#!/usr/bin/env bash) を呼ぶ。bash の無い
# Chimera はここで exit 127 になった (run 40690262896)
if [ "$RC_STUB" = 1 ]; then
	echo "=== rules_cc の module map の script を POSIX sh にする当て物を差す"
	grep -q 'module_name = "rules_cc"' MODULE.bazel \
		&& { echo "rules_cc の override が既に在る。差し方を足すこと"; exit 1; }
	mkdir -p toolchain_local
	cp "$CI_DIR/rules_cc-posix-module-map.patch" toolchain_local/
	[ -f toolchain_local/BUILD ] || printf 'exports_files(glob(["*.patch"]))\n' > toolchain_local/BUILD
	RC=$(grep -o 'name = "rules_cc", version = "[^"]*"' MODULE.bazel | sed 's/.*version = "//; s/"//')
	cat >> MODULE.bazel <<MOD

# The module map script of cc_configure as POSIX sh (CI only).
single_version_override(
    module_name = "rules_cc",
    version = "$RC",
    patch_strip = 1,
    patches = ["//toolchain_local:rules_cc-posix-module-map.patch"],
)
MOD
fi

if grep -q '"x86_64-unknown-dragonfly"' MODULE.bazel && ! grep -q 'rules_rs-dragonfly.patch' MODULE.bazel; then
	# rules_rs の triple の一覧に DragonFly が無く、DragonFly では crate が全部
	# incompatible になって protobuf の Rust の toolchain が
	# ProtoLangToolchainInfo を持たない (run 50956814023)。crate の triple に
	# DragonFly を挙げた枝では、どの host でも rules_rs がその triple を知って
	# いる必要がある。bazel が既に rules_rs に override を持つので、その
	# patches に差し込む
	mkdir -p toolchain_local
	[ -f toolchain_local/BUILD ] || printf 'exports_files(glob(["*.patch"]))\n' > toolchain_local/BUILD
	cp "$CI_DIR/rules_rs-dragonfly.patch" toolchain_local/
	awk '
		/module_name = "rules_rs"/ { inrr = 1 }
		inrr && /patches = \[/ {
			print
			print "        \"//toolchain_local:rules_rs-dragonfly.patch\","
			inrr = 0
			next
		}
		{ print }
	' MODULE.bazel > MODULE.bazel.new && mv MODULE.bazel.new MODULE.bazel
	grep -q 'rules_rs-dragonfly.patch' MODULE.bazel || { echo "rules_rs の override に差せなかった"; exit 1; }
fi

# toml2json (rules_rs の crate extension が使う) の release は amd64 の FreeBSD と
# OpenBSD の binary しか持たず、aarch64 の BSD と NetBSD / DragonFly では
# "No toml2json binary for host constraints" で落ちる (run 50929028674)。
# 足す変更は hermeticbuild/toml2json へ出すが、release が出るまでは source
# から建てて PATH に置き、defs.bzl にそれを拾わせる
case "$OS-$(uname -m)" in
FreeBSD-amd64|OpenBSD-amd64|GhostBSD-amd64|HardenedBSD-amd64|MidnightBSD-amd64|Linux-*|Darwin-*|MINGW*|MSYS*|CYGWIN*) ;;
*)
	if grep -q 'toml2json' MODULE.bazel.lock 2>/dev/null; then
		T2J=$(grep -o 'modules/toml2json/[0-9.]*/source.json' MODULE.bazel.lock | head -1 | cut -d/ -f3)
		echo "=== toml2json $T2J を source から建てる ($OS $(uname -m))"
		T2J_URL="https://github.com/hermeticbuild/toml2json/archive/refs/tags/v$T2J.tar.gz"
		T2J_DIR=$WORK/toml2json
		mkdir -p "$T2J_DIR/bin"
		if command -v curl >/dev/null 2>&1; then curl -fsSL -o "$T2J_DIR/src.tgz" "$T2J_URL"
		elif command -v fetch >/dev/null 2>&1; then fetch -q -o "$T2J_DIR/src.tgz" "$T2J_URL"
		else ftp -o "$T2J_DIR/src.tgz" "$T2J_URL"; fi
		tar -C "$T2J_DIR" -xzf "$T2J_DIR/src.tgz"
		( cd "$T2J_DIR/toml2json-$T2J" && cargo build --release --locked )
		cp "$T2J_DIR/toml2json-$T2J/target/release/toml2json" "$T2J_DIR/bin/"
		printf 'a = 1\n' > "$T2J_DIR/smoke.toml"
		[ "$("$T2J_DIR/bin/toml2json" "$T2J_DIR/smoke.toml")" = '{"a":1}' ] \
			|| { echo "建てた toml2json が答えない"; exit 1; }
		PATH=$T2J_DIR/bin:$PATH; export PATH
		mkdir -p toolchain_local
		[ -f toolchain_local/BUILD ] || printf 'exports_files(glob(["*.patch"]))\n' > toolchain_local/BUILD
		cp "$CI_DIR/toml2json-local-binary.patch" toolchain_local/
		grep -q 'module_name = "toml2json"' MODULE.bazel && { echo "toml2json の override が既に在る"; exit 1; }
		printf '\nsingle_version_override(\n    module_name = "toml2json",\n    patch_strip = 1,\n    patches = ["//toolchain_local:toml2json-local-binary.patch"],\n)\n' >> MODULE.bazel
	fi ;;
esac

# OS ごとの手当て。どれも sh 化とは無関係で、素の dist を bash で建てるときにも要る物。
EXTRA_BAZEL_ARGS="${EXTRA_BAZEL_ARGS:-} --shell_executable=$SH_BIN"
case "$OS" in
Darwin)
	# clang の module map で grpc が layering_check に落ちる
	EXTRA_BAZEL_ARGS="$EXTRA_BAZEL_ARGS --features=-layering_check" ;;
FreeBSD|GhostBSD|HardenedBSD|MidnightBSD|OpenBSD|NetBSD|DragonFly)
	# libm は別 library。FreeBSD の devel/bazel9 も同じ
	EXTRA_BAZEL_ARGS="$EXTRA_BAZEL_ARGS --host_linkopt=-lm --linkopt=-lm"
	ulimit -n unlimited 2>/dev/null || ulimit -n 4096 2>/dev/null || true
	ulimit -d unlimited 2>/dev/null || true ;;
esac
case "$OS" in
MINGW*|MSYS*|CYGWIN*)
	# exec 構成の genrule (fastutil の zip) に client の PATH を届ける。
	# 9.3.0 の Windows の job と同じ。
	EXTRA_BAZEL_ARGS="$EXTRA_BAZEL_ARGS --host_action_env=PATH"
	# ARM64 の Windows では build_windows_jni.sh が amd64 の cl を呼んで、出来た
	# DLL を ARM64 の JVM が拒む (run 35692632379)。machine の native tools を選ぶ。
	#
	# 見る変数を一つに絞ると、外れたときに黙って飛ばされる。実際 run
	# 35730047335 では当て物が当たらず、当て物を入れる前と同じ
	# "Can't load AMD 64-bit .dll on a ARM 64-bit platform" が出ていた。
	# 何を見て何と読めたのかを log に出し、当てたかどうかも言う
	echo "=== Windows の arch 判定"
	echo "  PROCESSOR_ARCHITECTURE=${PROCESSOR_ARCHITECTURE:-(無し)}"
	echo "  PROCESSOR_ARCHITEW6432=${PROCESSOR_ARCHITEW6432:-(無し)}"
	echo "  uname -m: $(uname -m)  uname -s: $(uname -s)"
	WIN_ARM=0
	case "${PROCESSOR_ARCHITECTURE:-}${PROCESSOR_ARCHITEW6432:-}$(uname -m)$(uname -s)" in
	*ARM64*|*aarch64*|*arm64*) WIN_ARM=1 ;;
	esac
	if [ "$WIN_ARM" = 1 ]; then
		echo "  → ARM64 と判定。build_windows_jni.sh に当て物を当てる"
		patch -p1 -f -i "$CI_DIR/build_windows_jni-arm64.patch" </dev/null
		grep -q 'PROCESSOR_ARCHITECTURE' scripts/bootstrap/build_windows_jni.sh \
			|| { echo "当て物が効いていない"; exit 1; }
		# grpc 1.76.0 は PYTHON_VERSIONS (3.9〜3.13) の全部に pip.parse を掛け、
		# rules_python 1.9.2 は 3.9 と 3.10 の CPython を aarch64-pc-windows-msvc
		# 向けに配っていない。host で動く interpreter の無い版の pip.parse が
		# 一つでもあると pip 拡張ごと落ちる (run 36182622780:
		# "Unable to find interpreter for pip hub 'grpc_python_dependencies' for
		# python_version=3.9"、登録されていたのは 3.11 / 3.12 / 3.13)。
		# bazel の pip の塊を落とすと build graph から pip 拡張への参照が消え、
		# 拡張そのものが評価されない。BSD と同じ手当て。
		if [ "${RP_SKIP_HOSTLESS:-0}" = 1 ]; then
		# 上流へ出す rules_python の直し (host で動く interpreter の無い版の
		# pip.parse を飛ばす) を 1.9.2 に写した物を当てる。pip の塊は落とさない。
		# これで通ることが、直しの効き目の測定になる。
		RP=$(grep -o 'name = "rules_python", version = "[^"]*"' MODULE.bazel | sed 's/.*version = "//; s/"//')
		[ -f "$CI_DIR/rules_python-$RP-skip-hostless.patch" ] || { echo "rules_python $RP 向けの skip-hostless の当て物が無い"; exit 1; }
		if grep -q 'module_name = "rules_python"' MODULE.bazel; then
			echo "rules_python の override が既に在る (一つの module に一つしか置けない)"; exit 1
		fi
		mkdir -p toolchain_local
		cp "$CI_DIR/rules_python-$RP-skip-hostless.patch" toolchain_local/
		[ -f toolchain_local/BUILD ] || printf 'exports_files(glob(["*.patch"]))\n' > toolchain_local/BUILD
		cat >> MODULE.bazel <<MOD

# rules_python: skip a pip.parse version with no interpreter for this host (CI only).
single_version_override(
    module_name = "rules_python",
    version = "$RP",
    patch_strip = 1,
    patches = ["//toolchain_local:rules_python-$RP-skip-hostless.patch"],
)
MOD
		echo "  → ARM64: rules_python $RP に skip-hostless を当てる (pip の塊は落とさない)"
		else
		echo "  → ARM64: pip の塊を落とす"
		PY=
		for c in python3 python py; do
			"$c" --version >/dev/null 2>&1 && { PY=$c; break; }
		done
		[ -n "$PY" ] || { echo "python が見つからない"; exit 1; }
		# Windows の python は標準出力が cp1252 で、script の日本語の印字で
		# UnicodeEncodeError になる (run 36227639573)。file の読み書きは script が
		# encoding="utf-8" を名指ししているので、効かせたいのは印字だけ。
		PYTHONUTF8=1 "$PY" "$CI_DIR/drop_pip_dev_deps.py" .
		if grep -rq bazel_pip_dev_deps MODULE.bazel third_party/py 2>/dev/null; then
			echo "pip の塊が残っている"; exit 1
		fi
		fi
	else
		echo "  → ARM64 ではないと判定。当て物は当てない"
	fi ;;
esac
# Chimera は clang だけで gcc を持たない。rules_cc の cc_configure は gcc を
# 探して落ちる (run 35741255342)。CC で教える
# ID は引用符付きのこともある (ID="chimera") ので grep ではなく読んだ値で見る
if [ "$OS" = Linux ] && [ -f /etc/os-release ]; then
	DISTRO_ID=$(. /etc/os-release 2>/dev/null; echo "${ID:-}")
	if [ "$DISTRO_ID" = chimera ]; then
		EXTRA_BAZEL_ARGS="${EXTRA_BAZEL_ARGS:-} --repo_env=CC=clang"
	fi
fi
if [ "$OS" = OpenBSD ]; then
	# C++ の object を C の driver で link するので runtime を明示する
	for l in -lc++ -lc++abi -lpthread; do
		EXTRA_BAZEL_ARGS="$EXTRA_BAZEL_ARGS --host_linkopt=$l --linkopt=$l"
	done
fi
# master の bazel は incompatible_no_implicit_file_export が既定 true で、
# rules_python 1.7.0 は runtime_env_toolchain_interpreter.sh を export して
# いないので、bootstrap.sh が渡す --extra_toolchains=@rules_python//... で
# analysis が落ちる。検査を切るのではなく、rules_python にその一行を当てる。
#
# 2026-09-25 に bazel#30914 (d8e92bf7f819) が master の rules_python を
# 1.9.2 に上げ、1.9.2 は python/private/BUILD.bazel の 32 行目で export を
# 持っている。当て物は 1.7.0 の上の枝のためにだけ残す。
if [ "$NO_VIS" = 1 ]; then
	EXTRA_BAZEL_ARGS="$EXTRA_BAZEL_ARGS --check_visibility=false"
elif [ -n "${RP_BUMP:-}" ]; then
	# 当て物ではなく、export を持つ版 (2.0.0 以降) へ上げる。上流の #30914 と同じ
	# 向き。2.x の互換性の変更に bazel の tree が耐えるかは、これで測る。
	cat >> MODULE.bazel <<MOD

# rules_python bumped past the missing exports_files (CI only; bazel#30914 does the same).
single_version_override(
    module_name = "rules_python",
    version = "$RP_BUMP",
)
MOD
	echo "rules_python を $RP_BUMP に上げた (当て物なし)"
else
	RP=$(grep -o 'name = "rules_python", version = "[^"]*"' MODULE.bazel | sed 's/.*version = "//; s/"//')
	if [ ! -f "$CI_DIR/rules_python-$RP-export.patch" ]; then
		# 当て物を持っているのは export を欠く版だけ。持っていない版は export が
		# 在るものとして当てない。欠けていれば解析が visibility で落ちるので黙らない。
		echo "=== rules_python $RP: export の当て物は当てない (この版は持っている前提)"
	else
	mkdir -p toolchain_local
	cp "$CI_DIR/rules_python-$RP-export.patch" toolchain_local/rules_python-export.patch
	[ -f toolchain_local/BUILD ] || printf 'exports_files(glob(["*.patch"]))\n' > toolchain_local/BUILD
	cat >> MODULE.bazel <<MOD

# rules_python $RP does not export runtime_env_toolchain_interpreter.sh (CI only;
# main does, and bazel#30914 bumps past it).
single_version_override(
    module_name = "rules_python",
    version = "$RP",
    patch_strip = 1,
    patches = ["//toolchain_local:rules_python-export.patch"],
)
MOD
	echo "rules_python $RP に export の一行を当てた (--check_visibility は既定のまま)"
	fi
fi
# dist の隣に pause_after (秒) が在れば、そこで止めて bazel の disk cache を
# 次の VM へ渡す。TCG の arm64 は job の上限 6 時間に収まらない (run
# 51015757814 の freebsd-arm64 は 7,453 個中 4,510 個で切れた)。
# 使うのは bazel-bsd-resume.yml だけ
PAUSE_AFTER=0
RESUME_DIR=$(dirname "$DIST")
if [ -f "$RESUME_DIR/pause_after" ]; then
	PAUSE_AFTER=$(cat "$RESUME_DIR/pause_after")
	DISK_CACHE=$WORK/disk-cache
	mkdir -p "$DISK_CACHE"
	if [ -f "$RESUME_DIR/disk-cache.tar" ]; then
		tar -C "$DISK_CACHE" -xf "$RESUME_DIR/disk-cache.tar"
		rm -f "$RESUME_DIR/disk-cache.tar"
		echo "=== 前の区切りの disk cache を開いた: $(du -sh "$DISK_CACHE" | cut -f1)"
	fi
	EXTRA_BAZEL_ARGS="${EXTRA_BAZEL_ARGS:-} --disk_cache=$DISK_CACHE"
fi
export EXTRA_BAZEL_ARGS
echo "EXTRA_BAZEL_ARGS=$EXTRA_BAZEL_ARGS"

BASHLOG=""
if [ "$LOG_BASH" = 1 ]; then
	BASHLOG=$WORK/bash-calls.log; : > "$BASHLOG"
	BASH_REAL=$(command -v bash || true)
	if [ -z "$BASH_REAL" ]; then
		echo "bash が無い箱なので記録は要らない"
	elif [ /bin/sh -ef "$BASH_REAL" ] || [ "$(readlink -f /bin/sh 2>/dev/null)" = "$(readlink -f "$BASH_REAL" 2>/dev/null)" ]; then
		# Fedora や Arch は /bin/sh が bash への symlink。bash を動かすと sh 自身が
		# 消えて何も動かなくなる (run 35611323359 で "sh: command not found")。
		# この箱では sh で走らせることと bash で走らせることが同じ物なので、
		# 数える意味も無い。
		echo "/bin/sh が bash そのもの ($BASH_REAL) なので記録 wrapper は張らない"
		BASHLOG=""
	else
		SUDO=""; [ "$(id -u)" = 0 ] || SUDO=sudo
		$SUDO mv "$BASH_REAL" "$BASH_REAL.real"
		$SUDO sh -c "cat > '$BASH_REAL'" <<WRAP
#!/bin/sh
printf 'ppid=%s cwd=%s args=%s\\n' "\$PPID" "\$PWD" "\$*" >> "$BASHLOG"
exec "$BASH_REAL.real" "\$@"
WRAP
		$SUDO chmod 755 "$BASH_REAL"
		echo "$BASH_REAL を記録 wrapper にした"
	fi
fi

echo "=== bootstrap を $SH_BIN で"
# 出力は compile.log に取るので、job の timeout で切られると何も残らない
# (i386 の run 36167481928 は 3 時間黙ったまま切られた)。5 分ごとに bazel の
# 進捗行を一行だけ出す。loop は compile.sh の pid が生きている間だけ回る。
"$SH_BIN" ./compile.sh > compile.log 2>&1 &
cpid=$!
t0=${BSD_T0:-$(date +%s)}
while kill -0 "$cpid" 2>/dev/null; do
	if [ "$PAUSE_AFTER" -gt 0 ] && [ $(($(date +%s) - t0)) -ge "$PAUSE_AFTER" ]; then
		echo "=== $PAUSE_AFTER 秒経ったので止めて、disk cache を渡す"
		kill "$cpid" 2>/dev/null || true
		# VM の中の java は全部この build の物
		pkill -9 java || true
		sleep 5
		rm -rf "$DISK_CACHE/tmp"
		du -sh "$DISK_CACHE"
		tar -C "$DISK_CACHE" -cf "$RESUME_DIR/disk-cache.tar" .
		touch "$RESUME_DIR/PAUSED"
		echo "RESULT paused $OS: 続きは次の区切りで"
		exit 0
	fi
	[ "$PAUSE_AFTER" -gt 0 ] && sleep 60 || sleep 300
	kill -0 "$cpid" 2>/dev/null || break
	p=$(tr '\r' '\n' < compile.log | tr -d '\033' | sed 's/\[[0-9;]*[A-Za-z]//g' |
	    grep -o '\[[0-9,]* / [0-9,]*\].*' | tail -1 | cut -c1-160)
	echo "... $(date +%H:%M) ${p:-(進捗行はまだ無い)}"
done
wait "$cpid" || true
BZ=output/bazel
if [ -x output/bazel.exe ]; then BZ=output/bazel.exe; fi
if [ -x "$BZ" ] && "$BZ" version 2>/dev/null | grep -q '^Build label:'; then
	"$BZ" version | grep 'Build label'
	echo "RESULT master-sh $OS $SH_BIN OK: 枝の dist を bootstrap できた"
else
	echo "RESULT master-sh $OS $SH_BIN NG"
	# compile.sh が binary を作ったのに version が答えないことがある
	# (DragonFly、run 35793514425)。判定は stderr を捨てているので、ここで
	# 素の出力を見せる。出来ていないのか、出来たが動かないのかは別の話
	if [ -x "$BZ" ]; then
		echo "--- $BZ は在る。version をそのまま走らせる"
		"$BZ" version 2>&1 | head -20 || true
		# host_platform が無いと言われたとき (DragonFly、run 35806669764)、
		# 埋め込まれた bazel_tools の tools/BUILD が BUILD.tools の方だったか
		# 素の tools/BUILD の方だったかで答が決まる。create_embedded_tools.py
		# は同じ dir に両方在れば後者を捨てるので、捨て損なっていれば
		# host_platform を宣言していない BUILD が入っている。
		echo "--- 埋め込まれた bazel_tools の tools/BUILD"
		find "${BAZEL_WRKDIR:-/var/tmp}" -path '*external/bazel_tools/tools/BUILD' 2>/dev/null | while read -r b; do
			echo "$b: host_platform $(grep -c host_platform "$b") 行 / 全 $(wc -l < "$b") 行"
			head -12 "$b"
		done
		echo "--- 木の tools/BUILD.tools は在るか"
		ls -l tools/BUILD.tools tools/BUILD 2>&1 | head
	else
		echo "--- $BZ が無い"
	fi
	grep -n 'error\|ERROR\|not found\|Syntax\|syntax\|Bad substitution\|Bad fd\|unexpected' compile.log | tail -20
	# rustc の error は本文が error[E....] の行から数行に分かれ、上の grep の
	# 窓 (末尾 20 行) は警告で埋まる (run 50926600323 の NetBSD、crate c3)
	echo "--- rustc の error"
	grep -n -A12 '^error\[E' compile.log | head -120 || true
	# 上は当たった行しか出さない。Starlark の fail() は複数行の traceback を
	# 出し、原因はその中 (何を探して何が在ったか) に書いてある。一行だけ見て
	# 「rules_python で落ちた」までは分かるが、なぜかは分からない
	# (windows-arm64、run 35945125364 でそうなった)。最初の ERROR から先を
	# まとめて出す。
	#
	# 進捗表示の消去列 (^[[1A^[[K) が混ざると読めないので落とす。tr で ESC を
	# 消してから残りの列を sed で削る。BSD の sed は \x1b を解さないので、この
	# 二段でないと portable にならない。
	first=$(grep -n 'ERROR:' compile.log | head -1 | cut -d: -f1)
	if [ -n "$first" ]; then
		echo "--- 最初の ERROR (compile.log の $first 行目) から 40 行"
		sed -n "${first},$((first + 40))p" compile.log |
			tr -d '\033' | sed 's/\[[0-9;]*[A-Za-z]//g'
	fi
	echo "--- compile.log の末尾"
	tail -40 compile.log | tr -d '\033' | sed 's/\[[0-9;]*[A-Za-z]//g'
	# JVM が落ちたなら hs_err の頭 (どの frame、どの命令) を残す。VM は job と
	# 一緒に消えるので、log に無ければ二度と読めない。
	# rules_java の当て物が効いていないように見えるとき (run 35692632379 の
	# NetBSD: jni_md_header-netbsd が無いと言われた) に、override が MODULE に
	# 在るか、取って来た rules_java に当たっているかを並べる。
	echo "--- MODULE.bazel の rules_java の override (末尾に足した分)"
	grep -n -B2 -A6 'module_name = "rules_java"' MODULE.bazel
	echo "--- toolchain_local"; ls -l toolchain_local 2>&1 | head
	echo "--- 取って来た rules_java に当たっているか"
	find / -maxdepth 6 -type d -name 'rules_java+' -path '*external*' 2>/dev/null | while read d; do
		[ -f "$d/toolchains/BUILD" ] || continue
		echo "$d: netbsd $(grep -c netbsd "$d/toolchains/BUILD") 行"
	done
	for h in hs_err_pid*.log; do
		[ -f "$h" ] || continue
		echo "--- $h"; sed -n '1,40p' "$h"
		grep -n -A8 '^Instructions:' "$h" | head -12
	done
	exit 1
fi

if [ -n "$BASHLOG" ]; then
	n=$(wc -l < "$BASHLOG" | tr -d ' ')
	echo "=== bootstrap の間に bash を呼んだ回数: $n"
	sed 's/^ppid=[0-9]* cwd=[^ ]* args=//' "$BASHLOG" | awk '{print $1, $2}' | sort | uniq -c | sort -rn | head -20
	echo "RESULT bash-calls $OS $n"
fi

echo "=== smoke test"
# smoke test は dist の外の workspace なので、module の解決で BCR を引きに行く
# (bootstrap の方は dist の repository_cache で足りている)。NetBSD の VM では
# そこが "No route to host" になった (run 35763299274)。箱に network が在るのか、
# bazel の JVM だけが届かないのかを分けるために、先に素の取得で確かめる。
if command -v ftp >/dev/null 2>&1; then
	ftp -o /dev/null "https://bcr.bazel.build/bazel_registry.json" 2>&1 | tail -2 \
		&& echo "BCR へは ftp(1) で届く" || echo "BCR へ ftp(1) でも届かない"
elif command -v curl >/dev/null 2>&1; then
	curl -fsS -o /dev/null "https://bcr.bazel.build/bazel_registry.json" \
		&& echo "BCR へは curl で届く" || echo "BCR へ curl でも届かない"
fi
case "$OS" in
MINGW*|MSYS*|CYGWIN*)
	# MSYS は //p:gen を /p:gen に path 変換して "invalid package name" になる。
	# label を変換の対象から外す。
	# '*' だと --repository_cache= の path 変換まで止まって bazel が動かない。
	# label だけを外す。
	MSYS2_ARG_CONV_EXCL='//'; export MSYS2_ARG_CONV_EXCL ;;
esac
mkdir -p "$WORK/smoke/p"; cd "$WORK/smoke"
RJ=$(grep -o 'name = "rules_java", version = "[^"]*"' "$WORK/dist/MODULE.bazel" | sed 's/.*version = "//; s/"//')
RC=$(grep -o 'name = "rules_cc", version = "[^"]*"' "$WORK/dist/MODULE.bazel" | sed 's/.*version = "//; s/"//')
printf 'bazel_dep(name = "rules_cc", version = "%s")\nbazel_dep(name = "rules_java", version = "%s")\n' "$RC" "$RJ" > MODULE.bazel
# rules_java の既定 toolchain は java_runtime に remotejdk_25 を決め打ちし、
# ijar / singlejar / turbine は linux_x86_64 なら glibc 向けの prebuilt を選ぶ。
# 遠隔 JDK の無い BSD と、prebuilt が動かない musl では、rules_java に当て物を
# 差して既定 toolchain を local の JDK と source 建ての道具に向ける。glibc の
# Linux と macOS と Windows は素の rules_java のまま (そこは素で通る)。
RJ_PATCH=""
case "$OS" in
FreeBSD|GhostBSD|HardenedBSD|MidnightBSD|OpenBSD|NetBSD|DragonFly) RJ_PATCH=1 ;;
Linux) if ls /lib/ld-musl-* >/dev/null 2>&1; then RJ_PATCH=1; fi ;;
esac
RJ_PATCHES=""
if [ -n "$RJ_PATCH" ]; then
	P="$CI_DIR/rules_java-$RJ-local.patch"
	[ -f "$P" ] || { echo "rules_java $RJ 向けの当て物 ($P) が無い"; exit 1; }
	cp "$P" rules_java-local.patch
	RJ_PATCHES='"//:rules_java-local.patch"'
fi
if [ "$RJ_STUB" = 1 ]; then
	cp "$CI_DIR/rules_java-posix-stub.patch" .
	RJ_PATCHES="${RJ_PATCHES:+$RJ_PATCHES, }\"//:rules_java-posix-stub.patch\""
fi
if [ "$RC_STUB" = 1 ]; then
	cp "$CI_DIR/rules_cc-posix-module-map.patch" .
	: > BUILD
	printf 'single_version_override(\n    module_name = "rules_cc",\n    version = "%s",\n    patch_strip = 1,\n    patches = ["//:rules_cc-posix-module-map.patch"],\n)\n' "$RC" >> MODULE.bazel
	echo "rules_cc $RC に当て物を差した"
fi
if [ -n "$RJ_PATCHES" ]; then
	printf 'single_version_override(\n    module_name = "rules_java",\n    version = "%s",\n    patch_strip = 1,\n    patches = [%s],\n)\n' "$RJ" "$RJ_PATCHES" >> MODULE.bazel
	: > BUILD
	echo "rules_java $RJ に当て物を差した: $RJ_PATCHES"
fi
if [ -n "$RJ_PATCH" ]; then
	case "$OS" in
	NetBSD|DragonFly)
		# host の OS 検出 (platforms の _translate_os) も NetBSD を知らない
		cp "$CI_DIR/netbsd/platforms-pr142-pr143.patch" platforms-local.patch
		printf 'single_version_override(\n    module_name = "platforms",\n    patch_strip = 1,\n    patches = ["//:platforms-local.patch"],\n)\n' >> MODULE.bazel ;;
	MidnightBSD)
		# bootstrap の時と同じ二つがここでも要る。platforms は host の os を、
		# rules_go は GOOS を freebsd と読ませる。rules_go の方が無いと
		# "no such target '@@rules_go+//go/toolchain:midnightbsd'" で落ちる
		# (run 51034632478)
		cp "$CI_DIR/midnightbsd/platforms-midnightbsd.patch" platforms-local.patch
		cp "$CI_DIR/midnightbsd/rules_go-midnightbsd.patch" rules_go-local.patch
		RG=$(grep -o 'name = "rules_go", version = "[^"]*"' "$WORK/dist/MODULE.bazel" | sed 's/.*version = "//; s/"//')
		printf 'single_version_override(\n    module_name = "platforms",\n    patch_strip = 1,\n    patches = ["//:platforms-local.patch"],\n)\nsingle_version_override(\n    module_name = "rules_go",\n    version = "%s",\n    patch_strip = 1,\n    patches = ["//:rules_go-local.patch"],\n)\n' "$RG" >> MODULE.bazel ;;
	esac
fi
cat > p/BUILD <<'B'
load("@rules_cc//cc:cc_binary.bzl", "cc_binary")
load("@rules_java//java:java_binary.bzl", "java_binary")
genrule(name = "gen", outs = ["gen.txt"], cmd = "echo genrule-ok > $@")
cc_binary(name = "hello_cc", srcs = ["hello.cc"])
java_binary(name = "hello_java", srcs = ["Hello.java"], main_class = "Hello")
B
printf '#include <cstdio>\nint main() { std::printf("cc-ok\\n"); return 0; }\n' > p/hello.cc
printf 'public class Hello { public static void main(String[] a) { System.out.println("java-ok"); } }\n' > p/Hello.java
# rules_java の遠隔 JDK と prebuilt (ijar, singlejar) は Linux glibc / macOS /
# Windows の分しか配られていない。BSD と musl では java_binary の smoke test は
# rules_java の platform 対応を測ることになり、この枝の話ではない。そこでは
# local の JDK を指して試し、落ちても報告に留めて job は落とさない。
JAVA_ARGS=""
case "$OS" in
FreeBSD|GhostBSD|HardenedBSD|MidnightBSD|OpenBSD|NetBSD|DragonFly) JAVA_ARGS="--java_runtime_version=local_jdk --tool_java_runtime_version=local_jdk" ;;
Linux) if [ -e /lib/ld-musl-x86_64.so.1 ]; then JAVA_ARGS="--java_runtime_version=local_jdk --tool_java_runtime_version=local_jdk"; fi ;;
esac
rc=0
for t in gen hello_cc hello_java; do
	if [ "$t" = gen ]; then act=build; else act=run; fi
	extra=""; if [ "$t" = hello_java ]; then extra=$JAVA_ARGS; fi
	# JVM が IPv6 を先に試して届かない箱があるので IPv4 を先にする
	if "$WORK/dist/$BZ" --host_jvm_args=-Djava.net.preferIPv4Stack=true $act --repository_cache="$WORK/dist/derived/repository_cache" ${EXTRA_BAZEL_ARGS:-} $extra "//p:$t" > "$WORK/smoke-$t.log" 2>&1; then
		echo "SMOKE //p:$t OK"
	else
		echo "SMOKE NG //p:$t"; tail -20 "$WORK/smoke-$t.log"; rc=1
	fi
done
if [ "$rc" = 0 ]; then echo "RESULT smoke $OS OK: genrule と cc と java が走った"; fi

# rj_plain: 当て物も java の flag も無しで java_binary を走らせ、素の rules_java
# の既定 toolchain がこの箱で何をするかを残す。上の smoke test は BSD と musl では
# rules_java に当て物を差し、--java_runtime_version=local_jdk を渡しているので、
# 利用者が素で踏む所を通っていない。判定はしない (job を落とさない)。
if [ -f "$(dirname "$DIST")/rj_plain" ]; then
	echo "=== rj_plain: 素の rules_java $RJ で java_binary"
	mkdir -p "$WORK/plain/p"; cd "$WORK/plain"
	printf 'bazel_dep(name = "rules_java", version = "%s")\n' "$RJ" > MODULE.bazel
	cp "$WORK/smoke/p/Hello.java" p/
	printf 'load("@rules_java//java:java_binary.bzl", "java_binary")\njava_binary(name = "hello_java", srcs = ["Hello.java"], main_class = "Hello")\n' > p/BUILD
	# 三通り: 何も渡さない (利用者の素の状態) と、local の JDK を選ぶ flag
	# だけを渡す (smoke test が当て物と一緒に渡している物)。後者で落ちる所が、
	# flag では避けられず rules_java の側で直すべき所になる。fix は flags に
	# 上流へ出す当て物 (rules_java-default-runtime.patch) だけを足したもの
	for mode in none flags fix; do
		extra=""
		[ "$mode" != none ] && extra="--java_runtime_version=local_jdk --tool_java_runtime_version=local_jdk"
		if [ "$mode" = fix ]; then
			cp "$CI_DIR/rules_java-default-runtime.patch" rj.patch
			: > BUILD
			rjc=$(cat "$(dirname "$DIST")/rj_commit" 2>/dev/null || :)
			if [ -n "$rjc" ]; then
				# git の無い箱でも引けるよう archive で取る
				printf 'archive_override(module_name = "rules_java", urls = ["https://github.com/bazelbuild/rules_java/archive/%s.tar.gz"], strip_prefix = "rules_java-%s", patches = ["//:rj.patch"], patch_strip = 1)\n' "$rjc" "$rjc" >> MODULE.bazel
			else
				printf 'single_version_override(module_name = "rules_java", patches = ["//:rj.patch"], patch_strip = 1)\n' >> MODULE.bazel
			fi
		fi
		prc=0
		"$WORK/dist/$BZ" --host_jvm_args=-Djava.net.preferIPv4Stack=true run \
			--repository_cache="$WORK/dist/derived/repository_cache" ${EXTRA_BAZEL_ARGS:-} $extra \
			//p:hello_java > "$WORK/plain-$mode.log" 2>&1 || prc=$?
		if [ "$prc" = 0 ] && grep -q '^java-ok$' "$WORK/plain-$mode.log"; then
			echo "RESULT rj_plain $OS $mode: 走った"
		else
			echo "RESULT rj_plain $OS $mode: 落ちた rc=$prc"
			tr -d '\033' < "$WORK/plain-$mode.log" | sed 's/\[[0-9;]*[A-Za-z]//g' |
				grep -n -E 'ERROR|No such|not found|remotejdk|toolchain|Closest|Cannot|execvp' | head -20
		fi
	done
fi

# rc_pr.tar.gz: rules_cc の PR の枝を、ここで建った bazel で測る (rc-pr-check.sh)
if [ -f "$(dirname "$DIST")/rc_pr.tar.gz" ]; then
	echo "=== rc_pr: rules_cc の PR の枝を測る"
	W="$WORK/rcpr" BASHLOG="$BASHLOG" sh "$CI_DIR/rc-pr-check.sh" "$WORK/dist/$BZ" \
		"$(cd "$(dirname "$DIST")" && pwd)/rc_pr.tar.gz" "$WORK/dist/derived/repository_cache" || rc=1
fi
exit $rc
