/* What chmod() before bind() does to a path socket, as unix_ipc.cc does it. */
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>
int main(int argc, char **argv) {
  const char *p = argv[1];
  struct sockaddr_un a;
  struct stat st;
  umask(022);
  unlink(p);
  memset(&a, 0, sizeof(a));
  a.sun_family = AF_UNIX;
  strcpy(a.sun_path, p);
  int s = socket(AF_UNIX, SOCK_STREAM, 0);
  int r = chmod(p, 0600);
  printf("chmod before bind: rc=%d errno=%s\n", r, r ? strerror(errno) : "-");
  if (bind(s, (struct sockaddr *)&a, sizeof(a)) != 0) { perror("bind"); return 1; }
  stat(p, &st);
  printf("mode after bind (umask 022): %o\n", st.st_mode & 0777);
  return 0;
}
