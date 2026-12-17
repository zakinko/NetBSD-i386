// Minimal IPCServer for measuring fd use when peers are rejected.
#include <string>
#include "absl/strings/string_view.h"
#include "absl/time/time.h"
#include "ipc/ipc.h"
class EchoServer : public mozc::IPCServer {
 public:
  EchoServer() : mozc::IPCServer("fdleak", 10, absl::Seconds(1)) {}
  bool Process(absl::string_view in, std::string *out) override {
    out->assign(in.data(), in.size());
    return true;
  }
};
int main() {
  EchoServer s;
  if (!s.Connected()) return 1;
  s.Loop();
  return 0;
}
