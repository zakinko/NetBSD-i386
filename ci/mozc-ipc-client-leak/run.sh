#!/bin/bash
# Count fds in a process that makes IPCClient objects while the mozc server
# is not running, before and after zakinko/mozc ipc-client-close.
set -eux
here=$(cd "$(dirname "$0")" && pwd)
base=ab464869f9730206a0d79a38490f25a7bc4d727f
git clone -q --filter=blob:none https://github.com/google/mozc mozc
git -C mozc fetch -q https://github.com/zakinko/mozc ipc-client-close
fix=$(git -C mozc rev-parse FETCH_HEAD)
git -C mozc merge-base --is-ancestor $base $fix
git -C mozc log -1 --format='fix %H parent %P' $fix
git -C mozc checkout -q $base
cp "$here/fdleak_server.cc" "$here/client_leak.cc" mozc/src/ipc/
cat >> mozc/src/ipc/BUILD.bazel <<'B'

load("//:build_defs.bzl", "mozc_cc_binary")

mozc_cc_binary(
    name = "fdleak_server",
    srcs = ["fdleak_server.cc"],
    deps = [
        ":ipc",
        "@com_google_absl//absl/strings:string_view",
        "@com_google_absl//absl/time",
    ],
)

mozc_cc_binary(
    name = "client_leak",
    srcs = ["client_leak.cc"],
    deps = [":ipc"],
)
B
export ANDROID_NDK_HOME=
build() {
  (cd mozc/src && bazelisk build //ipc:fdleak_server //ipc:client_leak)
  cp -f mozc/src/bazel-bin/ipc/fdleak_server "server-$1"
  cp -f mozc/src/bazel-bin/ipc/client_leak "client-$1"
}
build before
git -C mozc diff $base $fix -- src/ipc/unix_ipc.cc | tee fix.diff
git -C mozc apply "$PWD/fix.diff"
git -C mozc diff --stat
build after

set +x
rm -rf ~/.mozc ~/.config/mozc
# Start a server once and stop it, so the key file is left behind with no
# server listening, as after a crash or logout.
./server-before > server.log 2>&1 &
pid=$!
for i in $(seq 50); do grep -q fdleak /proc/net/unix && break; sleep 0.2; done
kill $pid; wait $pid || true
echo "key file:"; ls -la ~/.mozc ~/.config/mozc 2>/dev/null | grep fdleak || true
echo "listening fdleak sockets: $(grep -c fdleak /proc/net/unix || true)"
for v in before after; do
  echo "===== client-$v, no server running"
  ./client-$v 2> client-$v.log
  echo "--- connect failed lines: $(grep -c 'connect failed' client-$v.log || true)"
  grep -m2 'connect failed' client-$v.log || true
done
./server-after > server2.log 2>&1 &
pid=$!
for i in $(seq 50); do grep -q fdleak /proc/net/unix && break; sleep 0.2; done
for v in before after; do
  echo "===== client-$v, server running"
  ./client-$v 2>/dev/null
done
kill $pid; wait $pid || true
uname -a; . /etc/os-release; echo "$PRETTY_NAME"
