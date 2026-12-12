-- ============================================================================
-- SEB: reverse camp-hold, run logic (seb_core.lua)
-- Deploy to: lua_modules/seb_core.lua
-- Driven by the controller (quests/sebilis/Seb_Controller.lua) once a second. State lives in the data bucket
-- seb_state_<inst>, so a #reload quest or zone crash resumes the run (a hold in progress restarts its waves).
-- ============================================================================

local cfg  = require("seb_config")
local rift = require("rift_core")

local seb = { cfg = cfg }

function seb.key_run(inst)     return "seb_run_" .. inst end     -- "players|tier", written by the Herald
function seb.key_state(inst)   return "seb_state_" .. inst end
function seb.key_active(char)  return "seb_active_" .. char end  -- instance id while a run is open
function seb.key_best(players) return "seb_best_" .. (players <= 1 and "solo" or players <= 6 and "group" or "raid") end

-- The run's tier: tier_pct of the party's weakest rift record (char ids), stepped down, at least tier_min
function seb.tier_for(char_ids)
    local lowest
    for _, id in ipairs(char_ids) do
        local d = rift.get_deepest(id)
        if not lowest or d < lowest then lowest = d end
    end
    local t = math.floor((lowest or 0) * cfg.tier_pct / 100 / cfg.tier_step) * cfg.tier_step
    return math.max(cfg.tier_min, t)
end

function seb.in_event()
    return eq.get_zone_short_name() == cfg.zone.short_name
        and eq.get_zone_instance_version() == cfg.zone.version
        and eq.get_zone_instance_id() > 0
end

-- ----------------------------------------------------------------------------
-- helpers
-- ----------------------------------------------------------------------------
local S = nil   -- this zone's run

local function now() return os.time() end

local function clients()
    local list = {}
    for c in eq.get_entity_list():GetClientList().entries do
        if c.valid then list[#list + 1] = c end
    end
    return list
end

local function is_alive(c) return c:GetHP() > 0 and not c:IsDead() end

local function tell_all(msg)
    for _, c in ipairs(clients()) do c:Message(15, msg) end
end

local function dist2(x1, y1, x2, y2) return (x1 - x2) ^ 2 + (y1 - y2) ^ 2 end

local function mmss(secs)
    secs = math.max(0, math.floor(secs))
    return string.format("%d:%02d", math.floor(secs / 60), secs % 60)
end

local OURS = {}
local function ours(id) return OURS[id] end
do
    OURS[cfg.npc.controller] = true
    OURS[cfg.npc.flag] = true
    OURS[cfg.npc.trakanon] = true
    for _, id in ipairs(cfg.npc.raiders) do OURS[id] = true end
end
local RAIDER = {}
for _, id in ipairs(cfg.npc.raiders) do RAIDER[id] = true end

local function save()
    if not S then return end
    local used = {}
    for i in pairs(S.used) do used[#used + 1] = tostring(i) end
    eq.set_data(seb.key_state(S.inst), table.concat({
        S.started or 0, S.wins, S.camp or 0, S.last_camp or 0, table.concat(used, ","),
        S.phase, S.warned, S.over and 1 or 0,
    }, "|"), tostring(cfg.instance_seconds))
end

local function load(inst)
    local v = eq.get_data(seb.key_state(inst)) or ""
    if v == "" then return nil end
    local p = {}
    for f in (v .. "|"):gmatch("([^|]*)|") do p[#p + 1] = f end
    local used = {}
    for i in (p[5] or ""):gmatch("(%d+)") do used[tonumber(i)] = true end
    return {
        started = tonumber(p[1]) or 0, wins = tonumber(p[2]) or 0, camp = tonumber(p[3]) or 0,
        last_camp = tonumber(p[4]) or 0, used = used, phase = p[6] ~= "" and p[6] or "wait",
        warned = tonumber(p[7]) or 0, over = p[8] == "1",
    }
end

-- ----------------------------------------------------------------------------
-- scaling: every NPC in the instance (zone mobs respawn, so this runs on a sweep)
-- ----------------------------------------------------------------------------
function seb.scale(npc, is_boss)
    -- eq.spawn2 hands back a Mob; the loot calls below are NPC-only
    if not npc:IsNPC() then return end
    npc = npc:CastToNPC()
    if npc:GetEntityVariable("seb_scaled") == "1" then return end
    npc:SetEntityVariable("seb_scaled", "1")
    -- no loot anywhere in Seb (user 2026-12-10): no items, no coin, no loot-window rolls
    npc:ClearItemList()
    npc:RemoveCash()
    npc:SetEntityVariable("no_loot_offers", "1")
    rift.apply_tier_scaling(npc, S and S.tier or cfg.tier_min, is_boss)
end

local function sweep_scale()
    for npc in eq.get_entity_list():GetNPCList().entries do
        if npc.valid and not npc:IsPet() and not ours(npc:GetNPCTypeID()) then
            local id = npc:GetNPCTypeID()
            if id == cfg.npc.zone_trak[1] or id == cfg.npc.zone_trak[2] then
                npc:Depop(false)        -- the zone's own Trakanon never appears in a run
            else
                seb.scale(npc, false)
            end
        end
    end
end

-- ----------------------------------------------------------------------------
-- camps and the flag
-- ----------------------------------------------------------------------------
local function pick_camp()
    local pool = {}
    for i = 1, #cfg.camps do
        if not S.used[i] and i ~= S.last_camp then pool[#pool + 1] = i end
    end
    if #pool == 0 then   -- every camp used: allow repeats, but never back-to-back
        S.used = {}
        for i = 1, #cfg.camps do if i ~= S.last_camp then pool[#pool + 1] = i end end
    end
    return pool[math.random(#pool)]
end

local function flag_npc()
    return eq.get_entity_list():GetMobByNpcTypeID(cfg.npc.flag)
end

local function place_flag()
    local f = flag_npc()
    if f and f.valid then f:Depop(false) end
    local l = cfg.camps[S.camp].loc
    eq.spawn2(cfg.npc.flag, 0, 0, l[1], l[2], l[3], l[4])
end

local function new_camp()
    S.camp = pick_camp()
    S.used[S.camp] = true
    S.phase, S.wave, S.capture_t, S.away_t = "capture", 0, nil, nil
    place_flag()
    local c = cfg.camps[S.camp]
    tell_all(string.format("A Battlefield flag rises at %s (%d, %d). Clear the camp and hold it! (Camp %d of %d, %s left)",
        c.name, c.loc[1], c.loc[2], S.wins + 1, cfg.camps_to_win, mmss(seb.remaining())))
    save()
end

-- ----------------------------------------------------------------------------
-- waves
-- ----------------------------------------------------------------------------
local function raiders_alive()
    local n = 0
    for npc in eq.get_entity_list():GetNPCList().entries do
        if npc.valid and RAIDER[npc:GetNPCTypeID()] and npc:GetHP() > 0 then n = n + 1 end
    end
    return n
end

local function depop_raiders()
    for npc in eq.get_entity_list():GetNPCList().entries do
        if npc.valid and RAIDER[npc:GetNPCTypeID()] then npc:Depop(false) end
    end
end

local function pick_raider()
    local total = 0
    for _, w in ipairs(cfg.raider_weights) do total = total + w end
    local r = math.random() * total
    for i, w in ipairs(cfg.raider_weights) do
        r = r - w
        if r <= 0 then return cfg.npc.raiders[i] end
    end
    return cfg.npc.raiders[1]
end

local function living_near(x, y, radius)
    local out = {}
    for _, c in ipairs(clients()) do
        if is_alive(c) and dist2(c:GetX(), c:GetY(), x, y) <= radius * radius then out[#out + 1] = c end
    end
    return out
end

function seb.aggro(npc)
    local l = cfg.camps[S and S.camp ~= 0 and S.camp or 1].loc
    local near = living_near(l[1], l[2], cfg.hold_radius * 2)
    if #near == 0 then return end
    for _, c in ipairs(near) do npc:AddToHateList(c, 1) end
    npc:AddToHateList(near[math.random(#near)], 100)
end

local function begin_wave()
    S.wave = S.wave + 1
    S.to_spawn = math.min(cfg.wave_cap, cfg.wave_base + cfg.wave_per_player * math.max(1, S.players))
    S.phase = "wave"
    tell_all(string.format("Wave %d of %d is coming for %s!", S.wave, cfg.waves_per_camp, cfg.camps[S.camp].name))
end

local function spawn_some()
    local l = cfg.camps[S.camp].loc
    for _ = 1, math.min(cfg.spawn_per_tick, S.to_spawn) do
        local a, r = math.random() * 2 * math.pi, math.random() * cfg.spawn_spread
        local mob = eq.spawn2(pick_raider(), 0, 0, l[1] + math.cos(a) * r, l[2] + math.sin(a) * r, l[3], l[4])
        if mob and mob.valid then
            seb.scale(mob, false)
            seb.aggro(mob)
        end
        S.to_spawn = S.to_spawn - 1
    end
end

-- ----------------------------------------------------------------------------
-- run lifecycle
-- ----------------------------------------------------------------------------
function seb.remaining()
    if not S or not S.started or S.started == 0 then return cfg.time_limit end
    return cfg.time_limit - (now() - S.started)
end

function seb.start()
    if not seb.in_event() then return false end
    local inst = eq.get_zone_instance_id()
    local run = eq.get_data(seb.key_run(inst)) or ""
    local players, tier = run:match("^(%d+)|(%d+)")
    if not players then return false end
    S = load(inst) or { started = 0, wins = 0, camp = 0, last_camp = 0, used = {}, phase = "wait", warned = 0, over = false }
    S.inst, S.players, S.tier = inst, tonumber(players), tonumber(tier)
    S.wave = 0
    if S.phase == "wave" or S.phase == "break" then S.phase = "capture" end  -- a hold in progress restarts
    if S.over then return true end
    if S.phase == "capture" and S.camp ~= 0 then place_flag() end
    if S.phase == "trak" and not eq.get_entity_list():IsMobSpawnedByNpcTypeID(cfg.npc.trakanon) then
        local l = cfg.trak_lair.loc
        eq.spawn2(cfg.npc.trakanon, 0, 0, l[1], l[2], l[3], l[4])
    end
    return true
end

local function finish(won)
    if S.over then return end
    S.over, S.phase = true, "over"
    S.ended = now()
    depop_raiders()
    local f = flag_npc()
    if f and f.valid then f:Depop(false) end
    local used = now() - S.started
    if won then
        local r = rift.REWARD
        local shards = math.floor((r.BASE + r.PER_TIER * S.tier) * cfg.reward_mult)
        local plat = r.PLATINUM_PER_TIER * S.tier * cfg.reward_mult
        for _, c in ipairs(clients()) do
            c:AddAlternateCurrencyValue(r.CURRENCY_ID, shards)
            if plat > 0 then c:AddMoneyToPP(0, 0, 0, plat, true) end
            c:Message(15, string.format("Trakanon falls with %s to spare! You receive %d %s%s.", mmss(seb.remaining()),
                shards, r.CURRENCY_NAME, plat > 0 and string.format(" and %d platinum", plat) or ""))
        end
        local names = {}
        for _, c in ipairs(clients()) do names[#names + 1] = c:GetCleanName() end
        local key = seb.key_best(S.players)
        local best = tonumber((eq.get_data(key) or ""):match("^(%d+)")) or 0
        local record = best == 0 or used < best
        if record then eq.set_data(key, used .. "|" .. S.tier .. "|" .. table.concat(names, ", ")) end
        if cfg.announce then
            eq.world_emote(15, string.format("%s took back Sebilis at tier %d in %s%s", table.concat(names, ", "),
                S.tier, mmss(used), record and ", a new record!" or "!"))
        end
    else
        tell_all("Time is up. Sebilis is lost; Trakanon slips back into the dark.")
        local t = eq.get_entity_list():GetMobByNpcTypeID(cfg.npc.trakanon)
        if t and t.valid then t:Depop(false) end
    end
    for _, c in ipairs(clients()) do eq.delete_data(seb.key_active(c:CharacterID())) end
    tell_all(string.format("You will be returned to The Void in %d seconds.", cfg.return_after))
    eq.update_instance_timer(S.inst, cfg.return_after + 60)
    save()
end

function seb.trak_dead() if S then finish(true) end end

-- one second
function seb.tick(controller)
    if not S then return false end
    if S.over then
        if S.ended and now() - S.ended >= cfg.return_after then
            local h = cfg.hub
            for _, c in ipairs(clients()) do c:MovePC(h.zone_id, h.x, h.y, h.z, h.h) end
            return false
        end
        return true
    end

    local players = clients()
    if S.started == 0 then
        if #players == 0 then return true end
        S.started = now()
        tell_all(string.format("The siege of Sebilis begins: tier %d, %d camps to take, then Trakanon. You have %s.",
            S.tier, cfg.camps_to_win, mmss(cfg.time_limit)))
        sweep_scale()
        new_camp()
        return true
    end

    sweep_scale()   -- every second: new spawns lose their loot before anyone can kill them

    local left = seb.remaining()
    if left <= 0 then finish(false); return true end
    for i, w in ipairs(cfg.warn_at) do
        if left <= w and S.warned < i then
            S.warned = i
            tell_all(string.format("%s left to defeat Trakanon.", mmss(left)))
            save()
        end
    end

    if S.phase == "trak" then return true end

    local l = cfg.camps[S.camp].loc
    if S.phase == "capture" then
        local here = living_near(l[1], l[2], cfg.capture_radius)
        local clear = true
        if #here > 0 then
            for npc in eq.get_entity_list():GetNPCList().entries do
                if npc.valid and npc:GetHP() > 0 and not npc:IsPet() and not ours(npc:GetNPCTypeID())
                    and npc:GetBodyType() ~= 11 and dist2(npc:GetX(), npc:GetY(), l[1], l[2]) <= cfg.clear_radius ^ 2 then
                    clear = false
                    break
                end
            end
        end
        if #here > 0 and clear then
            S.capture_t = S.capture_t or now()
            if now() - S.capture_t >= cfg.capture_seconds then
                tell_all(string.format("%s is yours. Hold it!", cfg.camps[S.camp].name))
                S.wave, S.away_t = 0, nil
                begin_wave()
            end
        else
            S.capture_t = nil
        end
        return true
    end

    -- holding: nobody alive near the flag for leave_seconds resets this camp
    if #living_near(l[1], l[2], cfg.hold_radius) == 0 then
        S.away_t = S.away_t or now()
        if now() - S.away_t >= cfg.leave_seconds then
            depop_raiders()
            S.phase, S.wave, S.capture_t, S.away_t = "capture", 0, nil, nil
            tell_all(string.format("The flag at %s falls back. Retake the camp to start its waves again.", cfg.camps[S.camp].name))
            return true
        end
    else
        S.away_t = nil
    end

    if S.phase == "wave" then
        if S.to_spawn > 0 then spawn_some(); return true end
        if raiders_alive() == 0 then
            if S.wave >= cfg.waves_per_camp then
                S.wins, S.last_camp = S.wins + 1, S.camp
                if S.wins >= cfg.camps_to_win then
                    local f = flag_npc()
                    if f and f.valid then f:Depop(false) end
                    S.phase = "trak"
                    local t = cfg.trak_lair.loc
                    eq.spawn2(cfg.npc.trakanon, 0, 0, t[1], t[2], t[3], t[4])
                    tell_all(string.format("Camp %d taken! The ground shakes: Trakanon wakes in %s (%d, %d). %s left!",
                        S.wins, cfg.trak_lair.name, t[1], t[2], mmss(left)))
                    save()
                else
                    tell_all(string.format("Camp %d of %d taken!", S.wins, cfg.camps_to_win))
                    new_camp()
                end
            else
                S.phase, S.break_t = "break", now()
            end
        end
    elseif S.phase == "break" then
        if now() - S.break_t >= cfg.break_seconds then begin_wave() end
    end
    return true
end

return seb
