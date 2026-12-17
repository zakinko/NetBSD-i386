/* connect.c ABSTRACT_NAME(with leading @) N : connect N times, close each. */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
int main(int argc, char **argv) {
  const char *name = argv[1];
  int n = atoi(argv[2]), ok = 0, bad = 0, lasterr = 0;
  struct sockaddr_un a;
  memset(&a, 0, sizeof(a));
  a.sun_family = AF_UNIX;
  size_t len = strlen(name);
  memcpy(a.sun_path, name, len);
  if (name[0] == '@') a.sun_path[0] = '\0';
  for (int i = 0; i < n; i++) {
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    if (connect(s, (struct sockaddr *)&a, sizeof(a.sun_family) + len) == 0) ok++;
    else { bad++; lasterr = errno; }
    close(s);
    usleep(5000);
  }
  printf("uid=%d connects ok=%d failed=%d last_errno=%s\n", (int)getuid(), ok, bad,
         bad ? strerror(lasterr) : "-");
  return 0;
}
