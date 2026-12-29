#include <iostream>
#include <locale>
#include <sstream>

int
main()
{
	const std::ctype<wchar_t> &ct =
	    std::use_facet<std::ctype<wchar_t>>(std::locale());
	std::wistringstream is(L"  42");
	int n = -1;

	std::cout << ct.is(std::ctype_base::space, L' ')
	    << ct.is(std::ctype_base::upper, L'A')
	    << ct.is(std::ctype_base::lower, L'a')
	    << ct.is(std::ctype_base::punct, L'.')
	    << ct.is(std::ctype_base::blank, L' ')
	    << ct.is(std::ctype_base::digit, L'4') << "\n";
	is >> n;
	std::cout << n << " " << is.fail() << "\n";
}
