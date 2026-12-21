#!/bin/sh
# Stage 1 の Java の class だけを作って tar にする。aarch64 の BSD の箱は
# TCG で走るので javac が job の上限に収まらない。class は CPU に依らない
# ので、x86_64 の Linux で作って渡す (bootstrap-dist-sh.sh が dist の隣の
# stage1-classes.tar を見る)。
#
# 使い方: stage1-classes.sh <dist.zip> <出力の tar>
set -eu
DIST=$1
OUT=$2
CI_DIR=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$PWD/stage1-work}
rm -rf "$WORK"; mkdir -p "$WORK/dist" "$WORK/classes"
( cd "$WORK/dist" && unzip -q "$DIST" )
cd "$WORK/dist"
patch -p1 -f -i "$CI_DIR/stage1-classes.patch" </dev/null
STAGE1_SAVE=$WORK/classes; export STAGE1_SAVE
bash ./compile.sh > "$WORK/compile.log" 2>&1 || { tail -40 "$WORK/compile.log"; exit 1; }
n=$(find "$WORK/classes" -name '*.class' | wc -l)
echo "class: $n 個"
[ "$n" -gt 1000 ] || { echo "class が少なすぎる"; tail -40 "$WORK/compile.log"; exit 1; }
tar -C "$WORK/classes" -cf "$OUT" .
ls -l "$OUT"
