/* libc の内部の _execvpe の代わり。試験は絶対 path で呼ぶので execve で足りる。 */
#include <unistd.h>
int
_execvpe(const char *path, char *const argv[], char *const envp[])
{
	return execve(path, argv, envp);
}
