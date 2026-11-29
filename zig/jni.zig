// Android bridge: the game core stays in core.zig, Kotlin only calls these C-ABI functions.
// Every function takes/returns plain integers, so no JNIEnv access is needed.
// Kotlin side: package com.example.clash, `object Native { external fun ... }`.
const std = @import("std");
const core = @import("core.zig");

const J = ?*anyopaque;

var rng_state: u64 = 88172645463325252;
var bot_next: u64 = 40;
var bot_on: bool = true;

// splitmix64 finalizer: turns any seed (even 0 or a timestamp) into a well mixed state
fn mix64(v: u64) u64 {
    var z = v +% 0x9E3779B97F4A7C15;
    z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

fn seedRng(seed: u64) void {
    var z = mix64(seed);
    if (z == 0) z = 88172645463325252; // xorshift must not start at 0
    rng_state = z;
}

fn rndBelow(n: u64) u64 {
    var x = rng_state;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    rng_state = x;
    return x % n;
}

// same bot as cui.zig: plays a random card of team 1 every 2..5 seconds
fn botPlay() void {
    if (core.tick_no < bot_next) return;
    bot_next = core.tick_no + 40 + rndBelow(60);
    const slot: usize = @intCast(rndBelow(4));
    const kind = core.queue[1][slot];
    if (core.unit_defs[@intFromEnum(kind)].stats.is_spell == 1) {
        var n: u64 = 0;
        for (core.units[0..core.unit_count]) |*u| {
            if (u.team == 0) n += 1;
        }
        if (n == 0) return;
        var pick = rndBelow(n);
        for (core.units[0..core.unit_count]) |*u| {
            if (u.team != 0) continue;
            if (pick == 0) {
                _ = core.place(kind, u.x / core.units_tile, u.y / core.units_tile, 1);
                return;
            }
            pick -= 1;
        }
        return;
    }
    var tries: usize = 0;
    while (tries < 30) : (tries += 1) {
        const x: u32 = @intCast(rndBelow(18));
        const y: u32 = @intCast(core.team1_first_y + rndBelow(32 - core.team1_first_y));
        switch (core.place(kind, x, y, 1)) {
            .ok, .no_elixir => return,
            else => {},
        }
    }
}

// both players get 8 different random cards (partial Fisher-Yates over all cards)
fn shuffleDecks() void {
    for (0..2) |team| {
        var pool: [core.unit_defs.len]u8 = undefined;
        for (&pool, 0..) |*p, idx| p.* = @intCast(idx);
        var i: usize = 0;
        while (i < 8) : (i += 1) {
            const left: u64 = @intCast(pool.len - i);
            const j: usize = i + @as(usize, @intCast(rndBelow(left)));
            const tmp = pool[i];
            pool[i] = pool[j];
            pool[j] = tmp;
            core.queue[team][i] = @enumFromInt(pool[i]);
        }
    }
}

fn unitAt(i: i32) ?*core.Unit {
    if (i < 0 or @as(usize, @intCast(i)) >= core.unit_count) return null;
    return &core.units[@intCast(i)];
}

fn towerAt(i: i32) ?*core.Tower {
    if (i < 0 or i >= core.towers.len) return null;
    return &core.towers[@intCast(i)];
}

fn kindOf(u: *const core.Unit) i32 {
    for (core.unit_defs, 0..) |d, i| {
        if (d.stats == u.stats) return @intCast(i);
    }
    return -1;
}

// ---------------------------------------------------------------- game control

// seed comes from Kotlin (clock) so every launch deals different decks
export fn Java_com_example_clash_Native_boot(env: J, obj: J, seed: i64) void {
    _ = env;
    _ = obj;
    seedRng(@bitCast(seed));
    core.snapshotInitial();
    shuffleDecks();
}

export fn Java_com_example_clash_Native_reset(env: J, obj: J) void {
    _ = env;
    _ = obj;
    core.reset();
    shuffleDecks(); // new game, new decks (the generator just keeps running)
    bot_next = 40;
}

export fn Java_com_example_clash_Native_step(env: J, obj: J) void {
    _ = env;
    _ = obj;
    if (core.outcome() != .running) return;
    if (bot_on) botPlay();
    core.step();
}

// 0 ok, 1 bad position, 2 enemy side, 3 no elixir, 4 not in hand
export fn Java_com_example_clash_Native_place(env: J, obj: J, kind: i32, x: i32, y: i32) i32 {
    _ = env;
    _ = obj;
    if (kind < 0 or kind >= core.unit_defs.len or x < 0 or y < 0) return 1;
    const k: core.Kind = @enumFromInt(@as(u8, @intCast(kind)));
    return switch (core.place(k, @intCast(x), @intCast(y), 0)) {
        .ok => 0,
        .bad_position => 1,
        .enemy_side => 2,
        .no_elixir => 3,
        .not_in_hand => 4,
    };
}

// same codes as place(), but nothing is spent or spawned (elixir is not checked):
// 0 ok, 1 bad position, 2 enemy side, 4 not in hand
export fn Java_com_example_clash_Native_canPlace(env: J, obj: J, kind: i32, x: i32, y: i32) i32 {
    _ = env;
    _ = obj;
    if (kind < 0 or kind >= core.unit_defs.len or x < 0 or y < 0) return 1;
    const k: core.Kind = @enumFromInt(@as(u8, @intCast(kind)));
    return switch (core.check(k, @intCast(x), @intCast(y), 0)) {
        .ok => 0,
        .bad_position => 1,
        .enemy_side => 2,
        .no_elixir => 3,
        .not_in_hand => 4,
    };
}

// 1 if the player may deploy troops on this cell right now: own half plus the pocket
// behind the river next to a destroyed enemy princess tower. y = 0 is the player's back row.
export fn Java_com_example_clash_Native_deployCell(env: J, obj: J, x: i32, y: i32) i32 {
    _ = env;
    _ = obj;
    return if (core.canDeploy(0, x, y)) 1 else 0;
}

// 0 running, 1 win, 2 lose, 3 draw
export fn Java_com_example_clash_Native_outcome(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @intFromEnum(core.outcome());
}

export fn Java_com_example_clash_Native_secondsLeft(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @intCast(core.secondsLeft());
}

export fn Java_com_example_clash_Native_overtime(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return if (core.inOvertime()) 1 else 0;
}

export fn Java_com_example_clash_Native_doubleElixir(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return if (core.doubleElixir()) 1 else 0;
}

export fn Java_com_example_clash_Native_elixir(env: J, obj: J, team: i32) i32 {
    _ = env;
    _ = obj;
    if (team < 0 or team > 1) return 0;
    return core.elixir[@intCast(team)];
}

// ---------------------------------------------------------------- cards

// slot 0..3 = hand, 4 = next card
export fn Java_com_example_clash_Native_handKind(env: J, obj: J, slot: i32) i32 {
    _ = env;
    _ = obj;
    if (slot < 0 or slot > 4) return 0;
    return @intFromEnum(core.queue[0][@intCast(slot)]);
}

export fn Java_com_example_clash_Native_defCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return core.unit_defs.len;
}

export fn Java_com_example_clash_Native_defCost(env: J, obj: J, i: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or i >= core.unit_defs.len) return 0;
    return core.unit_defs[@intCast(i)].stats.cost;
}

export fn Java_com_example_clash_Native_defIsSpell(env: J, obj: J, i: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or i >= core.unit_defs.len) return 0;
    return core.unit_defs[@intCast(i)].stats.is_spell;
}

// footprint of a card in tiles: axis 0 = width (x), 1 = height (y)
export fn Java_com_example_clash_Native_defFootprint(env: J, obj: J, i: i32, axis: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or i >= core.unit_defs.len) return 1;
    const st = core.unit_defs[@intCast(i)].stats;
    return if (axis == 0) st.fw else st.fh;
}

export fn Java_com_example_clash_Native_defGlyph(env: J, obj: J, i: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or i >= core.unit_defs.len) return '?';
    return core.unit_defs[@intCast(i)].stats.glyph;
}

// ---------------------------------------------------------------- arena

// 0 empty, 1 tower, 2 river, 3 nothing, 4 bridge. row 0 = top of the screen.
export fn Java_com_example_clash_Native_cell(env: J, obj: J, row: i32, col: i32) i32 {
    _ = env;
    _ = obj;
    if (row < 0 or row >= 32 or col < 0 or col >= 18) return 3;
    return @intFromEnum(core.field[@intCast(row)][@intCast(col)]);
}

export fn Java_com_example_clash_Native_towerCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return core.towers.len;
}

// field: 0 x, 1 y, 2 half, 3 hp, 4 maxHp, 5 team, 6 king, 7 active, 8 frozen, 9 slowed
export fn Java_com_example_clash_Native_tower(env: J, obj: J, i: i32, field: i32) i32 {
    _ = env;
    _ = obj;
    const t = towerAt(i) orelse return 0;
    return switch (field) {
        0 => @intCast(t.x),
        1 => @intCast(t.y),
        2 => @intCast(t.half),
        3 => @intCast(t.hp),
        4 => @intCast(t.max_hp),
        5 => t.team,
        6 => if (t.king) 1 else 0,
        7 => if (t.active) 1 else 0,
        8 => if (t.stun > 0) 1 else 0,
        9 => if (t.slow > 0) 1 else 0,
        else => 0,
    };
}

export fn Java_com_example_clash_Native_unitCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @intCast(core.unit_count);
}

// field: 0 x, 1 y, 2 prevX, 3 prevY, 4 team, 5 hp, 6 maxHp, 7 shield, 8 maxShield,
//        9 glyph, 10 state, 11 size, 12 fly, 13 kind (-1 for helper units), 14 count in group (unused)
// state: 0 walk, 1 attack, 2 stun, 3 invulnerable, 4 invisible
// x/y are world units, 1600 per tile, y grows towards the top for team 0 (row = 31 - y / 1600)
export fn Java_com_example_clash_Native_unit(env: J, obj: J, i: i32, field: i32) i32 {
    _ = env;
    _ = obj;
    const u = unitAt(i) orelse return 0;
    return switch (field) {
        0 => @intCast(u.x),
        1 => @intCast(u.y),
        2 => @intCast(u.prev_x),
        3 => @intCast(u.prev_y),
        4 => u.team,
        5 => u.hp,
        6 => u.stats.hp,
        7 => u.shield,
        8 => u.stats.shield,
        9 => u.stats.glyph,
        10 => @intFromEnum(u.state),
        11 => u.stats.size,
        12 => u.stats.fly,
        13 => kindOf(u),
        14 => u.stats.is_building,
        15 => if (u.slow_ticks > 0) 1 else 0,
        // deploy token: ticks left while the placed card is still a see-through token, else 0
        16 => if (u.state == .invulnerable and u.deploy > 0) u.deploy else 0,
        17 => u.stats.deploy_time,
        else => 0,
    };
}

export fn Java_com_example_clash_Native_shotCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @intCast(core.shot_count);
}

// field: 0 x, 1 y, 2 team, 3 icy (1 if the shot slows: ice wizard)
export fn Java_com_example_clash_Native_shot(env: J, obj: J, i: i32, field: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or @as(usize, @intCast(i)) >= core.shot_count) return 0;
    const s = &core.shots[@intCast(i)];
    return switch (field) {
        0 => @intCast(s.x),
        1 => @intCast(s.y),
        2 => s.team,
        3 => if (s.src) |st| (if (st.slow > 0) @as(i32, 1) else 0) else 0,
        else => 0,
    };
}

export fn Java_com_example_clash_Native_projectileCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @intCast(core.projectile_count);
}

// field: 0 x, 1 y, 2 team (spell flying from the king tower to its target)
export fn Java_com_example_clash_Native_projectile(env: J, obj: J, i: i32, field: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or @as(usize, @intCast(i)) >= core.projectile_count) return 0;
    const p = &core.projectiles[@intCast(i)];
    const done: i64 = @as(i64, p.total) - @as(i64, p.left);
    const total: i64 = @max(1, p.total);
    return switch (field) {
        0 => @intCast(@as(i64, p.ox) + @divTrunc((@as(i64, p.tx) - @as(i64, p.ox)) * done, total)),
        1 => @intCast(@as(i64, p.oy) + @divTrunc((@as(i64, p.ty) - @as(i64, p.oy)) * done, total)),
        2 => p.team,
        else => 0,
    };
}
