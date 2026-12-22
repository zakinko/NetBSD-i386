#!/bin/bash
# zakinko/mozc の ipc-sockaddr-socklen (offsetof と socklen_t) を Linux で
# 建てて ipc の試験を回す。触った file には一番厳しい警告も掛ける。
set -eux
git clone -q --filter=blob:none -b ipc-sockaddr-socklen https://github.com/zakinko/mozc mozc
git -C mozc log --oneline -2
export ANDROID_NDK_HOME=
cd mozc/src
bazelisk test --test_output=errors //ipc:ipc_test //ipc:ipc_path_manager_test
bazelisk build --copt=-Wall --copt=-Wextra --copt=-Wconversion --copt=-Wsign-conversion \
  --copt=-Wshadow --copt=-Wpedantic //ipc:ipc 2>&1 | tee ../../warn.log
echo "=== unix_ipc.cc の警告"
grep -n 'unix_ipc.cc:[0-9]*:[0-9]*: warning' ../../warn.log | sort -u || echo "なし"
