//! Multiplayer, rollback and replays on top of core.zig. No JNI and no sockets in here: Kotlin moves
//! the bytes (txPop / feed), everything else happens in this file.
//!
//! One deterministic simulation runs on both phones. The only thing sent is "card K on cell (x, y), it
//! lands at tick T". Both sides keep the same command log sorted by (tick, team). A command that arrives
//! for a tick that was already simulated rolls the simulation back to the snapshot of that tick and
//! simulates again up to the tick where it was, so both phones end in the same state.
//!
//! Frame: team 0 plays from the bottom, team 1 from the top. The host is team 0, the client is team 1
//! (jni.zig turns the view by 180 degrees for the client, so everybody sees themselves at the bottom).
//! Packets carry cells of this common frame; the sender's team is implied (it is the other side).
//!
//! Wire format (all in bytes, the first byte is always checked before anything else is read):
//!   0xFC 0x00 kind x y tick(u32 LE)    card placed: kind = core.Kind, tick = tick where it lands
//!                                      x = 255 (core.ab_x) and y = 0: not a card, the button of the ability of champion `kind`
//!                                      (update 13). It lands at `tick` like a card and core.useAbility works it.
//!   0xFC 0x01 seed0 (8 bytes) seed1 (8) deck0 (8) deck1 (8)
//!                                      host -> client: a match starts. The seeds (little endian) are kept for the replay,
//!                                      deck0 / deck1 are the final queues of team 0 / team 1 (8 Kind bytes each)
//!   0xFC 0x02                          "play again" vote
//!   0xFC 0x03 has card[8]              client -> host, right after connecting: the client's own deck (has = 1) or has = 0
//!                                      (then the host deals it a random deck). The host starts the match when it has it.
//!
//! Playing through the lobby server (server.zig) is mode .server: Kotlin turns the server's packets into the ones above
//! (FC 24 -> FC 00 and back FC 00 -> FC 14), the server keeps the enemy deck secret, so the first time the enemy plays a
//! card that is not in the (made up) enemy hand the card is adopted into it (see adopt).
//!
//! A card you place shows as a see-through token for place_delay ticks, only for you (enemy does not see
//! it). The command is stamped now + place_delay; at that tick it lands on BOTH sides as a normal unit.
//! The delay is what gives the packet time to cross the network before its tick is reached.

const std = @import("std");
const core = @import("core.zig");
const ai = @import("ai.zig");

pub const magic: u8 = 0xFC;
pub const t_place: u8 = 0x00;
pub const t_seed: u8 = 0x01;
pub const t_again: u8 = 0x02;
pub const t_deck: u8 = 0x03;
const place_len = 9;
const seed_len = 34;
const deck_len = 11;

pub const place_delay: u64 = core.deploy_ticks;

pub const Mode = enum { bot, host, client, replay, server };
pub var mode: Mode = .bot;
/// team of this phone in the common frame
pub var me: u8 = 0;
/// false while a client waits for the host to start the match
pub var started: bool = true;
/// a command arrived that is older than the rollback window: the two sims may differ now
pub var desynced: bool = false;

// ---------------------------------------------------------------- commands

pub const Cmd = struct { tick: u64, kind: core.Kind, x: u8, y: u8, team: u8 };

const max_log = 2048;
pub var log: [max_log]Cmd = undefined;
pub var log_len: usize = 0;

// start of every simulated tick is saved here (ring), 128 ticks = 6.4 s of rollback window
const ring_len = 128;
var ring: [ring_len]core.Snapshot = undefined;
var ring_tick: [ring_len]u64 = @splat(std.math.maxInt(u64));

var match_seed = [2]u64{ 0, 0 };

/// splitmix64 finalizer spreads a seed over all 64 bits; the xorshift stream must not start at 0
pub fn streamFrom(seed: u64) u64 {
    var z = seed +% 0x9E3779B97F4A7C15;
    z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
    z ^= z >> 31;
    return if (z == 0) 88172645463325252 else z;
}

/// xorshift64 step on the given stream, result in 0..n-1
pub fn nextBelow(state: *u64, n: u64) u64 {
    var x = state.*;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    state.* = x;
    return x % n;
}

// ---------------------------------------------------------------- byte queues

var tx: [512]u8 = undefined;
var tx_head: usize = 0;
var tx_len: usize = 0;
var rx: [seed_len]u8 = undefined;
var rx_len: usize = 0;

fn txPush(b: u8) void {
    if (tx_len == tx.len) return;
    tx[(tx_head + tx_len) % tx.len] = b;
    tx_len += 1;
}

/// next byte to put on the socket, -1 when there is nothing to send
pub fn txPop() i32 {
    if (tx_len == 0) return -1;
    const b = tx[tx_head];
    tx_head = (tx_head + 1) % tx.len;
    tx_len -= 1;
    return b;
}

// ---------------------------------------------------------------- decks

/// a deck is good when it holds 8 different cards that can be played (no helper units)
pub fn validDeck(d: *const [8]u8) bool {
    for (0..8) |i| {
        if (d[i] >= core.unit_defs.len) return false;
        if (core.unit_defs[d[i]].stats.cost == 0) return false;
        for (0..i) |j| {
            if (d[j] == d[i]) return false;
        }
    }
    return true;
}

/// The deck of one player. A deck of your own (8 different Kind values) keeps its cards, only the order comes from
/// the seed; without one (or a broken one) the deck is a sensible random deck built from the seed (ai.buildDeck).
/// Also used by server.zig.
pub fn makeDeck(seed: u64, own: ?*const [8]u8) [8]core.Kind {
    var out: [8]core.Kind = undefined;
    if (own) |d| {
        if (validDeck(d)) {
            var idx: [8]u8 = undefined;
            for (0..8) |i| idx[i] = d[i];
            var st = streamFrom(seed);
            var i: usize = 7;
            while (i > 0) : (i -= 1) {
                const j: usize = @intCast(nextBelow(&st, i + 1));
                const t = idx[i];
                idx[i] = idx[j];
                idx[j] = t;
            }
            for (0..8) |k| out[k] = @fromBackingInt(idx[k]);
            return out;
        }
    }
    ai.buildDeck(seed, &out);
    return out;
}

/// the deck of this phone, put there by Kotlin before hosting / joining / a match through the server.
/// Less than 8 good cards = no deck of your own (the match deals a random one).
var stage_deck: [8]u8 = @splat(0xFF);

pub fn stageClear() void {
    stage_deck = @splat(0xFF);
}

pub fn stagePut(slot: usize, kind: u8) void {
    if (slot < 8) stage_deck[slot] = kind;
}

fn stagePtr() ?*const [8]u8 {
    return if (validDeck(&stage_deck)) &stage_deck else null;
}

// ---------------------------------------------------------------- match start

var again_me = false;
var again_opp = false;
var again_seed = [2]u64{ 0, 0 };

/// host: the deck of the client (it sends it first thing), and the seeds waiting for it
var peer_deck: [8]u8 = @splat(0xFF);
var peer_has = false;
var host_wait = false;
var host_seed = [2]u64{ 0, 0 };
/// server match with a deck of your own: the enemy deck is not known here
var foe_unknown = false;

fn startMatch(new_mode: Mode, my_team: u8, seed0: u64, seed1: u64) void {
    core.reset();
    mode = new_mode;
    me = my_team;
    match_seed = .{ seed0, seed1 };
    // each team gets a deck from its own stream
    for (0..2) |team| core.queue[team] = makeDeck(match_seed[team], null);
    log_len = 0;
    @memset(&ring_tick, std.math.maxInt(u64));
    desynced = false;
    again_me = false;
    again_opp = false;
    rx_len = 0;
    tx_len = 0;
    started = true;
    host_wait = false;
    foe_unknown = false;
}

/// against the bot: deck seeds from Kotlin (OS entropy), the bot's own stream is made in jni.zig.
/// Both decks are sensible random decks; Kotlin puts the player's own deck over its side with setDeck.
pub fn startBot(seed0: u64, seed1: u64) void {
    startMatch(.bot, 0, seed0, seed1);
}

/// host: a client has connected. The match starts as soon as the client's deck is here (it is sent first thing).
pub fn startHost(seed0: u64, seed1: u64) void {
    core.reset();
    mode = .host;
    me = 0;
    started = false;
    log_len = 0;
    desynced = false;
    again_me = false;
    again_opp = false;
    rx_len = 0;
    tx_len = 0;
    peer_has = false;
    host_seed = .{ seed0, seed1 };
    host_wait = true;
}

/// the host has everything: both decks, both seeds. Tells the client.
fn beginHost() void {
    const s0 = host_seed[0];
    const s1 = host_seed[1];
    startMatch(.host, 0, s0, s1);
    core.queue[0] = makeDeck(s0, stagePtr());
    core.queue[1] = makeDeck(s1, if (peer_has) &peer_deck else null);
    txPush(magic);
    txPush(t_seed);
    for (0..2) |w| {
        for (0..8) |b| txPush(@truncate(match_seed[w] >> @intCast(8 * b)));
    }
    for (0..2) |team| {
        for (0..8) |k| txPush(@backingInt(core.queue[team][k]));
    }
}

/// client: connected, nothing runs until the host's 0xFC 0x01 packet arrives. Sends its own deck.
pub fn startJoin() void {
    mode = .client;
    me = 1;
    started = false;
    log_len = 0;
    again_me = false;
    again_opp = false;
    rx_len = 0;
    tx_len = 0;
    txPush(magic);
    txPush(t_deck);
    if (stagePtr()) |d| {
        txPush(1);
        for (0..8) |k| txPush(d[k]);
    } else {
        txPush(0);
        for (0..8) |_| txPush(0xFF);
    }
}

/// through the lobby server: `team` and `seed` come from its START packet. With `mirror` both teams play the staged
/// deck (the draft result) with the same seed, so both queues are the same. Otherwise only your own queue is real:
/// the enemy gets a made up one and its real cards are adopted when they are played.
pub fn startServer(team: u8, seed: u64, mirror: bool) void {
    startMatch(.server, team, seed, seed ^ 0x5DEECE66D1234567);
    if (mirror) {
        const d = makeDeck(seed, stagePtr());
        core.queue[0] = d;
        core.queue[1] = d;
    } else {
        core.queue[team] = makeDeck(seed, stagePtr());
        core.queue[1 - team] = makeDeck(match_seed[1], null);
        foe_unknown = true;
    }
}

// ---------------------------------------------------------------- simulation

/// the enemy's card is not in the hand we made up for it (server match) or the replay has no decks: put it there
fn adopt(kind: core.Kind, team: u8) void {
    const q = &core.queue[team];
    for (q[0..4]) |k| {
        if (k == kind) return;
    }
    var from: usize = 4;
    while (from < 8) : (from += 1) {
        if (q[from] == kind) break;
    }
    if (from == 8) {
        q[0] = kind;
        return;
    }
    const t = q[0];
    q[0] = q[from];
    q[from] = t;
}

fn adopts(team: u8) bool {
    return mode == .replay or (mode == .server and foe_unknown and team != me);
}

/// one live tick (also used to catch up after a rollback): save the start state, land the commands
/// of this tick (team 0 first, the log is sorted), advance the core
pub fn step() void {
    if (!started or core.outcome() != .running) return;
    const i: usize = @intCast(core.tick_no % ring_len);
    core.save(&ring[i]);
    ring_tick[i] = core.tick_no;
    for (log[0..log_len]) |c| {
        if (c.tick > core.tick_no) break;
        if (c.tick == core.tick_no) {
            if (c.x == core.ab_x) {
                _ = core.useAbility(c.kind, c.team);
            } else {
                if (adopts(c.team)) adopt(c.kind, c.team);
                _ = core.place(c.kind, c.x, c.y, c.team);
            }
        }
    }
    core.step();
}

fn insert(c: Cmd) bool {
    if (log_len == log.len) return false;
    var i = log_len;
    while (i > 0 and (log[i - 1].tick > c.tick or (log[i - 1].tick == c.tick and log[i - 1].team > c.team))) : (i -= 1) {
        log[i] = log[i - 1];
    }
    log[i] = c;
    log_len += 1;
    return true;
}

/// something changed at `tick` that was already simulated: back to the start of that tick and simulate again up to
/// where we were (the ticks of the real clock go on in Kotlin meanwhile)
fn resimFrom(tick: u64) void {
    const now = core.tick_no;
    if (tick >= now) return;
    const i: usize = @intCast(tick % ring_len);
    if (now - tick >= ring_len or ring_tick[i] != tick) {
        desynced = true;
        return;
    }
    core.load(&ring[i]);
    while (core.tick_no < now and core.outcome() == .running) step();
}

fn online() bool {
    return mode == .host or mode == .client or mode == .server;
}

/// a card placed by `team` (the player, or the bot). Checked now, the unit lands place_delay ticks later.
/// Elixir and hand are only touched when it lands, so cards that are still on their way are counted here:
/// the same card cannot be queued twice and the elixir of everything queued must be there.
pub fn submit(kind: core.Kind, x: u32, y: u32, team: u8) core.PlaceResult {
    const res = core.check(kind, x, y, team);
    if (res != .ok) return res;
    var reserved: u16 = 0;
    for (log[0..log_len]) |c| {
        if (c.team != team or c.tick < core.tick_no) continue;
        if (c.x == core.ab_x) {
            reserved += core.unit_defs[@backingInt(c.kind)].stats.ab_cost;
            continue;
        }
        if (c.kind == kind) return .not_in_hand;
        reserved += core.unit_defs[@backingInt(c.kind)].stats.cost;
    }
    if (core.elixir[team] < reserved + core.unit_defs[@backingInt(kind)].stats.cost) return .no_elixir;
    const tick = core.tick_no + place_delay;
    if (!insert(.{ .tick = tick, .kind = kind, .x = @intCast(x), .y = @intCast(y), .team = team })) return .bad_position;
    if (online() and team == me) {
        txPush(magic);
        txPush(t_place);
        txPush(@backingInt(kind));
        txPush(@intCast(x));
        txPush(@intCast(y));
        for (0..4) |b| txPush(@truncate(tick >> @intCast(8 * b)));
    }
    return .ok;
}

/// the button of the champion / hero `kind` pressed by `team`. Checked now, it lands place_delay ticks later (20 ticks, like a
/// card); the elixir is taken when it lands, here the elixir of everything queued is only counted.
/// false = nothing queued (no such champion or hero on the arena, cooling down or spent, one press already on its way, not enough elixir)
pub fn submitAbility(kind: core.Kind, team: u8) bool {
    if (team > 1 or mode == .replay or !started) return false;
    const st = core.unit_defs[@backingInt(kind)].stats;
    if (!core.hasButton(st)) return false;
    if (core.abilityWait(kind, team) != 0) return false;
    var reserved: u16 = 0;
    for (log[0..log_len]) |c| {
        if (c.team != team or c.tick < core.tick_no) continue;
        if (c.x == core.ab_x) {
            if (c.kind == kind) return false;
            reserved += core.unit_defs[@backingInt(c.kind)].stats.ab_cost;
        } else {
            reserved += core.unit_defs[@backingInt(c.kind)].stats.cost;
        }
    }
    if (core.elixir[team] < reserved + st.ab_cost) return false;
    const tick = core.tick_no + place_delay;
    if (!insert(.{ .tick = tick, .kind = kind, .x = core.ab_x, .y = 0, .team = team })) return false;
    if (online() and team == me) {
        txPush(magic);
        txPush(t_place);
        txPush(@backingInt(kind));
        txPush(core.ab_x);
        txPush(0);
        for (0..4) |b| txPush(@truncate(tick >> @intCast(8 * b)));
    }
    return true;
}

/// ticks until the button of `kind` lands (my press is on its way), 0 = none pending
pub fn abilityPending(kind: core.Kind) u64 {
    if (mode == .replay) return 0;
    for (log[0..log_len]) |c| {
        if (c.team == me and c.x == core.ab_x and c.kind == kind and c.tick >= core.tick_no) return c.tick - core.tick_no + 1;
    }
    return 0;
}

/// the server did not accept the button of champion `kind`: take it out of the log
pub fn rejectAbility(kind: u8) void {
    if (mode != .server) return;
    var i: usize = 0;
    while (i < log_len) : (i += 1) {
        const c = log[i];
        if (c.team != me or c.x != core.ab_x or @backingInt(c.kind) != kind) continue;
        if (c.tick + 40 < core.tick_no) continue;
        const tick = c.tick;
        var j = i;
        while (j + 1 < log_len) : (j += 1) log[j] = log[j + 1];
        log_len -= 1;
        resimFrom(tick);
        return;
    }
}

/// the server did not accept my card `kind`: take it out of the log (it may have landed already: then simulate again)
pub fn reject(kind: u8) void {
    if (mode != .server) return;
    var i: usize = 0;
    while (i < log_len) : (i += 1) {
        const c = log[i];
        if (c.team != me or c.x == core.ab_x or @backingInt(c.kind) != kind) continue;
        if (c.tick + 40 < core.tick_no) continue; // an old card of the same kind, not the one that was refused
        const tick = c.tick;
        var j = i;
        while (j + 1 < log_len) : (j += 1) log[j] = log[j + 1];
        log_len -= 1;
        resimFrom(tick);
        return;
    }
}

/// one byte from the socket. Bytes that do not start a known packet are dropped.
pub fn feed(b: u8) void {
    // the magic comes first; a byte that is not one is dropped
    if (rx_len == 0 and b != magic) return;
    rx[rx_len] = b;
    rx_len += 1;
    if (rx_len < 2) return;
    const need: usize = switch (rx[1]) {
        t_place => place_len,
        t_seed => seed_len,
        t_again => 2,
        t_deck => deck_len,
        else => {
            rx_len = 0;
            return;
        },
    };
    if (rx_len < need) return;
    rx_len = 0;
    if (!online()) return;

    switch (rx[1]) {
        t_place => {
            const is_ab = rx[3] == core.ab_x and rx[4] == 0;
            if (!started or rx[2] >= core.unit_defs.len or (!is_ab and (rx[3] >= 18 or rx[4] >= 32))) return;
            var tick: u64 = 0;
            for (0..4) |k| tick |= @as(u64, rx[5 + k]) << @intCast(8 * k);
            const c = Cmd{ .tick = tick, .kind = @fromBackingInt(rx[2]), .x = rx[3], .y = rx[4], .team = 1 - me };
            if (!insert(c)) return;
            resimFrom(tick);
        },
        t_seed => {
            if (mode != .client) return;
            var seed = [2]u64{ 0, 0 };
            for (0..16) |k| seed[k / 8] |= @as(u64, rx[2 + k]) << @intCast(8 * (k % 8));
            var d0: [8]u8 = undefined;
            var d1: [8]u8 = undefined;
            for (0..8) |k| {
                d0[k] = rx[18 + k];
                d1[k] = rx[26 + k];
            }
            // queues are real cards, but two copies of one card in a queue are fine for the core (helper units are not)
            for (0..8) |k| {
                if (d0[k] >= core.unit_defs.len or d1[k] >= core.unit_defs.len) return;
            }
            startMatch(.client, 1, seed[0], seed[1]);
            for (0..8) |k| {
                core.queue[0][k] = @fromBackingInt(d0[k]);
                core.queue[1][k] = @fromBackingInt(d1[k]);
            }
        },
        t_deck => {
            if (mode != .host) return;
            peer_has = false;
            if (rx[2] == 1) {
                var d: [8]u8 = undefined;
                for (0..8) |k| d[k] = rx[3 + k];
                if (validDeck(&d)) {
                    peer_deck = d;
                    peer_has = true;
                }
            }
            if (host_wait) beginHost();
        },
        else => {
            if (mode == .server) return;
            again_opp = true;
            if (again_me and mode == .host) rematch(again_seed[0], again_seed[1]);
        },
    }
}

/// the host starts a new match with new seeds; the client's deck is known from before
fn rematch(seed0: u64, seed1: u64) void {
    host_seed = .{ seed0, seed1 };
    beginHost();
}

/// "play again" pressed. The host brings the new seeds (they are only used by the host).
pub fn voteAgain(seed0: u64, seed1: u64) void {
    if (mode != .host and mode != .client) return;
    if (again_me) return;
    again_me = true;
    again_seed = .{ seed0, seed1 };
    txPush(magic);
    txPush(t_again);
    if (again_opp and mode == .host) rematch(seed0, seed1);
}

/// the "n/2" of the button
pub fn againCount() i32 {
    return (if (again_me) @as(i32, 1) else 0) + (if (again_opp) @as(i32, 1) else 0);
}

// ---------------------------------------------------------------- replays
// file = seed0 (8 bytes LE) seed1 (8 bytes LE), then per placed card:
//   [tick u32 LE][kind u8][x u8][y u8][team u8]
// The file is built from the command log, so after a rollback it always holds the real, corrected cards.

var replay_buf: [16 + max_log * 8]u8 = undefined;
pub var replay_len: usize = 0;

pub fn replayBuild() usize {
    var n: usize = 0;
    for (0..2) |w| {
        for (0..8) |b| {
            replay_buf[n] = @truncate(match_seed[w] >> @intCast(8 * b));
            n += 1;
        }
    }
    for (log[0..log_len]) |c| {
        for (0..4) |k| replay_buf[n + k] = @truncate(c.tick >> @intCast(8 * k));
        replay_buf[n + 4] = @backingInt(c.kind);
        replay_buf[n + 5] = c.x;
        replay_buf[n + 6] = c.y;
        replay_buf[n + 7] = c.team;
        n += 8;
    }
    replay_len = n;
    return n;
}

pub fn replayByte(i: usize) i32 {
    return if (i < replay_len) replay_buf[i] else -1;
}

/// Kotlin puts the file bytes here (after replayClear), then replayPlay starts it
pub fn replayPut(b: u8) void {
    if (replay_len < replay_buf.len) {
        replay_buf[replay_len] = b;
        replay_len += 1;
    }
}

pub fn replayClear() void {
    replay_len = 0;
}

/// false if the file is broken; the match then is not started
pub fn replayPlay() bool {
    if (replay_len < 16) return false;
    var seed = [2]u64{ 0, 0 };
    for (0..16) |k| seed[k / 8] |= @as(u64, replay_buf[k]) << @intCast(8 * (k % 8));
    startMatch(.replay, 0, seed[0], seed[1]);
    var i: usize = 16;
    while (i + 8 <= replay_len) : (i += 8) {
        var tick: u64 = 0;
        for (0..4) |k| tick |= @as(u64, replay_buf[i + k]) << @intCast(8 * k);
        const kind = replay_buf[i + 4];
        const is_ab = replay_buf[i + 5] == core.ab_x and replay_buf[i + 6] == 0;
        if (kind >= core.unit_defs.len or (!is_ab and (replay_buf[i + 5] >= 18 or replay_buf[i + 6] >= 32)) or replay_buf[i + 7] > 1) return false;
        if (!insert(.{ .tick = tick, .kind = @fromBackingInt(kind), .x = replay_buf[i + 5], .y = replay_buf[i + 6], .team = replay_buf[i + 7] })) return false;
    }
    return true;
}
