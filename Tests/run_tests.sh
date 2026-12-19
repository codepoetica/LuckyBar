#!/bin/bash
# Compiles the app sources (excluding main.swift, which holds the app entry)
# together with the tests into /tmp/luckybar-tests and runs them.
set -euo pipefail
cd "$(dirname "$0")/.."
swiftc -O -import-objc-header Sources/LuckyBar/bridge.h -o /tmp/luckybar-tests \
  $(find Sources/LuckyBar -name '*.swift' ! -name 'main.swift') \
  $(find Tests -name '*.swift')
/tmp/luckybar-tests
