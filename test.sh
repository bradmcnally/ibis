#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d /tmp/ibis-tests.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
cp Sources/BookRestorer/*.swift "$tmp/"
sed -i '' 's/@main struct BookRestorerApp/struct BookRestorerApp/' "$tmp/App.swift"
cat > "$tmp/Runner.swift" <<'SWIFT'
import Foundation
@main struct Runner {
 @MainActor static func main() async throws {
 switch ProcessInfo.processInfo.environment["IBIS_TEST"] {
SWIFT
names=()
for file in Tests/*.swift; do
 name=$(awk '/^@main struct/{print $3}' "$file")
 names+=("$name")
 sed 's/^@main struct/struct/' "$file" > "$tmp/test-$name.swift"
 prefix=""
 if grep -q 'func main() .*throws' "$file"; then prefix="try "; fi
 if grep -q 'func main() async' "$file"; then prefix="try await "; fi
 echo "case \"$name\": $prefix$name.main()" >> "$tmp/Runner.swift"
done
echo 'default: fatalError() } } }' >> "$tmp/Runner.swift"
swiftc -whole-module-optimization -O -swift-version 5 -module-cache-path /tmp/book-restorer-swift-cache "$tmp/"*.swift -o "$tmp/tests"
IBIS_TEST=Fixture "$tmp/tests" "$tmp/book.pdf" 7
for name in "${names[@]}"; do
 if [[ -n "${ONLY:-}" && "$name" != "$ONLY" ]]; then continue; fi
 case "$name" in Fixture|Benchmark) continue;; esac
 echo "Running $name"
 IBIS_TEST="$name" "$tmp/tests" "$tmp/book.pdf" "$tmp/results"
done
if [[ ${1:-} == --benchmark ]]; then
 IBIS_TEST=Fixture "$tmp/tests" "$tmp/large.pdf" "${2:-500}"
 IBIS_TEST=Benchmark "$tmp/tests" "$tmp/large.pdf"
fi
