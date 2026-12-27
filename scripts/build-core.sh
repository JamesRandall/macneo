#!/bin/sh
# Builds the Rust core as build/lib/libneo.a (and macneo-cli).
#   scripts/build-core.sh              this Mac's architecture
#   PROFILE=quick scripts/build-core.sh  the same, in seconds, and a little slower to run
#   UNIVERSAL=1 scripts/build-core.sh  Apple silicon and Intel
set -e
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
mkdir -p build/lib build/bin
if [ -n "$UNIVERSAL" ]; then
    for t in aarch64-apple-darwin x86_64-apple-darwin; do cargo build --release --target $t -p neo-ffi -p macneo-cli; done
    lipo -create target/aarch64-apple-darwin/release/libneo.a target/x86_64-apple-darwin/release/libneo.a -output build/lib/libneo.new
    lipo -create target/aarch64-apple-darwin/release/macneo-cli target/x86_64-apple-darwin/release/macneo-cli -output build/bin/macneo-cli
else
    PROFILE=${PROFILE:-release}
    cargo build --profile "$PROFILE" -p neo-ffi -p macneo-cli
    cp "target/$PROFILE/libneo.a" build/lib/libneo.new
    cp "target/$PROFILE/macneo-cli" build/bin/
fi
# SwiftPM doesn't notice when a library it links changes, so make it link again.
if cmp -s build/lib/libneo.new build/lib/libneo.a; then
    rm build/lib/libneo.new
else
    mv build/lib/libneo.new build/lib/libneo.a
    rm -f .build/out/Products/*/MacNeo .build/out/Products/*/macneo-mcp
    rm -rf .build/out/Products/*/*.xctest
fi
