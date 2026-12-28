#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
developer="$(xcode-select -p)/Library/Developer"
if [[ -d "$developer/Frameworks/Testing.framework" ]]; then
    exec swift test --disable-xctest -Xswiftc "-F$developer/Frameworks" \
        -Xlinker -rpath -Xlinker "$developer/Frameworks" \
        -Xlinker -rpath -Xlinker "$developer/usr/lib" "$@"
fi
exec swift test --disable-xctest "$@"
