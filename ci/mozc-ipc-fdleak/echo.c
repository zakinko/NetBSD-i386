/* echo.c NAME MSG : connect, send MSG, half-close, print what comes back. */
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
int main(int argc, char **argv) {
  const char *name = argv[1];
  struct sockaddr_un a;
  char buf[256];
  ssize_t n, total = 0;
  size_t len = strlen(name);
  memset(&a, 0, sizeof(a));
  a.sun_family = AF_UNIX;
  memcpy(a.sun_path, name, len);
  if (name[0] == '@') a.sun_path[0] = '\0';
  int s = socket(AF_UNIX, SOCK_STREAM, 0);
  if (connect(s, (struct sockaddr *)&a, sizeof(a.sun_family) + len) != 0) {
    printf("uid=%d connect failed: %s\n", (int)getuid(), strerror(errno));
    return 1;
  }
  n = send(s, argv[2], strlen(argv[2]), MSG_NOSIGNAL);
  printf("uid=%d sent=%zd", (int)getuid(), n);
  if (n < 0) printf(" (%s)", strerror(errno));
  shutdown(s, SHUT_WR);
  while ((n = recv(s, buf + total, sizeof(buf) - 1 - total, 0)) > 0) total += n;
  if (n < 0) printf(" recv error: %s", strerror(errno));
  buf[total] = 0;
  printf(" reply=%zd bytes \"%s\"\n", total, buf);
  close(s);
  return 0;
}
