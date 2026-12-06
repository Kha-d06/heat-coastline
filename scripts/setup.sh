#!/usr/bin/env bash
# Installs packages, generates network code and the sourcemap. Safe to re-run.
set -euo pipefail
cd "$(dirname "$0")/.."

wally install
blink network/net.blink
rojo sourcemap default.project.json --output sourcemap.json
for dir in Packages ServerPackages; do
	if [ -d "$dir" ]; then wally-package-types --sourcemap sourcemap.json "$dir/"; fi
done
echo "Setup complete."
