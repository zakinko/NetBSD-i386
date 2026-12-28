#!/bin/sh
# abseil を CMake で建てて全試験を回す。落ちた試験の名前を最後に出す。
set -u
PATH=/usr/pkg/bin:/usr/local/bin:$PATH; export PATH
uname -a
ulimit -a
cd "$GITHUB_WORKSPACE" || exit 1
cmake -S absl -B b -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_CXX_STANDARD=17 -DABSL_BUILD_TESTING=ON \
    -DABSL_USE_GOOGLETEST_HEAD=OFF \
    -DABSL_LOCAL_GOOGLETEST_DIR="$GITHUB_WORKSPACE/gtest" > cmake.log 2>&1 \
    || { tail -40 cmake.log; exit 1; }
grep 'CXX compiler id' cmake.log
# 建たない物が在っても、残りは試験する
ninja -C b -k 0 -j 4 > build.log 2>&1
echo "build rc=$?"
grep -A12 '^FAILED' build.log | head -80
cd b
# FreeBSD の libc が巨大な長さを返して memory を使い切るので、これだけ別に
ctest -j 4 --timeout 600 -E '^absl_str_format_convert_test$' > ../t1.log 2>&1
(ulimit -v 4194304 2>/dev/null; \
    ctest --timeout 900 -R '^absl_str_format_convert_test$') > ../t2.log 2>&1
for t in ../t1.log ../t2.log; do
	sed -n '/tests passed/,$p' $t
done
for n in $(sed -n 's/^.* - \(absl_[a-z0-9_]*\) (.*/\1/p' ../t1.log ../t2.log)
do
	echo "== $n"
	(ulimit -v 4194304 2>/dev/null; ctest -R "^$n\$" --timeout 900 \
	    --output-on-failure 2>&1) | grep -a -E 'FAILED|rror|bad_alloc' | cut -c1-200 | head -15
done
exit 0
