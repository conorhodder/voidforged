#!/usr/bin/env bash
# Starts login, world and zones in the foreground. Ctrl+C stops them all.
# WSL uses mirrored networking (~/.wslconfig on Windows), so the server is at 127.0.0.1.
# To let other PCs on your LAN connect, start with:  ADDRESS=<this PC's LAN IP> ./start.sh
SRV="$(cd "$(dirname "$0")" && pwd)"; cd "$SRV"
# Empty zones stay loaded for 10 minutes (zone.shutdowndelay), so each zone visited in that time keeps a slot.
# 12 slots covers a session of zoning around; raise it with  ZONES=20 ./start.sh
ZONES="${ZONES:-12}"
export ADDRESS="${ADDRESS:-127.0.0.1}"

# The address world hands to clients for world and zone connections
perl -MJSON::PP -0777 -i -pe '
  my $j = JSON::PP->new->utf8->relaxed->pretty->canonical; my $c = $j->decode($_);
  $c->{server}{world}{address} = $c->{server}{world}{localaddress} = $ENV{ADDRESS};
  $_ = $j->encode($c);' eqemu_config.json

systemctl is-active --quiet mariadb || { echo "MariaDB is not running. Start it with:  wsl -d Ubuntu -u root systemctl start mariadb"; exit 1; }

pids=()
# Stops everything this script started: TERM to the whole process group (login, world, the zone slots and
# their zone processes), which this shell itself ignores so it can wait for them and report.
cleanup() { echo; echo "Stopping server..."; trap '' INT TERM; kill -TERM 0 2>/dev/null; wait; echo "Stopped."; exit 0; }
trap cleanup INT TERM

# A zone process exits when its zone shuts down (e.g. once it's empty), so each slot starts a fresh one,
# like eqlaunch does. Without this the pool drains and world says "All zone servers are taken".
zone_slot() {
  while true; do
    ./zone >> "logs/zone_$1.out" 2>&1
    sleep 1
  done
}

./shared_memory > logs/shared_memory.out 2>&1 || { echo "shared_memory failed, see logs/shared_memory.out"; tail -20 logs/shared_memory.out; exit 1; }
./loginserver > logs/loginserver.out 2>&1 & pids+=($!); sleep 2
./world > logs/world.out 2>&1 & pids+=($!)
echo "Waiting for world to boot (first boot applies database updates and can take a few minutes)..."
for i in $(seq 1 300); do
  grep -aq "Server (TCP) listener started" logs/world.out && break
  kill -0 "${pids[1]}" 2>/dev/null || { echo "world exited, see logs/world.out"; tail -20 logs/world.out; cleanup; }
  sleep 2
done
for i in $(seq 1 "$ZONES"); do : > "logs/zone_$i.out"; zone_slot "$i" & pids+=($!); done

cat <<MSG

==================================================================
 Voidforged is running at $ADDRESS
 Login server: $ADDRESS:5999   (eqhost.txt:  Host=$ADDRESS:5999)

 Logs: ~/voidforged-server/logs     Ctrl+C here stops the server.
==================================================================
MSG
wait
