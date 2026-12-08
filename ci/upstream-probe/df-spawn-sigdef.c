/* DragonFly: posix_spawn with POSIX_SPAWN_SETSIGDEF and a full set. */
#include <errno.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
extern char **environ;
static void
try(const char *what, int drop_max, int drop_thr)
{
	posix_spawnattr_t a;
	sigset_t all;
	pid_t pid;
	char *argv[] = { "true", NULL };
	int e, st = -1;

	sigfillset(&all);
	if (drop_max)
		sigdelset(&all, _SIG_MAXSIG);
	if (drop_thr)
		sigdelset(&all, SIGTHR);
	posix_spawnattr_init(&a);
	posix_spawnattr_setsigdefault(&a, &all);
	posix_spawnattr_setflags(&a, POSIX_SPAWN_SETSIGDEF);
	e = posix_spawn(&pid, "/usr/bin/true", NULL, &a, argv, environ);
	if (e == 0)
		waitpid(pid, &st, 0);
	printf("RESULT %s: posix_spawn=%d (%s) status=%d\n", what, e,
	    strerror(e), st);
}
int
main(void)
{
	struct sigaction sa;
	int r1, e1, r2;

	memset(&sa, 0, sizeof sa);
	sa.sa_handler = SIG_DFL;
	r1 = sigaction(_SIG_MAXSIG, &sa, NULL); e1 = errno;
	r2 = sigaction(_SIG_MAXSIG - 1, &sa, NULL);
	printf("RESULT _SIG_MAXSIG=%d sigaction(max)=%d errno=%d sigaction(max-1)=%d\n",
	    _SIG_MAXSIG, r1, e1, r2);
	try("full set", 0, 0);
	try("full set without _SIG_MAXSIG", 1, 0);
	try("full set without _SIG_MAXSIG and SIGTHR", 1, 1);
	return 0;
}
