#!/usr/bin/env bash
# Strict type-check of all game code (generated Blink output and packages excluded).
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -f globalTypes.d.luau ]; then
	curl -sSfL -o globalTypes.d.luau \
		https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/main/scripts/globalTypes.None.d.luau
fi

luau-lsp analyze \
	--platform=roblox \
	--sourcemap=sourcemap.json \
	--definitions=globalTypes.d.luau \
	--ignore="**/_Index/**" \
	--ignore="src/client/Net.luau" \
	--ignore="src/server/Net.luau" \
	src
