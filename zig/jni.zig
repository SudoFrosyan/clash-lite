// Android bridge: the game core stays in core.zig, the network / rollback / replay layer in net.zig,
// Kotlin only calls these C-ABI functions.
// Every function takes/returns plain integers, so no JNIEnv access is needed.
// Kotlin side: package fol.royale, `object Native { external fun ... }`.
//
// VIEW: whoever plays sees themselves at the bottom, as team 0. The host really is team 0; for the client
// (team 1 in the core) everything that leaves this file is turned by 180 degrees (x, y, team, tower index,
// cells) and everything that comes in is turned back. Kotlin never sees the difference.
const core = @import("core.zig");
const net = @import("net.zig");
const ai = @import("ai.zig");

const J = ?*anyopaque;

const world_w: i64 = 18 * core.units_tile;
const world_h: i64 = 32 * core.units_tile;

// world position / team of the core -> what this phone shows
fn vx(x: i64) i32 {
    return @intCast(if (net.me == 1) world_w - x else x);
}

fn vy(y: i64) i32 {
    return @intCast(if (net.me == 1) world_h - y else y);
}

fn vteam(t: u8) i32 {
    return if (net.me == 1) 1 - @as(i32, t) else t;
}

// ---------------------------------------------------------------- bot
// Seeds are NOT made here: Kotlin passes fresh OS entropy (SecureRandom), nothing time based.
// Three independent streams, so seeing the bot play or your own deck tells nothing about the enemy deck:
// one stream per deck and one for the bot (ai.zig keeps its own state, seeded by ai.reset).
// The bot is ai.zig: it builds its deck (net.makeDeck -> ai.buildDeck) and plays through net.submit, so its cards
// are in the command log, land place_delay ticks later and are in the replay like the player's.
// (With a real server the shuffle happens on the server and the client never gets the enemy deck or any seed -
// only its own hand and the cards the enemy has already played.)

// against the bot. The three seeds come from Kotlin (SecureRandom): deck of the player, deck of the bot,
// bot behaviour. boot() also remembers the start state of the arena, it runs once per process.
export fn Java_fol_royale_Native_boot(env: J, obj: J, deck0: i64, deck1: i64, bot: i64) void {
    _ = env;
    _ = obj;
    core.snapshotInitial();
    ai.place_fn = &net.submit;
    net.startBot(@bitCast(deck0), @bitCast(deck1));
    ai.reset(1, @bitCast(bot));
}

// new game against the bot: restore the arena, deal new decks from the new seeds
export fn Java_fol_royale_Native_resetWith(env: J, obj: J, deck0: i64, deck1: i64, bot: i64) void {
    _ = env;
    _ = obj;
    ai.place_fn = &net.submit;
    net.startBot(@bitCast(deck0), @bitCast(deck1));
    ai.reset(1, @bitCast(bot));
}

// ---------------------------------------------------------------- game control

// one tick. Does nothing while a client still waits for the host, or after the match is over.
export fn Java_fol_royale_Native_step(env: J, obj: J) void {
    _ = env;
    _ = obj;
    if (net.mode == .bot and net.started and core.outcome() == .running) ai.think(1);
    net.step();
}

// 0 ok, 1 bad position, 2 enemy side, 3 no elixir, 4 not in hand, 5 not allowed now (replay, waiting)
// x, y: the cell you tapped, y = 0 is your back row. The card lands place_delay ticks later.
export fn Java_fol_royale_Native_place(env: J, obj: J, kind: i32, x: i32, y: i32) i32 {
    _ = env;
    _ = obj;
    if (kind < 0 or kind >= core.unit_defs.len or x < 0 or y < 0) return 1;
    if (net.mode == .replay or !net.started) return 5;
    const st = core.unit_defs[@intCast(kind)].stats;
    // client: turn the cell of the card's anchor by 180 degrees. An even size grows right / up from the
    // anchor, so the anchor of the turned footprint is not simply 17 - x
    var cx = x;
    var cy = y;
    if (net.me == 1) {
        const hw: i32 = @divTrunc(@as(i32, st.fw) - 1, 2);
        const hh: i32 = @divTrunc(@as(i32, st.fh) - 1, 2);
        cx = 18 - (x - hw) - @as(i32, st.fw) + hw;
        cy = 32 - (y - hh) - @as(i32, st.fh) + hh;
    }
    if (cx < 0 or cy < 0) return 1;
    const k: core.Kind = @fromBackingInt(@intCast(kind));
    return switch (net.submit(k, @intCast(cx), @intCast(cy), net.me)) {
        .ok => 0,
        .bad_position => 1,
        .enemy_side => 2,
        .no_elixir => 3,
        .not_in_hand => 4,
    };
}

// same codes as place(), but nothing is queued (elixir is not checked):
// 0 ok, 1 bad position, 2 enemy side, 4 not in hand
export fn Java_fol_royale_Native_canPlace(env: J, obj: J, kind: i32, x: i32, y: i32) i32 {
    _ = env;
    _ = obj;
    if (kind < 0 or kind >= core.unit_defs.len or x < 0 or y < 0) return 1;
    const st = core.unit_defs[@intCast(kind)].stats;
    var cx = x;
    var cy = y;
    if (net.me == 1) {
        const hw: i32 = @divTrunc(@as(i32, st.fw) - 1, 2);
        const hh: i32 = @divTrunc(@as(i32, st.fh) - 1, 2);
        cx = 18 - (x - hw) - @as(i32, st.fw) + hw;
        cy = 32 - (y - hh) - @as(i32, st.fh) + hh;
    }
    if (cx < 0 or cy < 0) return 1;
    const k: core.Kind = @fromBackingInt(@intCast(kind));
    return switch (core.check(k, @intCast(cx), @intCast(cy), net.me)) {
        .ok => 0,
        .bad_position => 1,
        .enemy_side => 2,
        .no_elixir => 3,
        .not_in_hand => 4,
    };
}

// 1 if you may deploy troops on this cell right now: own half plus the pocket
// behind the river next to a destroyed enemy princess tower. y = 0 is your back row.
export fn Java_fol_royale_Native_deployCell(env: J, obj: J, x: i32, y: i32) i32 {
    _ = env;
    _ = obj;
    const cx = if (net.me == 1) 17 - x else x;
    const cy = if (net.me == 1) 31 - y else y;
    return if (core.canDeploy(net.me, cx, cy)) 1 else 0;
}

// 0 running, 1 you won, 2 you lost, 3 draw
export fn Java_fol_royale_Native_outcome(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return switch (core.outcome()) {
        .running => 0,
        .win => if (net.me == 0) 1 else 2,
        .lose => if (net.me == 0) 2 else 1,
        .draw => 3,
    };
}

export fn Java_fol_royale_Native_secondsLeft(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @intCast(core.secondsLeft());
}

export fn Java_fol_royale_Native_overtime(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return if (core.inOvertime()) 1 else 0;
}

export fn Java_fol_royale_Native_doubleElixir(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return if (core.doubleElixir()) 1 else 0;
}

// team 0 = you, 1 = the enemy
export fn Java_fol_royale_Native_elixir(env: J, obj: J, team: i32) i32 {
    _ = env;
    _ = obj;
    if (team < 0 or team > 1) return 0;
    return core.elixir[if (net.me == 1) @as(usize, @intCast(1 - team)) else @as(usize, @intCast(team))];
}

// ---------------------------------------------------------------- network and replays
// Kotlin owns the socket: bytes from it go to netFeed (call it on the same thread as step), bytes to send
// are taken with netTx until it returns -1. See net.zig for the packets.

// your own deck for the next match (hosting, joining, through the server): netDeckClear, then netDeckPut for
// the 8 slots. Fewer than 8 good different cards = no deck of your own, a random one is dealt.
export fn Java_fol_royale_Native_netDeckClear(env: J, obj: J) void {
    _ = env;
    _ = obj;
    net.stageClear();
}

export fn Java_fol_royale_Native_netDeckPut(env: J, obj: J, slot: i32, kind: i32) void {
    _ = env;
    _ = obj;
    if (slot < 0 or slot > 7 or kind < 0 or kind > 254) return;
    net.stagePut(@intCast(slot), @intCast(kind));
}

// match through the lobby server (its START packet): team 0 / 1 and the seed; mirror = 1 when both play the staged deck
export fn Java_fol_royale_Native_netServer(env: J, obj: J, team: i32, seed: i64, mirror: i32) void {
    _ = env;
    _ = obj;
    net.startServer(if (team == 1) 1 else 0, @bitCast(seed), mirror != 0);
}

// the server refused my card (REJECT): take its see-through token away
export fn Java_fol_royale_Native_netReject(env: J, obj: J, kind: i32) void {
    _ = env;
    _ = obj;
    if (kind < 0 or kind > 255) return;
    net.reject(@intCast(kind));
}

// team of this phone in the common frame (host 0, client 1; through the server 0 or 1): replays are kept in this frame
export fn Java_fol_royale_Native_netTeam(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return net.me;
}

// host: the client has connected, the match starts as soon as it has sent its deck (seeds = SecureRandom)
export fn Java_fol_royale_Native_netHost(env: J, obj: J, seed0: i64, seed1: i64) void {
    _ = env;
    _ = obj;
    net.startHost(@bitCast(seed0), @bitCast(seed1));
}

// client: connected to the host, the match starts when the host's packet arrives (netState becomes 1)
export fn Java_fol_royale_Native_netJoin(env: J, obj: J) void {
    _ = env;
    _ = obj;
    net.startJoin();
}

export fn Java_fol_royale_Native_netFeed(env: J, obj: J, b: i32) void {
    _ = env;
    _ = obj;
    net.feed(@intCast(b & 0xFF));
}

export fn Java_fol_royale_Native_netTx(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return net.txPop();
}

// 0 waiting for the match to start (a host waits for the deck of the client), 1 running (always 1 against the bot)
export fn Java_fol_royale_Native_netState(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return if (net.started) 1 else 0;
}

// 0 bot, 1 host, 2 client, 3 replay, 4 through the server
export fn Java_fol_royale_Native_netMode(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @backingInt(net.mode);
}

// 1 if the two simulations may have drifted apart (a command came too late for the rollback window)
export fn Java_fol_royale_Native_netDesync(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return if (net.desynced) 1 else 0;
}

// "play again" pressed in a match against a player; the seeds are used if you are the host
export fn Java_fol_royale_Native_netAgain(env: J, obj: J, seed0: i64, seed1: i64) void {
    _ = env;
    _ = obj;
    net.voteAgain(@bitCast(seed0), @bitCast(seed1));
}

// the n of "Again n/2"
export fn Java_fol_royale_Native_againCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return net.againCount();
}

// cards you have placed that have not landed yet (the see-through tokens, only yours)
export fn Java_fol_royale_Native_pendingCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    var n: i32 = 0;
    // in a replay the whole log is loaded up front: those are not cards waiting to land, show none
    if (net.mode == .replay) return 0;
    for (net.log[0..net.log_len]) |c| {
        if (c.team == net.me and c.x != core.ab_x and c.tick >= core.tick_no) n += 1;
    }
    return n;
}

// field: 0 x, 1 y (world units of the middle of its footprint), 2 kind, 3 ticks left, 4 delay in total
export fn Java_fol_royale_Native_pending(env: J, obj: J, i: i32, field: i32) i32 {
    _ = env;
    _ = obj;
    var left = i;
    if (net.mode == .replay) return 0;
    for (net.log[0..net.log_len]) |c| {
        if (c.team != net.me or c.x == core.ab_x or c.tick < core.tick_no) continue;
        if (left > 0) {
            left -= 1;
            continue;
        }
        const st = core.unit_defs[@backingInt(c.kind)].stats;
        const x0: i64 = @as(i64, c.x) - @divTrunc(@as(i64, st.fw) - 1, 2);
        const y0: i64 = @as(i64, c.y) - @divTrunc(@as(i64, st.fh) - 1, 2);
        return switch (field) {
            0 => vx((2 * x0 + st.fw) * (core.units_tile / 2)),
            1 => vy((2 * y0 + st.fh) * (core.units_tile / 2)),
            2 => @backingInt(c.kind),
            3 => @intCast(c.tick - core.tick_no),
            4 => @intCast(net.place_delay),
            else => 0,
        };
    }
    return 0;
}

// ---------------------------------------------------------------- ability buttons (update 13 champions, update 16 heroes)
// The buttons: abilityKind(n) says which card of yours is the n-th one with a troop on the arena that has a button (-1 = no
// more; at most two, the hero places), abilityInfo(kind, field) the details, abilityPress(kind) presses it. The press lands
// 20 ticks later (like a card), the elixir is taken then.

// the n-th card of your deck whose button is on the arena, in the order of the card numbers (so a button does not jump to
// another place when the cards of the cycle change); -1 if there is none
export fn Java_fol_royale_Native_abilityKind(env: J, obj: J, n: i32) i32 {
    _ = env;
    _ = obj;
    if (!net.started or n < 0) return -1;
    var found: [8]i32 = undefined;
    var cnt: usize = 0;
    for (core.queue[net.me]) |k| {
        if (!core.hasButton(core.unit_defs[@backingInt(k)].stats)) continue;
        if (core.abilityWait(k, net.me) < 0) continue;
        found[cnt] = @backingInt(k);
        cnt += 1;
    }
    // small insertion sort
    var a: usize = 1;
    while (a < cnt) : (a += 1) {
        var b = a;
        while (b > 0 and found[b - 1] > found[b]) : (b -= 1) {
            const t = found[b];
            found[b] = found[b - 1];
            found[b - 1] = t;
        }
    }
    return if (@as(usize, @intCast(n)) < cnt) found[@intCast(n)] else -1;
}

// field: 0 elixir cost, 1 ticks of cooldown left, 2 cooldown in total, 3 ticks until my press lands (0 = none on its way),
// 4 ticks of the effect left (cloak) or of the delay before it, 5 souls (skeleton king), 6 1 when the button can be pressed
// right now, 7 1 when the ability is spent (a hero, the goblinstein: one use)
export fn Java_fol_royale_Native_abilityInfo(env: J, obj: J, kind: i32, field: i32) i32 {
    _ = env;
    _ = obj;
    if (kind < 0 or kind >= core.unit_defs.len) return 0;
    const k: core.Kind = @fromBackingInt(@intCast(kind));
    const st = core.unit_defs[@intCast(kind)].stats;
    const u = core.abilityUnit(k, net.me);
    return switch (field) {
        0 => st.ab_cost,
        1 => if (u) |q| @intCast(q.ab_cool) else 0,
        2 => @intCast(st.ab_cooldown),
        3 => @intCast(net.abilityPending(k)),
        4 => if (u) |q| @intCast(q.ab_left + q.ab_delay) else 0,
        5 => if (u) |q| q.souls else 0,
        6 => if (u != null and net.mode != .replay and core.outcome() == .running and net.abilityPending(k) == 0 and core.abilityWait(k, net.me) == 0 and core.elixir[net.me] >= st.ab_cost) 1 else 0,
        7 => if (u) |q| (if (q.ab_used) @as(i32, 1) else 0) else 0,
        else => 0,
    };
}

// 1 = the press is on its way, 0 = nothing happened
export fn Java_fol_royale_Native_abilityPress(env: J, obj: J, kind: i32) i32 {
    _ = env;
    _ = obj;
    if (kind < 0 or kind >= core.unit_defs.len) return 0;
    const k: core.Kind = @fromBackingInt(@intCast(kind));
    return if (net.submitAbility(k, net.me)) 1 else 0;
}

// the server refused the press of champion `kind`
export fn Java_fol_royale_Native_netRejectAbility(env: J, obj: J, kind: i32) void {
    _ = env;
    _ = obj;
    if (kind < 0 or kind > 255) return;
    net.rejectAbility(@intCast(kind));
}

// builds the replay file of this match from the command log; returns its length, read it with replayByte
export fn Java_fol_royale_Native_replayBuild(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @intCast(net.replayBuild());
}

export fn Java_fol_royale_Native_replayByte(env: J, obj: J, i: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0) return -1;
    return net.replayByte(@intCast(i));
}

// loading a file: replayClear, replayPut for every byte, replayPlay (1 = started, 0 = broken file)
export fn Java_fol_royale_Native_replayClear(env: J, obj: J) void {
    _ = env;
    _ = obj;
    net.replayClear();
}

export fn Java_fol_royale_Native_replayPut(env: J, obj: J, b: i32) void {
    _ = env;
    _ = obj;
    net.replayPut(@intCast(b & 0xFF));
}

export fn Java_fol_royale_Native_replayPlay(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return if (net.replayPlay()) 1 else 0;
}

// ---------------------------------------------------------------- cards

// slot 0..3 = hand, 4 = next card
export fn Java_fol_royale_Native_handKind(env: J, obj: J, slot: i32) i32 {
    _ = env;
    _ = obj;
    if (slot < 0 or slot > 4) return 0;
    return @backingInt(core.queue[net.me][@intCast(slot)]);
}

// the 8 cards of a deck, in the order they are queued (the caller sorts them): side 0 = yours, 1 = the enemy's
export fn Java_fol_royale_Native_deckKind(env: J, obj: J, side: i32, slot: i32) i32 {
    _ = env;
    _ = obj;
    if (slot < 0 or slot > 7 or side < 0 or side > 1) return 0;
    const team: usize = if (side == 0) net.me else 1 - net.me;
    return @backingInt(core.queue[team][@intCast(slot)]);
}

// puts a card into a deck (side 0 = yours, 1 = the enemy's): the deck builder and replays of matches with a chosen deck
export fn Java_fol_royale_Native_setDeck(env: J, obj: J, side: i32, slot: i32, kind: i32) void {
    _ = env;
    _ = obj;
    if (slot < 0 or slot > 7 or side < 0 or side > 1) return;
    if (kind < 0 or kind >= core.unit_defs.len) return;
    const team: usize = if (side == 0) net.me else 1 - net.me;
    core.queue[team][@intCast(slot)] = @fromBackingInt(@intCast(kind));
}

export fn Java_fol_royale_Native_defCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return core.unit_defs.len;
}

export fn Java_fol_royale_Native_defCost(env: J, obj: J, i: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or i >= core.unit_defs.len) return 0;
    return core.unit_defs[@intCast(i)].stats.cost;
}

/// 0 = not an evolution card; 1 = the next play is evolved; n>1 = plays left before that
export fn Java_fol_royale_Native_evoLeft(env: J, obj: J, i: i32, team: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or i >= core.unit_defs.len or team < 0 or team > 1) return 0;
    return core.evoLeft(@enumFromInt(@as(u8, @intCast(i))), @intCast(team));
}

/// plays already made in the current evolution cycle
export fn Java_fol_royale_Native_evoDone(env: J, obj: J, i: i32, team: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or i >= core.unit_defs.len or team < 0 or team > 1) return 0;
    return core.evo_plays[@intCast(team)][@intCast(i)];
}

export fn Java_fol_royale_Native_defIsSpell(env: J, obj: J, i: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or i >= core.unit_defs.len) return 0;
    return core.unit_defs[@intCast(i)].stats.is_spell;
}

// footprint of a card in tiles: axis 0 = width (x), 1 = height (y)
export fn Java_fol_royale_Native_defFootprint(env: J, obj: J, i: i32, axis: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or i >= core.unit_defs.len) return 1;
    const st = core.unit_defs[@intCast(i)].stats;
    return if (axis == 0) st.fw else st.fh;
}

// 1 if the card may be played on any cell of the arena (miner), not only on your half
export fn Java_fol_royale_Native_defAnywhere(env: J, obj: J, i: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or i >= core.unit_defs.len) return 0;
    return if (core.unit_defs[@intCast(i)].stats.dig_ticks > 0) 1 else 0;
}

// ---------------------------------------------------------------- arena

// 0 empty, 1 tower, 2 river, 3 nothing, 4 bridge. row 0 = top of the screen.
export fn Java_fol_royale_Native_cell(env: J, obj: J, row: i32, col: i32) i32 {
    _ = env;
    _ = obj;
    if (row < 0 or row >= 32 or col < 0 or col >= 18) return 3;
    const r: usize = @intCast(if (net.me == 1) 31 - row else row);
    const c: usize = @intCast(if (net.me == 1) 17 - col else col);
    return @backingInt(core.field[r][c]);
}

export fn Java_fol_royale_Native_towerCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return core.towers.len;
}

// field: 0 x, 1 y, 2 half, 3 hp, 4 maxHp, 5 team, 6 king, 7 active, 8 frozen, 9 slowed
export fn Java_fol_royale_Native_tower(env: J, obj: J, i: i32, field: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or i >= core.towers.len) return 0;
    // the tower that stands where this tower is in the turned view
    const turned = [6]usize{ 3, 2, 1, 0, 5, 4 };
    const t = &core.towers[if (net.me == 1) turned[@intCast(i)] else @as(usize, @intCast(i))];
    return switch (field) {
        0 => vx(t.x),
        1 => vy(t.y),
        2 => @intCast(t.half),
        3 => @intCast(t.hp),
        4 => @intCast(t.max_hp),
        5 => vteam(t.team),
        6 => if (t.king) 1 else 0,
        7 => if (t.active) 1 else 0,
        8 => if (t.stun > 0) 1 else 0,
        9 => if (t.slow > 0) 1 else 0,
        else => 0,
    };
}

export fn Java_fol_royale_Native_unitCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @intCast(core.unit_count);
}

// field: 0 x, 1 y, 2 prevX, 3 prevY, 4 team, 5 hp, 6 maxHp, 7 shield, 8 maxShield,
//        9 unused, 10 state, 11 size, 12 fly, 13 kind (-1 for helper units), 14 isBuilding, 15 slowed,
//        16 beam: 0 none, 1..3 = damage stage of the beam it burns on its target (inferno dragon),
//        17 / 19 x / y of the beam's target, 20 1 while a miner digs (it is not on the field yet),
//        18 card whose picture is drawn for this unit (goblin gang -> goblins), -1 = none
// state: 0 walk, 1 attack, 2 stun, 3 invulnerable, 4 invisible, 5 crouching before a spirit's jump / the bandit's dash
// x/y are world units, 1600 per tile, y grows towards the top (row = 31 - y / 1600), team 0 = you
fn beamStage(u: *const core.Unit) i32 {
    if (!u.has_tgt or u.stats.ramp_dmg2 == 0 or u.stats.champ != 0) return 0; // the miner's blows are not a beam
    const per: u16 = @max(1, @as(u16, u.stats.ramp_stage_ticks));
    const stage: u16 = @min(u.ramp_ticks / per, 2);
    return @as(i32, stage) + 1;
}

export fn Java_fol_royale_Native_unit(env: J, obj: J, i: i32, field: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or @as(usize, @intCast(i)) >= core.unit_count) return 0;
    const u = &core.units[@intCast(i)];
    return switch (field) {
        0 => vx(u.x),
        1 => vy(u.y),
        2 => vx(u.prev_x),
        3 => vy(u.prev_y),
        4 => vteam(u.team),
        5 => u.hp,
        6 => u.stats.hp,
        7 => u.shield,
        8 => u.stats.shield,
        // the cloaked queen counts as invisible: the enemy does not see her, you see her see-through
        10 => if (u.pre_wind > 0) 5 else if (u.stats.champ == core.CH_QUEEN and u.ab_left > 0) 4 else @backingInt(u.state),
        11 => u.stats.size,
        12 => u.stats.fly,
        14 => u.stats.is_building,
        15 => if (u.slow_ticks > 0) 1 else 0,
        16 => beamStage(u),
        17 => vx(@intCast(u.tgt_x)),
        19 => vy(@intCast(u.tgt_y)),
        20 => if (u.stats.dig_ticks > 0 and u.deploy > 0) 1 else 0,
        // only for drawing: 21 id, 22 ticks until its next hit, 23 ticks between hits, 24 id of the unit it is hitting (0 = none / a tower),
        // 25 splash radius, 26 1 while raging
        21 => @intCast(u.id),
        22 => u.atk_cd,
        23 => u.stats.hit_ticks,
        24 => @intCast(u.lock_id),
        25 => u.stats.splash,
        26 => if (u.rage) 1 else 0,
        13, 18 => blk: {
            const base = if (field == 18) (u.stats.icon orelse u.stats) else u.stats;
            const st = pictureOf(base);
            for (core.unit_defs, 0..) |d, k| {
                if (d.stats == st) break :blk @as(i32, @intCast(k));
            }
            break :blk -1;
        },
        else => 0,
    };
}

export fn Java_fol_royale_Native_shotCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @intCast(core.shot_count);
}

// helper units whose card points back at them (an icon would make the two declarations depend on each other) get
// the picture of that card here: the cart's building form, the goblinstein's monster, the lava hound's pups
fn pictureOf(base: *const core.UnitStats) *const core.UnitStats {
    if (base == &core.cannon_cart_building) return &core.cannon_cart;
    if (base == &core.goblinstein_monster) return &core.goblinstein;
    if (base == &core.lava_pup) return &core.lava_hound;
    if (base == &core.wall_runner) return &core.wall_breakers_evolution;
    return base;
}

// index of the card whose picture / look stands for these stats (goblin gang -> goblins, cannon cart building -> cart), -1 if none
fn cardOf(stats: *const core.UnitStats) i32 {
    const base = stats.icon orelse stats;
    const st = pictureOf(base);
    for (core.unit_defs, 0..) |d, k| {
        if (d.stats == st) return @intCast(k);
    }
    return -1;
}

// field: 0 x, 1 y, 2 team, 3 icy (1 if the shot slows: ice wizard),
//        4 card that fired it (-1 = a tower or a helper unit), 5 / 6 where it started, 7 / 8 where it is going, 9 1 = fired by a tower
export fn Java_fol_royale_Native_shot(env: J, obj: J, i: i32, field: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or @as(usize, @intCast(i)) >= core.shot_count) return 0;
    const s = &core.shots[@intCast(i)];
    return switch (field) {
        0 => vx(s.x),
        1 => vy(s.y),
        2 => vteam(s.team),
        3 => if (s.src) |st| (if (st.slow > 0) @as(i32, 1) else 0) else 0,
        4 => if (s.src) |st| cardOf(st) else -1,
        5 => vx(s.ox),
        6 => vy(s.oy),
        7 => vx(s.tx),
        8 => vy(s.ty),
        9 => if (s.src == null) 1 else 0,
        else => 0,
    };
}

export fn Java_fol_royale_Native_blastCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @intCast(core.blast_count);
}

// bombs lying on the ground that go off later (balloon): 0 x, 1 y, 2 team, 3 ticks left, 4 delay in total, 5 radius
export fn Java_fol_royale_Native_blast(env: J, obj: J, i: i32, field: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or @as(usize, @intCast(i)) >= core.blast_count) return 0;
    const b = &core.blasts[@intCast(i)];
    return switch (field) {
        0 => vx(b.x),
        1 => vy(b.y),
        2 => vteam(b.team),
        3 => b.left,
        4 => b.total,
        5 => @intCast(b.r),
        else => 0,
    };
}

export fn Java_fol_royale_Native_rageCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @intCast(core.rage_count);
}

// rage zones left by dead lumberjacks: 0 x, 1 y, 2 team, 3 ticks left, 4 ticks in total, 5 radius
export fn Java_fol_royale_Native_rage(env: J, obj: J, i: i32, field: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or @as(usize, @intCast(i)) >= core.rage_count) return 0;
    const z = &core.rages[@intCast(i)];
    return switch (field) {
        0 => vx(z.x),
        1 => vy(z.y),
        2 => vteam(z.team),
        3 => z.left,
        4 => z.total,
        5 => @intCast(z.r),
        else => 0,
    };
}

export fn Java_fol_royale_Native_zoneCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @intCast(core.zone_count);
}

// spells that are still at work on the ground (arrows, poison, tornado, graveyard ...): 0 x, 1 y, 2 team, 3 ticks left,
// 4 ticks in total, 5 radius, 6 card (index in the card list), 7 mechanic (core SP_*), 8 ticks until it starts working
export fn Java_fol_royale_Native_zone(env: J, obj: J, i: i32, field: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or @as(usize, @intCast(i)) >= core.zone_count) return 0;
    const z = &core.zones[@intCast(i)];
    return switch (field) {
        0 => vx(z.x),
        1 => vy(z.y),
        2 => vteam(z.team),
        3 => z.left,
        4 => z.total,
        5 => @intCast(z.r),
        6 => z.card,
        7 => z.spell,
        8 => z.wait,
        else => 0,
    };
}

export fn Java_fol_royale_Native_projectileCount(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @intCast(core.projectile_count);
}

// field: 0 x, 1 y, 2 team (spell flying from the king tower to its target), 3 card, 4 / 5 where it started, 6 / 7 where it lands
export fn Java_fol_royale_Native_projectile(env: J, obj: J, i: i32, field: i32) i32 {
    _ = env;
    _ = obj;
    if (i < 0 or @as(usize, @intCast(i)) >= core.projectile_count) return 0;
    const p = &core.projectiles[@intCast(i)];
    const done: i64 = @as(i64, p.total) - @as(i64, p.left);
    const total: i64 = @max(1, p.total);
    return switch (field) {
        0 => vx(@as(i64, p.ox) + @divTrunc((@as(i64, p.tx) - @as(i64, p.ox)) * done, total)),
        1 => vy(@as(i64, p.oy) + @divTrunc((@as(i64, p.ty) - @as(i64, p.oy)) * done, total)),
        2 => vteam(p.team),
        3 => @intCast(@backingInt(p.kind)),
        4 => vx(@as(i64, p.ox)),
        5 => vy(@as(i64, p.oy)),
        6 => vx(@as(i64, p.tx)),
        7 => vy(@as(i64, p.ty)),
        else => 0,
    };
}

// 0..1000: how full the next elixir drop is (the bar on screen moves smoothly instead of in steps)
export fn Java_fol_royale_Native_elixirProgress(env: J, obj: J) i32 {
    _ = env;
    _ = obj;
    return @intCast(core.elixirProgress(net.me));
}
