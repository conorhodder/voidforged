# Running Voidforged locally on Windows (WSL)

This runs the whole server (login, world, zones and MariaDB) inside WSL Ubuntu on a Windows PC, so you
can play on it from the same machine with the RoF2 client or Hailstone. You do not need Visual Studio:
the server is built with Linux's gcc inside WSL.

The scripts in this folder:

| Script | What it does |
| --- | --- |
| `make_config.sh` | One-time: writes `eqemu_config.json` and `login.json` (they hold the DB password; never commit them) |
| `deploy.sh` | Copies a fresh build plus quests, plugins and Lua modules from the repo into the runtime folder. Re-run after every rebuild |
| `start.sh` | Starts login, world and zones in the foreground. Ctrl+C stops them all |

The layout used below:

| Where | What |
| --- | --- |
| `~/src/voidforged` (WSL) | this repo, and the build (`Release-NMS-Server/build/bin`) |
| `~/voidforged-server` (WSL) | the runtime folder: binaries, configs, quests, maps, logs |
| `voidforged` database | in WSL's MariaDB, with its own `voidforged` user |

The binaries look for their config, quests and maps next to themselves, which is why they are copied into
the runtime folder rather than run from `build/bin`.

---

## 1. WSL and packages

You need Ubuntu 24.04 in WSL 2 (`wsl --install -d Ubuntu`). Then install the build tools, MariaDB and the
Perl modules the quest plugins use:

```
sudo apt update
sudo apt install build-essential cmake ninja-build git rsync unzip \
     mariadb-server libmariadb-dev libperl-dev libboost-dev liblua5.1-0-dev \
     zlib1g-dev uuid-dev libssl-dev \
     libdbi-perl libdbd-mysql-perl libjson-perl
sudo systemctl enable --now mariadb
```

`enable` makes MariaDB start every time WSL starts.

### Networking: make the server reachable at 127.0.0.1

By default WSL has its own internal IP, which changes on every restart and does not forward UDP (which
EverQuest uses) from `localhost`. Switch WSL to mirrored networking so the server is always at
`127.0.0.1`. Create or edit `C:\Users\<you>\.wslconfig` on Windows:

```
[wsl2]
networkingMode=mirrored
```

Then restart WSL from PowerShell with `wsl --shutdown`. `wslinfo --networking-mode` inside WSL should
print `mirrored`. This applies to every WSL distro, Docker Desktop's included.

## 2. Clone and build

```
mkdir -p ~/src && cd ~/src
git clone --recurse-submodules https://github.com/conorhodder/voidforged.git
cd voidforged/Release-NMS-Server
make JOBS=4
```

Clone into the Linux filesystem (`~/...`), not `/mnt/c/...`: builds on the Windows drive are many times
slower.

**Keep `JOBS` low.** WSL gets half the PC's RAM by default, and each compiler process for the zone server
can use about 1 GB. With 8 GB in WSL, the default (one job per CPU) runs out of memory and WSL itself
crashes (`Wsl/Service/E_UNEXPECTED`). Four jobs is safe on 8 GB. Don't build while importing the
database. If WSL does crash, `wsl --shutdown` from PowerShell and start again; `make` resumes where it
stopped.

The build takes about 15-20 minutes the first time. Binaries land in `build/bin/`.

## 3. Database

Create the database and a user. The password is kept in `~/.voidforged_dbpass`, where `make_config.sh`
reads it:

```
openssl rand -hex 12 > ~/.voidforged_dbpass && chmod 600 ~/.voidforged_dbpass
PW=$(cat ~/.voidforged_dbpass)
sudo mariadb -e "CREATE DATABASE voidforged CHARACTER SET utf8mb4;
  CREATE USER voidforged@localhost IDENTIFIED BY '$PW';
  GRANT ALL ON voidforged.* TO voidforged@localhost;"
```

Import the base PEQ database first (it creates every table), then the Voidforged content snapshot over it.
Run the two imports one after the other, with no build running:

```
mkdir -p ~/vfdb && cd ~/vfdb
unzip -o ~/src/voidforged/Release-NMS-Server/database/release-peq.zip
unzip -o ~/src/voidforged/Release-NMS-Server/database/voidforged-content.zip
sudo mariadb voidforged < release-peq.sql          # ~5 minutes
sudo mariadb voidforged < voidforged-content.sql   # ~5 minutes
```

You should end up with about 275 tables. `~/vfdb` can be deleted afterwards.

## 4. Runtime folder

```
mkdir -p ~/voidforged-server
cp ~/src/voidforged/Release-NMS-Server/utils/scripts/local_wsl/*.sh ~/voidforged-server/
cd ~/voidforged-server
./make_config.sh
./deploy.sh
```

`deploy.sh` expects the repo at `~/src/voidforged`; set `REPO=/path/to/voidforged` to use another.

**Maps.** Zones run without maps, but mobs then have no line of sight or pathing. Put the standard EQEmu
maps (from [EQEmu/maps](https://github.com/EQEmu/maps): the `base`, `nav`, `water` and `volume` folders) in
`~/voidforged-server/maps/`.

## 5. Start the server

From PowerShell:

```
wsl -d Ubuntu -- ~/voidforged-server/start.sh
```

or from inside WSL, `~/voidforged-server/start.sh`. The window has to stay open while you play; Ctrl+C
stops everything.

The first start takes a few minutes: world backs up the database to `backups/` and applies the server's
schema updates before the zones start. `start.sh` waits for world before it launches the zones.
`ZONES=20 ./start.sh` starts more zone processes (default 12; an empty zone stays loaded for 10 minutes and keeps its process, so "All zone servers are taken" means raise this). `ADDRESS=<LAN IP> ./start.sh` lets other PCs
on your network connect.

Logs are in `~/voidforged-server/logs/` (`world.out`, `zone_N.out`, `loginserver.out`).

## 6. Client

### Client data files

Generate the four client data files from your database:

```
cd ~/voidforged-server && ./export_client_files
```

This writes `spells_us.txt`, `dbstr_us.txt`, `SkillCaps.txt` and `BaseData.txt` to
`~/voidforged-server/export/` (from Windows: `\\wsl$\Ubuntu\home\<you>\voidforged-server\export`). Copy
them into your RoF2 client folder **and** into its `Resources\` folder. Re-export whenever spells, skills
or item text change in the database.

Copy the client overlay too (`Release-NMS-Client/ClientFiles/`: `dinput8.dll` and the `uifiles`); see
[`Release-NMS-Client/README.md`](../../../../Release-NMS-Client/README.md).

### eqhost.txt

In the client folder:

```
[LoginServer]
Host=127.0.0.1:5999
```

### Hailstone

On Hailstone's login screen, add a server with host `127.0.0.1` and port `5999` (a fresh Hailstone installed
inside the client folder creates it on its own from that folder's `eqhost.txt`). Point Hailstone's asset folder
at the Voidforged client folder, so it reads the data files exported above.

Use the **Voidforged** add-on (rifts, dynamic items, personal loot, the vault, waypoints, pets) and leave the
**nms** add-on off. The Voidforged add-on switches on only when the world is named exactly `Voidforged`, which
is why `make_config.sh` sets `longname` to that. Until it switches on, nothing answers the server's client
check: you get "You are not using the latest New Multiclass Server client" every few seconds, are moved to the
Bazaar, and the Bazaar's Magic Map (the waypoint window) does nothing. When it is on, chat says
"Voidforged server integration active".

### Account

The login server creates an account the first time you log in with a new name. To make it a GM:

```
sudo mariadb voidforged -e "UPDATE account SET status = 250 WHERE name = '<your login>';"
```

then log out to character select and back in.

---

## After a `git pull`

```
cd ~/src/voidforged && git pull
cd Release-NMS-Server && make JOBS=4
~/voidforged-server/deploy.sh
```

Then restart the server. If the pull changed the content snapshot or added SQL, apply it to the
`voidforged` database too.

## Known gaps

- **Content is as of the snapshot.** `voidforged-content.zip` is a dump of the live server at a point in
  time. Changes made after it (SQL under `utils/scripts/dynamic_items/` and the steps in
  `utils/scripts/rift/sunday/`, which belong to the live server's deploy pipeline) are not in it. The
  server runs without them. A zone log line about a missing `added_version` column is one sign of this,
  and is harmless: the code falls back to loading every pool line as version 1.
- **Newer item art.** Some item models and icons are newer than the RoF2 client; they show blank or
  invisible. See the client README.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `Wsl/Service/E_UNEXPECTED` or WSL vanishes mid-build | Out of memory. `wsl --shutdown`, then `make JOBS=2` or `JOBS=4` |
| Zones exit with "Database is not up to date" | World hasn't finished its schema updates. `start.sh` waits for it; if starting by hand, start world first |
| `start.sh`: "MariaDB is not running" | `wsl -d Ubuntu -u root systemctl start mariadb` |
| Client stalls at the server list or on entering the world | Check `wslinfo --networking-mode` says `mirrored`, and `eqhost.txt` says `127.0.0.1:5999` |
| "You are not using the latest New Multiclass Server client" in Hailstone | The Voidforged add-on is off or idle. Check the world's `longname` in `eqemu_config.json` is exactly `Voidforged`, restart the server, and turn the add-on on |
| `export_client_files` "Unable to open export/..." | Run it from `~/voidforged-server` (`deploy.sh` creates `export/`) |
