/*
 * What a path AF_UNIX socket looks like around bind()/chmod()/listen(),
 * in the order mozc's unix_ipc.cc uses (old: chmod, bind; new: bind,
 * chmod, listen).
 *   1. mode left by each order under umask 022
 *   2. connect() to a socket that is bound but not yet listening
 *   3. when run as root: connect() as another uid (nobody) to the
 *      socket at mode 0755, 0777 and 0600, to see whether connect needs
 *      write permission on the socket file
 */
#include <errno.h>
#include <pwd.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

static struct sockaddr_un addr;
static socklen_t alen;

static int sock(void) { return socket(AF_UNIX, SOCK_STREAM, 0); }

static const char *try_connect(void) {
  static char buf[64];
  int c = sock();
  if (connect(c, (struct sockaddr *)&addr, alen) == 0)
    snprintf(buf, sizeof(buf), "connected");
  else
    snprintf(buf, sizeof(buf), "%s", strerror(errno));
  close(c);
  return buf;
}

static mode_t mode_of(void) {
  struct stat st;
  if (stat(addr.sun_path, &st) != 0) return (mode_t)-1;
  return st.st_mode & 07777;
}

int main(int argc, char **argv) {
  const char *p = argc > 1 ? argv[1] : "/tmp/.sockperm.probe";
  memset(&addr, 0, sizeof(addr));
  addr.sun_family = AF_UNIX;
  snprintf(addr.sun_path, sizeof(addr.sun_path), "%s", p);
  alen = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + strlen(p));
  umask(022);

  /* old order */
  unlink(p);
  int s = sock();
  int r = chmod(p, 0600);
  int e = errno;
  bind(s, (struct sockaddr *)&addr, alen);
  printf("old (chmod, bind): chmod rc=%d %s, mode %04o\n", r,
         r ? strerror(e) : "-", (unsigned)mode_of());
  close(s);

  /* new order */
  unlink(p);
  s = sock();
  bind(s, (struct sockaddr *)&addr, alen);
  r = chmod(p, 0600);
  printf("new (bind, chmod): chmod rc=%d, mode %04o\n", r, (unsigned)mode_of());
  printf("connect before listen (same uid): %s\n", try_connect());
  listen(s, 5);
  printf("connect after listen (same uid): %s\n", try_connect());

  if (geteuid() == 0) {
    struct passwd *pw = getpwnam("nobody");
    static const mode_t modes[] = {0755, 0777, 0600};
    for (size_t i = 0; pw && i < sizeof(modes) / sizeof(modes[0]); i++) {
      chmod(p, modes[i]);
      fflush(stdout);
      pid_t pid = fork();
      if (pid == 0) {
        if (setgid(pw->pw_gid) != 0 || setuid(pw->pw_uid) != 0) _exit(2);
        printf("connect as nobody, mode %04o: %s\n", (unsigned)mode_of(),
               try_connect());
        fflush(stdout);
        _exit(0);
      }
      waitpid(pid, NULL, 0);
    }
  } else {
    printf("not root: the other-uid connect is not measured here\n");
  }
  close(s);
  unlink(p);
  return 0;
}
