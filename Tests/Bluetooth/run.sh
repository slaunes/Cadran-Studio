#!/bin/zsh
set -eu
if (( $# != 1 )) || [[ ! -r "$1" ]]; then
    print -u2 "Utilisation : $0 chemin/vers/cadran.face"
    exit 64
fi
test_dir=${0:A:h}
sources="$test_dir/../../Sources"
temp_dir=$(mktemp -d)
trap 'rm -rf "$temp_dir"' EXIT
# The simulated watch needs the reverse direction of AES-CCM. Keep these functions
# in the test build only, in the same source file as the private session keys.
cat "$sources/BTCrypto.swift" "$test_dir/Peer.swift" > "$temp_dir/Session.swift"
swiftc -O -warnings-as-errors "$sources/BTProtocol.swift" "$temp_dir/Session.swift" \
    "$test_dir/main.swift" -o "$temp_dir/simulate"
"$temp_dir/simulate" "$1"
