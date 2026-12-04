// FOL Royale: the bot's brain and its deck builder.
//
// Everything here reads and writes only the state of core.zig (units, towers, elixir, queue) and plays only through
// core.check / core.place, so it is as deterministic as the core itself: the same seed and the same match always give
// the same moves. There is no floating point and no clock.
//
// How it is wired (jni.zig and net.zig):
//   net.makeDeck builds a random but sensible deck with ai.buildDeck (also used for the player without a deck of his own),
//   jni.zig sets `ai.place_fn = &net.submit`, so that the bot's cards go through the same command log as the player's
//   (they land place_delay ticks later and end up in the replay),
//   at the start of a match against the bot: ai.reset(1, seed); every tick, before net.step(): ai.think(1).

const std = @import("std");
const core = @import("core.zig");

const T: i64 = core.units_tile;
const river_lo: i64 = 24000;
const river_hi: i64 = 27200;

// ---------------------------------------------------------------- roles of the cards, read from their numbers

pub const Role = enum { win, siege, spell, building, air, tank, small, support };

pub fn roleOf(s: *const core.UnitStats) Role {
    if (s.is_spell == 1) return .spell;
    if (s.is_building == 1) {
        if (s.range >= 18400) return .siege;
        return .building;
    }
    if (s.love_buildings == 1 and s.damage > 0) return .win;
    if (s.attack_air == 1 and s.range >= 2560 and s.suicide == 0) return .air;
    if (s.hp >= 1500 or s.weight >= 3) return .tank;
    if (s.cost <= 2) return .small;
    return .support;
}

// cards the bot never puts in a deck: they do nothing without the player's own plan
fn banned(k: core.Kind) bool {
    // evolutions and heroes are cards of the same name: the bot plays the plain ones
    if (core.unit_defs[@backingInt(k)].stats.variant != 0) return true;
    // champions need the ability button, which the bot does not press
    if (core.unit_defs[@backingInt(k)].stats.champ != 0) return true;
    return switch (k) {
        .elixir_collector, .goblin_cage, .rage, .suspicious_bush, .mirror, .clone => true,
        else => false,
    };
}

fn defOf(i: usize) *const core.UnitStats {
    return core.unit_defs[i].stats;
}

fn kindAt(i: usize) core.Kind {
    const k: core.Kind = @fromBackingInt(@intCast(i));
    return k;
}

fn next(rng: *u64) u64 {
    var x = rng.*;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    rng.* = x;
    return x *% 0x2545F4914F6CDD1D;
}

fn inDeck(out: []const core.Kind, n: usize, k: core.Kind) bool {
    for (out[0..n]) |d| {
        if (d == k) return true;
    }
    return false;
}

// a random card of this role that costs at most max_cost and is not in the deck yet
fn pickRole(rng: *u64, role: Role, out: []const core.Kind, n: usize, min_cost: u8, max_cost: u8) ?core.Kind {
    var chosen: ?core.Kind = null;
    var seen: u64 = 0;
    for (core.unit_defs, 0..) |d, i| {
        const k = kindAt(i);
        const s = d.stats;
        if (s.cost == 0 or s.cost < min_cost or s.cost > max_cost or banned(k) or inDeck(out, n, k)) continue;
        if (roleOf(s) != role) continue;
        seen += 1;
        if (next(rng) % seen == 0) chosen = k; // reservoir sampling: each candidate has the same chance
    }
    return chosen;
}

fn pickAny(rng: *u64, out: []const core.Kind, n: usize, max_cost: u8) core.Kind {
    var chosen: core.Kind = .knight;
    var seen: u64 = 0;
    for (core.unit_defs, 0..) |d, i| {
        const k = kindAt(i);
        const s = d.stats;
        if (s.cost == 0 or s.cost > max_cost or banned(k) or inDeck(out, n, k)) continue;
        const r = roleOf(s);
        if (r == .win or r == .siege or r == .spell) continue;
        seen += 1;
        if (next(rng) % seen == 0) chosen = k;
    }
    return chosen;
}

// A simple deck the way a person builds one: one win condition (always), a small spell, a defensive building or a
// second spell, two cards that shoot the air, a cheap cycle card, and fillers; the average cost stays near 4.
pub fn buildDeck(seed: u64, out: *[8]core.Kind) void {
    var rng: u64 = seed *% 0x9E3779B97F4A7C15 +% 0x1234567;
    if (rng == 0) rng = 1;
    var n: usize = 0;
    var cost: u32 = 0;

    // 1. the win condition; the more it costs the lighter the rest of the deck is
    const win = pickRole(&rng, .win, out, n, 2, 7) orelse pickRole(&rng, .win, out, n, 1, 8) orelse .hog_rider;
    out[n] = win;
    n += 1;
    cost += core.unit_defs[@backingInt(win)].stats.cost;
    const heavy_win = core.unit_defs[@backingInt(win)].stats.cost >= 5;

    // 2. a small spell
    if (pickRole(&rng, .spell, out, n, 1, 3)) |k| {
        out[n] = k;
        n += 1;
        cost += core.unit_defs[@backingInt(k)].stats.cost;
    }
    // 3. a defensive building (60 %) or a siege card with a cheap win condition, otherwise a second small unit
    const roll = next(&rng) % 10;
    if (roll < 6) {
        if (pickRole(&rng, .building, out, n, 3, 5)) |k| {
            out[n] = k;
            n += 1;
            cost += core.unit_defs[@backingInt(k)].stats.cost;
        }
    } else if (roll < 7 and !heavy_win) {
        if (pickRole(&rng, .siege, out, n, 4, 6)) |k| {
            out[n] = k;
            n += 1;
            cost += core.unit_defs[@backingInt(k)].stats.cost;
        }
    }
    // 4. two that shoot the air (not suicide spirits), the second a cheaper one when the win condition is heavy
    var airs: u8 = 0;
    while (airs < 2 and n < 8) : (airs += 1) {
        const cap: u8 = if (heavy_win and airs == 1) 4 else 5;
        if (pickRole(&rng, .air, out, n, 2, cap)) |k| {
            out[n] = k;
            n += 1;
            cost += core.unit_defs[@backingInt(k)].stats.cost;
        }
    }
    // 5. a cheap cycle card
    if (n < 8) {
        if (pickRole(&rng, .small, out, n, 1, 2)) |k| {
            out[n] = k;
            n += 1;
            cost += core.unit_defs[@backingInt(k)].stats.cost;
        }
    }
    // 6. fillers: a tank or support, the cap on the price goes down while the deck is expensive
    while (n < 8) {
        const left: u32 = @intCast(8 - n);
        // what a card may cost so that the whole deck stays near 4.0 on average (a bit of slack for the last ones)
        const budget: i64 = 4 * 8 + 1 - @as(i64, cost);
        var cap: i64 = @divTrunc(budget, @as(i64, @intCast(left)));
        if (cap > 6) cap = 6;
        if (cap < 2) cap = 2;
        const r = next(&rng) % 3;
        const picked: ?core.Kind = switch (r) {
            0 => pickRole(&rng, .tank, out, n, 2, @intCast(cap)),
            1 => pickRole(&rng, .support, out, n, 2, @intCast(cap)),
            else => pickRole(&rng, .small, out, n, 1, @intCast(cap)),
        };
        const k = picked orelse pickAny(&rng, out, n, @intCast(cap));
        out[n] = k;
        n += 1;
        cost += core.unit_defs[@backingInt(k)].stats.cost;
    }

    // shuffle; the opening hand (the first four) must not be all heavy or all the same kind
    var tries: u8 = 0;
    while (tries < 24) : (tries += 1) {
        var i: usize = 7;
        while (i > 0) : (i -= 1) {
            const j: usize = @intCast(next(&rng) % (i + 1));
            const t = out[i];
            out[i] = out[j];
            out[j] = t;
        }
        var hand_cost: u32 = 0;
        var spells: u8 = 0;
        for (out[0..4]) |k| {
            const s = core.unit_defs[@backingInt(k)].stats;
            hand_cost += s.cost;
            if (s.is_spell == 1) spells += 1;
        }
        if (hand_cost <= 16 and spells <= 1) break;
    }
}

// the bot's side gets its deck (call before core.snapshotInitial)
pub fn setupDeck(team: u8, seed: u64) void {
    var deck: [8]core.Kind = undefined;
    buildDeck(seed, &deck);
    core.queue[team] = deck;
}

// ---------------------------------------------------------------- the bot

const Bot = struct {
    next_tick: u64 = 0,
    rng: u64 = 1,
    lane: u8 = 0, // 0 = left lane, 1 = right lane
    seen_tick: u64 = 0, // when the current danger was first seen (the reaction time)
    seen: bool = false,
};

var bots = [2]Bot{ .{}, .{} };

pub fn reset(team: u8, seed: u64) void {
    bots[team] = .{ .rng = (seed *% 0x9E3779B97F4A7C15) | 1, .lane = @intCast(seed & 1), .next_tick = 60 };
}

fn fwd(team: u8) i32 {
    return if (team == 0) 1 else -1;
}

// the row next to the river on this team's side
fn bridgeRow(team: u8) i32 {
    return if (team == 0) @intCast(core.team0_last_y) else @intCast(core.team1_first_y);
}

fn rowBack(team: u8, depth: i32) i32 {
    return bridgeRow(team) - fwd(team) * depth;
}

fn laneX(lane: u8) i32 {
    return if (lane == 0) 3 else 14;
}

fn onOwnSide(team: u8, y: i64) bool {
    return if (team == 0) y < river_lo else y >= river_hi;
}

fn dpsOf(s: *const core.UnitStats) i64 {
    var d: i64 = s.damage;
    if (s.pellets > 0) d *= s.pellets;
    if (s.ramp_dmg3 > 0) d = @divTrunc(@as(i64, s.ramp_dmg3), 2);
    if (s.count > 1) d *= s.count;
    if (s.death_damage > 0) d += @divTrunc(@as(i64, s.death_damage), 2);
    const h: i64 = if (s.hit_ticks == 0) 20 else s.hit_ticks;
    return @divTrunc(d * 20, h);
}

fn hpOf(s: *const core.UnitStats) i64 {
    const n: i64 = if (s.count > 1) s.count else 1;
    return (@as(i64, s.hp) + @as(i64, s.shield)) * n;
}

/// how a card is played: by default straight into the core; jni.zig puts net.submit here (command log, delay, replay)
pub const PlaceFn = *const fn (core.Kind, u32, u32, u8) core.PlaceResult;

fn placeNow(k: core.Kind, x: u32, y: u32, team: u8) core.PlaceResult {
    return core.place(k, x, y, team);
}

pub var place_fn: PlaceFn = &placeNow;

fn tryPlace(k: core.Kind, tx: i32, ty: i32, team: u8) bool {
    const offs = [_][2]i32{
        .{ 0, 0 },  .{ 1, 0 },  .{ -1, 0 }, .{ 0, -fwd(team) }, .{ 0, fwd(team) }, .{ 2, 0 },  .{ -2, 0 },
        .{ 1, 1 },  .{ -1, 1 }, .{ 1, -1 }, .{ -1, -1 },        .{ 0, 2 },         .{ 0, -2 }, .{ 3, 0 },
        .{ -3, 0 }, .{ 2, 2 },  .{ -2, 2 },
    };
    for (offs) |o| {
        const x = tx + o[0];
        const y = ty + o[1];
        if (x < 0 or y < 0) continue;
        if (core.check(k, @intCast(x), @intCast(y), team) == .ok) {
            return place_fn(k, @intCast(x), @intCast(y), team) == .ok;
        }
    }
    return false;
}

fn nearestOwnTowerD2(team: u8, x: i64, y: i64) i64 {
    var best: i64 = std.math.maxInt(i64);
    for (core.towers) |t| {
        if (t.hp == 0 or t.team != team) continue;
        const dx = x - @as(i64, t.x);
        const dy = y - @as(i64, t.y);
        const d2 = dx * dx + dy * dy;
        if (d2 < best) best = d2;
    }
    return best;
}

const Threat = struct {
    n: u32 = 0,
    hp: i64 = 0,
    dps: i64 = 0,
    air: bool = false,
    heavy: bool = false,
    bldg: bool = false, // goes for buildings (hog, giant ...)
    swarm: u32 = 0,
    x: i64 = 0, // the one nearest to the bot's towers
    y: i64 = 0,
    cx: i64 = 0, // the middle of the whole group
    cy: i64 = 0,
    dist: i64 = std.math.maxInt(i64),
};

fn scanThreat(team: u8) Threat {
    var th = Threat{};
    var sx: i64 = 0;
    var sy: i64 = 0;
    for (core.units[0..core.unit_count]) |*u| {
        if (u.hp == 0 or u.team == team or u.stats.is_building == 1) continue;
        if (u.state == .invisible) continue; // the bot does not cheat: what it cannot see it does not answer
        const y: i64 = u.y;
        const x: i64 = u.x;
        // on its side, or already stepping on the bridge
        const near_river = if (team == 0) y < river_hi + 3 * T else y >= river_lo - 3 * T;
        if (!onOwnSide(team, y) and !near_river) continue;
        const d = nearestOwnTowerD2(team, x, y);
        if (d > 22400 * 22400) continue;
        th.n += 1;
        th.hp += @as(i64, u.hp) + @as(i64, u.shield);
        th.dps += dpsOf(u.stats);
        if (u.stats.fly == 1) th.air = true;
        if (u.stats.hp >= 1800 or u.stats.weight >= 3) th.heavy = true;
        if (u.stats.love_buildings == 1) th.bldg = true;
        if (u.stats.hp < 400) th.swarm += 1;
        sx += x;
        sy += y;
        if (d < th.dist) {
            th.dist = d;
            th.x = x;
            th.y = y;
        }
    }
    if (th.n > 0) {
        th.cx = @divTrunc(sx, @as(i64, th.n));
        th.cy = @divTrunc(sy, @as(i64, th.n));
    }
    return th;
}

// how much friendly hp is already round that spot (so the bot does not pile troops on a fight that is going fine)
fn friendlyHpNear(team: u8, x: i64, y: i64, r: i64) i64 {
    var hp: i64 = 0;
    for (core.units[0..core.unit_count]) |*u| {
        if (u.hp == 0 or u.team != team) continue;
        const dx = @as(i64, u.x) - x;
        const dy = @as(i64, u.y) - y;
        if (dx * dx + dy * dy <= r * r) hp += @as(i64, u.hp) + @as(i64, u.shield);
    }
    return hp;
}

// my most advanced ground troop that attacks buildings (what a support unit should walk behind)
fn myPush(team: u8) ?*core.Unit {
    var best: ?*core.Unit = null;
    var best_prog: i64 = -1;
    for (core.units[0..core.unit_count]) |*u| {
        if (u.hp == 0 or u.team != team or u.stats.is_building == 1) continue;
        if (u.stats.love_buildings == 0 and u.stats.hp < 1500) continue;
        const y: i64 = u.y;
        const prog: i64 = if (team == 0) y else 51200 - y;
        if (prog > best_prog) {
            best_prog = prog;
            best = u;
        }
    }
    return best;
}

fn enemyTower(team: u8, lane: u8) ?*core.Tower {
    const idx: usize = (if (team == 0) @as(usize, 0) else 2) + lane;
    const t = &core.towers[idx];
    if (t.hp == 0) return null;
    return t;
}

fn handKind(team: u8, i: usize) core.Kind {
    return core.queue[team][i];
}

fn statsOf(k: core.Kind) *const core.UnitStats {
    return core.unit_defs[@backingInt(k)].stats;
}

// ---- defence: the card of the hand that answers this threat best, or null
fn defendScore(s: *const core.UnitStats, th: Threat) i64 {
    const role = roleOf(s);
    if (role == .spell) {
        // a small damage spell against a swarm, nothing else
        if (s.rage_zone == 0 and s.damage > 0 and th.swarm >= 3 and th.n >= 3) return 900 - @as(i64, s.cost) * 100;
        return -1;
    }
    if (role == .siege) return -1;
    if (th.air and s.attack_air == 0) return -1;
    if (role == .win and !th.bldg and th.hp < 1500) return -1; // keep the win condition for attacking
    if (s.is_building == 1) {
        if (s.damage == 0 and s.spawn_unit == null and s.death_spawn == null) return -1;
        if (s.gen_elixir > 0) return -1;
    }
    const cost: i64 = @max(1, @as(i64, s.cost));
    var score: i64 = @divTrunc(dpsOf(s) * 6 + @divTrunc(hpOf(s), 3), cost);
    if (th.heavy) score += dpsOf(s) * 2; // against a tank: damage per elixir
    if (th.swarm >= 3 and (s.splash > 0 or s.chain > 0 or s.chain_hits > 0)) score += 500;
    if (th.bldg and s.is_building == 1) score += 700; // a building pulls a hog or a giant away from the tower
    if (th.bldg and s.is_building == 0 and role != .win) score += 80;
    if (s.hp < 300 and th.heavy) score -= 300;
    // do not answer 2 elixir of enemy with 6 of ours
    if (@as(i64, s.cost) * 450 > th.hp + 1500) score -= 250;
    return score;
}

fn defend(team: u8, b: *Bot, th: Threat) bool {
    var best_i: usize = 9;
    var best_s: i64 = 0;
    const el: i64 = core.elixir[team];
    for (0..4) |i| {
        const k = handKind(team, i);
        const s = statsOf(k);
        if (@as(i64, s.cost) > el) continue;
        const sc = defendScore(s, th);
        if (sc > best_s) {
            best_s = sc;
            best_i = i;
        }
    }
    if (best_i == 9) return false;
    const k = handKind(team, best_i);
    const s = statsOf(k);
    _ = b;
    const tx: i32 = @intCast(@divTrunc(th.x, T));
    const ty: i32 = @intCast(@divTrunc(th.y, T));
    const own_row = bridgeRow(team);
    switch (roleOf(s)) {
        .spell => return tryPlace(k, @intCast(@divTrunc(th.cx, T)), @intCast(@divTrunc(th.cy, T)), team),
        .building => {
            // between the lane and the middle, 4 tiles behind the river, so it pulls the attacker off the towers
            const bx: i32 = if (tx < 9) 6 else 12;
            return tryPlace(k, bx, rowBack(team, 4), team);
        },
        else => {
            // ranged: behind the tower line; melee: 2 tiles in front of the attacker
            const ranged = s.range >= 4000;
            const depth: i32 = if (ranged) 8 else 0;
            var row: i32 = ty - fwd(team) * 2;
            // never further forward than the bridge row, never further back than the king's row
            if (team == 0) {
                row = @min(row, own_row);
                row = @max(row, 3);
            } else {
                row = @max(row, own_row);
                row = @min(row, 28);
            }
            if (ranged) row = rowBack(team, depth);
            return tryPlace(k, tx, row, team);
        },
    }
}

// ---- attack
fn attack(team: u8, b: *Bot) bool {
    const el: i64 = core.elixir[team];
    const need: i64 = if (core.doubleElixir()) 6 else 7;
    // weaker enemy princess tower: that lane is the one to push
    const l0 = enemyTower(team, 0);
    const l1 = enemyTower(team, 1);
    if (l0 != null and l1 != null) {
        b.lane = if (l0.?.hp <= l1.?.hp) 0 else 1;
    } else if (l0 != null) {
        b.lane = 0;
    } else if (l1 != null) {
        b.lane = 1;
    }
    const lx = laneX(b.lane);
    const push = myPush(team);

    // 1. the win condition, once there is elixir to back it
    var i: usize = 0;
    while (i < 4) : (i += 1) {
        const k = handKind(team, i);
        const s = statsOf(k);
        const role = roleOf(s);
        if (role != .win) continue;
        if (push != null) continue; // one push at a time
        const heavy = s.hp >= 2000 or s.weight >= 3;
        const want: i64 = if (heavy) @as(i64, s.cost) + 1 else @as(i64, s.cost) + 3;
        if (el < @max(need, want)) continue;
        // heavy ones start behind the king so that the support can catch up, fast ones go to the bridge
        const row = if (heavy) rowBack(team, 11) else rowBack(team, 0);
        if (tryPlace(k, lx, row, team)) return true;
    }
    // 2. support behind the push
    if (push) |p| {
        var best_i: usize = 9;
        var best_s: i64 = 0;
        var j: usize = 0;
        while (j < 4) : (j += 1) {
            const s = statsOf(handKind(team, j));
            if (@as(i64, s.cost) > el - 1) continue;
            const role = roleOf(s);
            if (role == .win or role == .siege or role == .building) continue;
            if (role == .spell) {
                // rage over the push, zap is for defence
                if (s.rage_zone > 0 and el >= 6) {
                    best_i = j;
                    best_s = 10_000;
                }
                continue;
            }
            const sc = dpsOf(s) * 4 + @divTrunc(hpOf(s), 4) + (if (s.range >= 4000) @as(i64, 200) else 0);
            if (sc > best_s) {
                best_s = sc;
                best_i = j;
            }
        }
        if (best_i != 9) {
            const k = handKind(team, best_i);
            const s = statsOf(k);
            const px: i32 = @intCast(@divTrunc(@as(i64, p.x), T));
            const py: i32 = @intCast(@divTrunc(@as(i64, p.y), T));
            if (s.is_spell == 1) return tryPlace(k, px, py, team);
            // 3 tiles behind it, but on its own side of the river
            var row: i32 = py - fwd(team) * 3;
            if (team == 0) row = @min(row, bridgeRow(team)) else row = @max(row, bridgeRow(team));
            return tryPlace(k, px, row, team);
        }
    }
    // 3. a spell that finishes a tower or catches a group
    var q: usize = 0;
    while (q < 4) : (q += 1) {
        const k = handKind(team, q);
        const s = statsOf(k);
        if (s.is_spell == 0 or s.rage_zone > 0 or @as(i64, s.cost) > el) continue;
        for (0..2) |ln| {
            const t = enemyTower(team, @intCast(ln)) orelse continue;
            if (t.hp <= @as(u32, s.tower_damage) * 2 and t.hp > 0) {
                if (tryPlace(k, @intCast(@divTrunc(@as(i64, t.x), T)), @intCast(@divTrunc(@as(i64, t.y), T)), team)) return true;
            }
        }
    }
    // 4. a siege building at the river when it is quiet
    var m: usize = 0;
    while (m < 4) : (m += 1) {
        const k = handKind(team, m);
        const s = statsOf(k);
        if (roleOf(s) != .siege or el < @as(i64, s.cost) + 2) continue;
        if (tryPlace(k, 9, rowBack(team, 1), team)) return true;
    }
    // 5. do not sit on a full bar: play the cheapest card at the back of the lane (a cycle and a distraction)
    if (el >= 10) {
        var best_i: usize = 9;
        var best_c: u8 = 255;
        var z: usize = 0;
        while (z < 4) : (z += 1) {
            const s = statsOf(handKind(team, z));
            if (s.is_spell == 1 or s.is_building == 1) continue;
            if (s.cost < best_c) {
                best_c = s.cost;
                best_i = z;
            }
        }
        if (best_i != 9) return tryPlace(handKind(team, best_i), lx, rowBack(team, 6), team);
    }
    return false;
}

// one decision every 0.3 - 0.7 s; plays at most one card per decision
pub fn think(team: u8) void {
    const b = &bots[team];
    if (core.tick_no < b.next_tick) return;
    b.next_tick = core.tick_no + 6 + next(&b.rng) % 8;

    const th = scanThreat(team);
    if (th.n > 0 and th.dist < 18000 * 18000) {
        if (!b.seen) {
            b.seen = true;
            // reaction time: 0.5 - 1.5 s after it showed up
            b.seen_tick = core.tick_no + 10 + next(&b.rng) % 20;
        }
        if (core.tick_no < b.seen_tick) return;
        // the fight is already won: my own troops there carry more hp than the attackers
        if (friendlyHpNear(team, th.cx, th.cy, 6400) > @divTrunc(th.hp * 3, 2)) return;
        if (defend(team, b, th)) {
            b.next_tick = core.tick_no + 10 + next(&b.rng) % 10;
        }
        return;
    }
    b.seen = false;
    if (attack(team, b)) {
        b.next_tick = core.tick_no + 20 + next(&b.rng) % 20;
    }
}
