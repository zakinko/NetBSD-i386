#!/bin/sh
# fcitx/mozc の MODULE.bazel、@ibus と @qt_linux の exec_os に "netbsd" を
# 足す前と後を techne (NetBSD 11.1/amd64、bazel 9.2.0) で建てる。
# ibus と Qt は共有の /usr/pkg に入れず、binary package を作業 dir の下へ
# 展開し、.pc の prefix をそこへ向ける。
#   sh techne-mozc.sh setup|before|after
set -u
W=$HOME/w/claude/0a608b8d/small3
R=$W/root
M=$W/mozc
REPO=https://cdn.NetBSD.org/pub/pkgsrc/packages/NetBSD/amd64/11.0/All
cd "$W" || exit 1

case "$1" in
setup)
	mkdir -p pkgs "$R"
	ftp -V -o pkgs/pkg_summary.gz $REPO/pkg_summary.gz || exit 1
	for p in ibus glib2 qt6-qtbase; do
		f=$(gzip -dc pkgs/pkg_summary.gz | awk -F= -v p=$p '
		    $1=="PKGNAME" { split($2,a,"-"); n=$2; sub(/-[^-]*$/,"",n); if (n==p) print $2 }' | tail -1)
		echo "$p -> $f"
		[ -n "$f" ] || exit 1
		ftp -V -o pkgs/$f.tgz $REPO/$f.tgz || exit 1
		tar xzf pkgs/$f.tgz -C "$R" --exclude '+*' || exit 1
	done
	# .pc の prefix=/usr/pkg を展開先に。
	find "$R" -name '*.pc' | while read pc; do
		sed -i.orig "s|^prefix=/usr/pkg|prefix=$R|" "$pc"
	done
	rm -rf "$M"
	git clone -q --depth 1 -b fcitx https://github.com/fcitx/mozc.git "$M" || exit 1
	git -C "$M" log -1 --format='mozc %H %cs'
	;;
before|after)
	if [ "$1" = after ]; then
		(cd "$M" && git apply "$W/mozc.diff") || exit 1
	else
		(cd "$M" && git checkout -q -- src/MODULE.bazel)
	fi
	git -C "$M" diff --stat
	export PKG_CONFIG_PATH=$R/lib/pkgconfig:$R/qt6/lib/pkgconfig
	echo "== pkg-config"
	pkg-config --cflags-only-I ibus-1.0 2>&1 | tr ' ' '\n' | head -5
	pkg-config --variable=libexecdir Qt6Core 2>&1
	B="bazel --output_user_root=$W/bazel-root"
	cd "$M/src" || exit 1
	echo "== uname"; uname -srm; bazel --version
	echo "== ibus: compile unix/ibus/ibus_wrapper.cc"
	$B build --config oss_linux --repo_env=PKG_CONFIG_PATH \
	    --compile_one_dependency unix/ibus/ibus_wrapper.cc > $W/$1.ibus.log 2>&1
	rc=$?; tail -25 $W/$1.ibus.log; echo "ibus rc=$rc"
	echo "== generated @ibus BUILD"
	ob=$($B info output_base 2>/dev/null)
	sed -n '/cc_library/,$p' "$ob"/external/*pkg_config_repository+ibus/BUILD.bazel | head -20
	echo "== Qt: analyze //gui/tool:mozc_tool"
	$B build --nobuild --config oss_linux --repo_env=PKG_CONFIG_PATH \
	    //gui/tool:mozc_tool > $W/$1.qt.log 2>&1
	rc=$?; tail -15 $W/$1.qt.log; echo "qt rc=$rc"
	$B shutdown
	;;
esac
