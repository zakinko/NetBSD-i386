#!/bin/bash
# Measure fd use of mozc's unix IPCServer when another uid connects.
set -eux
here=$(cd "$(dirname "$0")" && pwd)
sha=ab464869f9730206a0d79a38490f25a7bc4d727f
git clone -q --filter=blob:none https://github.com/google/mozc mozc
git -C mozc checkout -q $sha
cp "$here/fdleak_server.cc" mozc/src/ipc/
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
B
export ANDROID_NDK_HOME=
build() {
  (cd mozc/src && bazelisk build //ipc:fdleak_server)
  cp -f mozc/src/bazel-bin/ipc/fdleak_server "$1"
}
build $PWD/server-before
git -C mozc apply "$here/fix.patch"
git -C mozc diff --stat
build $PWD/server-after
sudo cc -o /usr/local/bin/mozc-connect "$here/connect.c"
sudo cc -o /usr/local/bin/mozc-echo "$here/echo.c"
cc -o chmodbind "$here/chmodbind.c"
sudo useradd -m otheruser
id otheruser

set +x
measure() {
  bin=$1
  echo "===== $bin (ulimit -n 64)"
  rm -rf ~/.mozc
  (ulimit -n 64; exec "$bin") > "$bin.log" 2>&1 &
  pid=$!
  for i in $(seq 50); do grep -q 'fdleak' /proc/net/unix && break; sleep 0.2; done
  addr=$(grep -o '@tmp/\.mozc\.[^ ]*\.fdleak' /proc/net/unix | head -1)
  echo "addr=$addr pid=$pid"
  grep "Max open files" /proc/$pid/limits
  echo "fds at start: $(ls /proc/$pid/fd | wc -l)"
  mozc-echo "$addr" hello-before
  echo "fds after 1 same-uid connect: $(ls /proc/$pid/fd | wc -l)"
  for round in 1 2 3 4; do
    sudo -u otheruser /usr/local/bin/mozc-connect "$addr" 20
    sleep 0.5
    if kill -0 $pid 2>/dev/null; then
      echo "fds after round $round (20 other-uid connects): $(ls /proc/$pid/fd | wc -l)"
    else
      wait $pid; echo "server exited, status $?"; break
    fi
  done
  if kill -0 $pid 2>/dev/null; then
    mozc-echo "$addr" hello-after
    echo "server alive; fds after same-uid connect: $(ls /proc/$pid/fd | wc -l)"
    kill $pid; wait $pid || true
  fi
  echo "--- uid mismatch warnings: $(grep -c 'uid mismatch' "$bin.log" || true)"
  grep -m3 'uid mismatch' "$bin.log" || true
  echo "--- lines other than uid mismatch:"
  grep -v 'uid mismatch' "$bin.log" | head -20 || true
  tail -3 "$bin.log"
}
measure $PWD/server-before || true
measure $PWD/server-after || true
echo "===== chmod before bind on a path socket"
./chmodbind "$PWD/sock-test"
uname -a
