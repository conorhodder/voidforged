#!/usr/bin/env bash
# One-time: writes eqemu_config.json and login.json (they hold the DB password; never commit them).
set -euo pipefail
cd "$(dirname "$0")"
export PW="$(cat ~/.voidforged_dbpass)" KEY="$(openssl rand -hex 24)"
perl -MJSON::PP -e '
my $db = { host=>"127.0.0.1", port=>"3306", db=>"voidforged", username=>"voidforged", password=>$ENV{PW} };
my $c = { server => {
  zones => { defaultstatus=>"0", ports=>{ low=>"7000", high=>"7400" } },
  database => $db, qsdatabase => $db,
  world => { shortname=>"voidforged", longname=>"Voidforged (local)", address=>"127.0.0.1", localaddress=>"127.0.0.1",
    key=>$ENV{KEY}, loginserver1=>{ host=>"127.0.0.1", port=>"5998", account=>"", password=>"", legacy=>"0" },
    tcp=>{ ip=>"127.0.0.1", port=>"9001" }, telnet=>{ ip=>"127.0.0.1", port=>"9000", enabled=>"true" },
    http=>{ port=>"9080", enabled=>"false", mimefile=>"mime.types" } },
  chatserver => { host=>"", port=>"7778" }, mailserver => { host=>"", port=>"7778" },
  files => { opcodes=>"assets/patches/opcodes.conf", mail_opcodes=>"assets/patches/mail_opcodes.conf" },
  directories => { patches=>"assets/patches/", opcodes=>"assets/patches/", plugins=>"plugins/", quests=>"quests/",
    lua_modules=>"lua_modules/", maps=>"maps/", logs=>"logs/", shared_memory=>"shared/" } } };
my $l = { database => { host=>"127.0.0.1", port=>"3306", db=>"voidforged", user=>"voidforged", password=>$ENV{PW} },
  account => { auto_create_accounts=>JSON::PP::true },
  worldservers => { unregistered_allowed=>JSON::PP::true, reject_duplicate_servers=>JSON::PP::false },
  web_api => { enabled=>JSON::PP::false, port=>6000 },
  security => { mode=>14, allow_password_login=>JSON::PP::true, allow_token_login=>JSON::PP::true },
  logging => { trace=>JSON::PP::false, world_trace=>JSON::PP::false, dump_packets_in=>JSON::PP::false, dump_packets_out=>JSON::PP::false },
  client_configuration => { titanium_port=>5998, titanium_opcodes=>"assets/patches/login_opcodes.conf",
    sod_port=>5999, sod_opcodes=>"assets/patches/login_opcodes_sod.conf" } };
my $j = JSON::PP->new->utf8->pretty->canonical;
open my $f, ">", "eqemu_config.json" or die; print $f $j->encode($c); close $f;
open $f, ">", "login.json" or die; print $f $j->encode($l); close $f;'
chmod 600 eqemu_config.json login.json
echo "wrote eqemu_config.json, login.json"
