// ctype<wchar_t> の分類を、libc の iswctype_l() と全ての文字、全ての分類で比べる
#include <clocale>
#include <cstdio>
#include <cwctype>
#include <locale>
#include <locale.h>
#include <sstream>
#include <vector>

typedef std::ctype_base B;
static const struct { const char *name; B::mask m; } cls[] = {
  {"space", B::space}, {"print", B::print}, {"cntrl", B::cntrl},
  {"upper", B::upper}, {"lower", B::lower}, {"alpha", B::alpha},
  {"digit", B::digit}, {"punct", B::punct}, {"xdigit", B::xdigit},
  {"alnum", B::alnum}, {"graph", B::graph}, {"blank", B::blank},
};

static int
check(const char *ln)
{
  int bad = 0;
  std::locale loc(ln);
  const std::ctype<wchar_t> &ct = std::use_facet<std::ctype<wchar_t>>(loc);
  setlocale(LC_CTYPE, ln);
  std::vector<wchar_t> v;
  for (wchar_t c = 0; c < 0x30000; c++)
    v.push_back(c);
  std::vector<B::mask> vec(v.size());
  ct.is(v.data(), v.data() + v.size(), vec.data());
  for (const auto &k : cls) {
    int is = 0, tab = 0, hit = 0;
    for (size_t i = 0; i < v.size(); i++) {
      bool want = iswctype(v[i], wctype(k.name)) != 0;
      hit += want;
      is += ct.is(k.m, v[i]) != want;
      tab += ((vec[i] & k.m) != 0) != want;
    }
    printf("%-12s %-7s members %6d, is(m, c) wrong %6d, is(lo, hi, vec) wrong %6d\n",
        ln, k.name, hit, is, tab);
    bad += is + tab;
  }
  return bad;
}

int
main()
{
  int bad = check("C") + check("en_US.UTF-8") + check("ja_JP.UTF-8");
  std::wistringstream is(L"  42 7");
  int a = -1, b = -1;
  is >> a >> b;
  printf("wistringstream(L\"  42 7\") >> a >> b: a=%d b=%d fail=%d\n", a, b,
      (int)is.fail());
  std::wistringstream ws(L"foo bar");
  std::wstring s;
  ws >> s;
  printf("wistringstream(L\"foo bar\") >> s: length %d\n", (int)s.size());
  bad += a != 42 || b != 7 || s.size() != 3;
  printf("%s\n", bad ? "BAD" : "GOOD");
  return bad != 0;
}
