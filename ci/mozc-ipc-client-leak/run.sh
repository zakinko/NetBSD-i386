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

echo "===== warnings, unix_ipc.cc before and after (line numbers stripped)"
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq g++ clang libabsl-dev protobuf-compiler libprotobuf-dev > apt.log 2>&1 || tail -5 apt.log
g++ --version | head -1; clang++ --version | head -1
mkdir -p gen; (cd mozc/src && protoc --cpp_out=../../gen ipc/ipc.proto)
git -C mozc show $base:src/ipc/unix_ipc.cc > unix_ipc.before.cc
inc="-I$PWD/mozc/src -I$PWD/gen"
for v in before after; do
  mkdir -p t-$v/ipc
  if [ $v = before ]; then cp unix_ipc.before.cc t-$v/ipc/unix_ipc.cc; else cp mozc/src/ipc/unix_ipc.cc t-$v/ipc/; fi
  (cd t-$v && g++ -std=c++20 -Wall -Wextra -fsyntax-only $inc ipc/unix_ipc.cc) > gcc.$v.txt 2>&1; echo "g++ $v rc=$?"
  (cd t-$v && clang++ -std=c++20 -Weverything -fsyntax-only $inc ipc/unix_ipc.cc) > clang.$v.txt 2>&1; echo "clang++ $v rc=$?"
done
for t in gcc clang; do
  for v in before after; do
    sed -E 's/^([^:]+):[0-9]+:[0-9]+:/\1:/' $t.$v.txt | grep -E 'warning:|error:' | sort > $t.$v.n || true
  done
  echo "== $t: warnings before=$(grep -c warning: $t.before.txt) after=$(grep -c warning: $t.after.txt), in unix_ipc.cc after=$(grep -c '^ipc/unix_ipc.cc:.*warning:' $t.after.txt)"
  echo "   after, lines 270-282:"; grep -E '^ipc/unix_ipc.cc:(27[0-9]|28[0-2]):' $t.after.txt || true
  diff $t.before.n $t.after.n && echo "   no difference"
done
echo "== self test: an unused variable next to the added lines must be reported"
sed 's#^      socket_ = kInvalidSocket;#&\n      int unused_probe;#' mozc/src/ipc/unix_ipc.cc > t-after/ipc/probe.cc
(cd t-after && g++ -std=c++20 -Wall -Wextra -fsyntax-only $inc ipc/probe.cc 2>&1 | grep unused_probe | head -1)
(cd t-after && clang++ -std=c++20 -Weverything -fsyntax-only $inc ipc/probe.cc 2>&1 | grep unused_probe | head -1)
