#!/bin/sh
# bazel master の distfile を NetBSD で compile.sh にかける。$1 = before|after
set -u
d=$1
W=$GITHUB_WORKSPACE
Z=$W/bazel-distfile-$d.zip
R=$HOME/boot-$d
rm -rf $R && mkdir -p $R && cd $R || exit 1
sha1 $Z
unzip -q $Z || exit 1
P=$W/ci/bazel-linkme/host-$d.diff; [ -f $P ] || P=$W/ci/bazel-linkme/netbsd-host.diff
echo "host patch: $P"
patch -p1 -f -s < $P || { echo "$P did not apply"; exit 1; }
JAVA_HOME=/usr/pkg/java/openjdk25; export JAVA_HOME
PATH=$JAVA_HOME/bin:/usr/pkg/bin:/usr/bin:/bin:/usr/sbin:/sbin; export PATH
RUSTC=/usr/pkg/bin/rustc; CARGO=/usr/pkg/bin/cargo; export RUSTC CARGO
EXTRA_BAZEL_ARGS="--tool_java_runtime_version=local_jdk"; export EXTRA_BAZEL_ARGS
VERBOSE=yes; export VERBOSE
rustc -V; cargo -V; java -version 2>&1 | head -1
rc=0
bash ./compile.sh > $W/boot-$d.log 2>&1 || rc=$?
echo "compile.sh rc=$rc"
grep -n -E 'Compiling (linkme|syn)|not implemented for this platform|^error' $W/boot-$d.log | head -20
if [ $rc -ne 0 ]; then tail -40 $W/boot-$d.log; exit 0; fi
ls -la output/bazel
H=$HOME/hello-$d; mkdir -p $H && cd $H && : > MODULE.bazel
printf 'genrule(name = "hi", outs = ["hi.txt"], cmd = "echo hello > $@")\n' > BUILD
$R/output/bazel build //:hi && cat bazel-bin/hi.txt
$R/output/bazel shutdown
