#!/usr/bin/env bash
# Copies a fresh build + quests/plugins/lua from the repo into this runtime folder.
# Safe to re-run after `git pull` / rebuild. Does not touch configs, maps or logs.
set -euo pipefail
REPO="${REPO:-$HOME/src/voidforged}"
SRV="$(cd "$(dirname "$0")" && pwd)"
S="$REPO/Release-NMS-Server"
cd "$SRV"
mkdir -p assets/patches quests plugins lua_modules logs shared export

for b in export_client_files world zone shared_memory loginserver ucs queryserv eqlaunch; do
  [ -f "$S/build/bin/$b" ] && install -m 755 "$S/build/bin/$b" "$SRV/$b"
done

cp "$S"/utils/patches/*.conf assets/patches/
cp "$S"/loginserver/login_util/login_opcodes*.conf assets/patches/

# Base NMS quests, then Voidforged overlays on top
rsync -a --exclude lua_modules "$REPO/Release-NMS-Quests/" quests/
for q in "$S"/utils/scripts/rift/quests "$S"/utils/scripts/rift/*/quests \
         "$S"/utils/scripts/glamour/quests "$S"/utils/scripts/guild_halls/quests; do
  [ -d "$q" ] && rsync -a "$q/" quests/
done

rsync -a --include '*.pl' --exclude '*' "$REPO/Release-NMS-Plugins/" plugins/
for p in "$S"/utils/scripts/rift/plugins "$S"/utils/scripts/guild_halls/plugins; do
  rsync -a "$p/" plugins/
done

rsync -a "$REPO/Release-NMS-Quests/lua_modules/" lua_modules/
for l in "$S"/utils/scripts/rift/lua_modules "$S"/utils/scripts/rift/*/lua_modules; do
  [ -d "$l" ] && rsync -a "$l/" lua_modules/
done
echo "Deployed to $SRV"
