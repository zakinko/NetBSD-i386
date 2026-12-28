#!/bin/sh
# 落ちる試験だけを建て、失敗の中身と、元になる libc、libstdc++ の動きを見る
PATH=/usr/pkg/bin:/usr/local/bin:$PATH; export PATH
cd "$GITHUB_WORKSPACE" || exit 1
uname -a
cat > p.cpp <<'C'
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <sstream>
#include <type_traits>
#include <utility>
template <class T> void rd(const char *s) {
  std::istringstream is(s);
  T v = 77;
  int ch = is.peek();
  bool pf = is.fail(), pe = is.eof();
  is >> v;
  printf("  \"%s\": peek=%d fail=%d eof=%d -> v=%lld fail=%d eof=%d\n", s, ch,
         pf, pe, (long long)v, is.fail(), is.eof());
}
int main() {
#ifdef _LIBCPP_VERSION
  printf("libc++ %d\n", _LIBCPP_VERSION);
#endif
#ifdef __GLIBCXX__
  printf("libstdc++ %d\n", __GLIBCXX__);
#endif
  using P = std::pair<int, int>;
  printf("pair copy trivial %d move trivial %d\n",
         std::is_trivially_copy_constructible_v<P>,
         std::is_trivially_move_constructible_v<P>);
  const char *t[] = {"", "   ", "-", "-0", "-1", "  -42", "abc",
                     "99999999999999999999999", "5", " 5"};
  puts("uint64"); for (auto s : t) rd<uint64_t>(s);
  puts("int64"); for (auto s : t) rd<int64_t>(s);
}
C
c++ -std=c++17 p.cpp -o p && ./p
grep -rn 'PAIR_TRIVIAL_COPY_CTOR' /usr/include/c++ 2>/dev/null | head
cmake -S absl -B b -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_STANDARD=17 \
    -DABSL_BUILD_TESTING=ON -DABSL_LOCAL_GOOGLETEST_DIR="$PWD/gtest" > c.log 2>&1
case $(uname) in
NetBSD) T="absl_random_internal_iostream_state_saver_test absl_random_log_uniform_int_distribution_test" ;;
*) T=absl_canonical_hash_test ;;
esac
ninja -C b $T > n.log 2>&1 || tail -20 n.log
for t in $T; do
	echo "== $t"
	b/bin/$t 2>&1 | grep -a -v '\[ *\(OK\|RUN\|---\)' | head -70
done
exit 0
