#!/bin/sh
# bazel master の rules_rs を 0.2.4 から 0.2.6 に上げ、lockfile を更新した差分を out/ に出す。
set -eux
OUT=$PWD/out
git clone -q --filter=blob:none https://github.com/bazelbuild/bazel.git b
cd b
git log -1 --format='%H %cd'
for p in host_cargo path_mapping llvm_ar windows_msvc; do
  git mv third_party/rules_rs_0.2.4_$p.patch third_party/rules_rs_0.2.6_$p.patch
done
grep -rl 'rules_rs_0\.2\.4_' --exclude-dir=.git . | xargs sed -i 's/rules_rs_0\.2\.4_/rules_rs_0.2.6_/g'
sed -i 's/bazel_dep(name = "rules_rs", version = "0.2.4")/bazel_dep(name = "rules_rs", version = "0.2.6")/; s/    version = "0.2.4",/    version = "0.2.6",/' MODULE.bazel
git diff --stat
grep -rn '0\.2\.4' MODULE.bazel || true
npx -y @bazel/bazelisk mod deps --lockfile_mode=update > $OUT/mod-deps.log 2>&1 || { tail -40 $OUT/mod-deps.log; exit 1; }
git add MODULE.bazel MODULE.bazel.lock third_party $(git diff --name-only)
git diff --cached --stat && git diff --cached -M > $OUT/bump.diff
git -c user.name=x -c user.email=x@x commit -q -m bump && git format-patch -1 -M -o $OUT
