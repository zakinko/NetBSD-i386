/*
 * posix_spawn.c を libc の外で共有ライブラリにして LD_PRELOAD するための _execvpe。
 * libc の _execvpe は外から link できない内部の記号なので、PATH を引く形で代わりを置く。
 * posix_spawnp() が名前だけを渡してくるので、df-execvpe-shim.c の execve だけでは足りない。
 */
#include <errno.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int
_execvpe(const char *name, char *const argv[], char *const envp[])
{
	const char *path, *p, *e;
	char buf[PATH_MAX];
	int saved = ENOENT;
	size_t dl, nl;

	if (strchr(name, '/') != NULL)
		return execve(name, argv, envp);
	if ((path = getenv("PATH")) == NULL)
		path = "/bin:/usr/bin";
	nl = strlen(name);
	for (p = path;; p = e + 1) {
		e = strchr(p, ':');
		dl = e ? (size_t)(e - p) : strlen(p);
		if (dl == 0) {
			buf[0] = '.';
			dl = 1;
		} else if (dl + 1 + nl + 1 > sizeof(buf)) {
			goto next;
		} else
			memcpy(buf, p, dl);
		buf[dl] = '/';
		memcpy(buf + dl + 1, name, nl + 1);
		execve(buf, argv, envp);
		if (errno != ENOENT)
			saved = errno;
next:
		if (e == NULL)
			break;
	}
	errno = saved;
	return -1;
}
