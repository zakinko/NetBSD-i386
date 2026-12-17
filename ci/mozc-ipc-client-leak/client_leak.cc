// Count this process's fds while IPCClient objects are made and destroyed
// against a server that is not running.
#include <dirent.h>
#include <cstdio>
#include "ipc/ipc.h"
static int CountFds() {
  int n = 0;
  DIR *d = opendir("/proc/self/fd");
  while (readdir(d) != nullptr) ++n;
  closedir(d);
  return n - 3;  // ".", "..", and the DIR's own fd
}
int main() {
  std::printf("fds at start: %d\n", CountFds());
  for (int i = 1; i <= 10; ++i) {
    { mozc::IPCClient c("fdleak"); if (i == 1) std::printf("connected=%d\n", c.Connected()); }
    std::printf("fds after %d IPCClient: %d\n", i, CountFds());
  }
  return 0;
}
