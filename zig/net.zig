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
//!   0xFC 0x01 seed0 (8 bytes) seed1 (8) host -> client: a match starts with these deck seeds (little endian)
//!   0xFC 0x02                          "play again" vote
//!
//! A card you place shows as a see-through token for place_delay ticks, only for you (enemy does not see
//! it). The command is stamped now + place_delay; at that tick it lands on BOTH sides as a normal unit.
//! The delay is what gives the packet time to cross the network before its tick is reached.

const std = @import("std");
const core = @import("core.zig");

pub const magic: u8 = 0xFC;
pub const t_place: u8 = 0x00;
pub const t_seed: u8 = 0x01;
pub const t_again: u8 = 0x02;
const place_len = 9;
const seed_len = 18;

pub const place_delay: u64 = core.deploy_ticks;

pub const Mode = enum { bot, host, client, replay };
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

// ---------------------------------------------------------------- match start

var again_me = false;
var again_opp = false;
var again_seed = [2]u64{ 0, 0 };

fn startMatch(new_mode: Mode, my_team: u8, seed0: u64, seed1: u64) void {
    core.reset();
    mode = new_mode;
    me = my_team;
    match_seed = .{ seed0, seed1 };
    // each team gets 8 different random cards (partial Fisher-Yates over all cards) from its own stream
    for (0..2) |team| {
        var st = streamFrom(match_seed[team]);
        var pool: [core.unit_defs.len]u8 = undefined;
        for (&pool, 0..) |*p, idx| p.* = @intCast(idx);
        for (0..8) |i| {
            const left: u64 = @intCast(pool.len - i);
            const j: usize = i + @as(usize, @intCast(nextBelow(&st, left)));
            const tmp = pool[i];
            pool[i] = pool[j];
            pool[j] = tmp;
            core.queue[team][i] = @fromBackingInt(pool[i]);
        }
    }
    log_len = 0;
    @memset(&ring_tick, std.math.maxInt(u64));
    desynced = false;
    again_me = false;
    again_opp = false;
    rx_len = 0;
    tx_len = 0;
    started = true;
}

/// against the bot: deck seeds from Kotlin (OS entropy), the bot's own stream is made in jni.zig
pub fn startBot(seed0: u64, seed1: u64) void {
    startMatch(.bot, 0, seed0, seed1);
}

/// host: a client has connected, the match starts now and the client is told the seeds
pub fn startHost(seed0: u64, seed1: u64) void {
    startMatch(.host, 0, seed0, seed1);
    txPush(magic);
    txPush(t_seed);
    for (0..2) |w| {
        for (0..8) |b| txPush(@truncate(match_seed[w] >> @intCast(8 * b)));
    }
}

/// client: connected, nothing runs until the host's 0xFD packet arrives
pub fn startJoin() void {
    mode = .client;
    me = 1;
    started = false;
    log_len = 0;
    again_me = false;
    again_opp = false;
    rx_len = 0;
    tx_len = 0;
}

// ---------------------------------------------------------------- simulation

/// one live tick (also used to catch up after a rollback): save the start state, land the commands
/// of this tick (team 0 first, the log is sorted), advance the core
pub fn step() void {
    if (!started or core.outcome() != .running) return;
    const i: usize = @intCast(core.tick_no % ring_len);
    core.save(&ring[i]);
    ring_tick[i] = core.tick_no;
    for (log[0..log_len]) |c| {
        if (c.tick > core.tick_no) break;
        if (c.tick == core.tick_no) _ = core.place(c.kind, c.x, c.y, c.team);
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

/// a card placed by `team` (the player, or the bot). Checked now, the unit lands place_delay ticks later.
/// Elixir and hand are only touched when it lands, so cards that are still on their way are counted here:
/// the same card cannot be queued twice and the elixir of everything queued must be there.
pub fn submit(kind: core.Kind, x: u32, y: u32, team: u8) core.PlaceResult {
    const res = core.check(kind, x, y, team);
    if (res != .ok) return res;
    var reserved: u16 = 0;
    for (log[0..log_len]) |c| {
        if (c.team != team or c.tick < core.tick_no) continue;
        if (c.kind == kind) return .not_in_hand;
        reserved += core.unit_defs[@backingInt(c.kind)].stats.cost;
    }
    if (core.elixir[team] < reserved + core.unit_defs[@backingInt(kind)].stats.cost) return .no_elixir;
    const tick = core.tick_no + place_delay;
    if (!insert(.{ .tick = tick, .kind = kind, .x = @intCast(x), .y = @intCast(y), .team = team })) return .bad_position;
    if (mode == .host or mode == .client) {
        txPush(magic);
        txPush(t_place);
        txPush(@backingInt(kind));
        txPush(@intCast(x));
        txPush(@intCast(y));
        for (0..4) |b| txPush(@truncate(tick >> @intCast(8 * b)));
    }
    return .ok;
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
        else => {
            rx_len = 0;
            return;
        },
    };
    if (rx_len < need) return;
    rx_len = 0;
    if (mode != .host and mode != .client) return;

    switch (rx[1]) {
        t_place => {
            if (!started or rx[2] >= core.unit_defs.len or rx[3] >= 18 or rx[4] >= 32) return;
            var tick: u64 = 0;
            for (0..4) |k| tick |= @as(u64, rx[5 + k]) << @intCast(8 * k);
            const c = Cmd{ .tick = tick, .kind = @fromBackingInt(rx[2]), .x = rx[3], .y = rx[4], .team = 1 - me };
            if (!insert(c)) return;
            // the command is for a tick that was already simulated: back to the start of that tick and
            // simulate again up to where we were (the ticks of the real clock go on in Kotlin meanwhile)
            const now = core.tick_no;
            if (tick >= now) return;
            const i: usize = @intCast(tick % ring_len);
            if (now - tick >= ring_len or ring_tick[i] != tick) {
                desynced = true;
                return;
            }
            core.load(&ring[i]);
            while (core.tick_no < now and core.outcome() == .running) step();
        },
        t_seed => {
            if (mode != .client) return;
            var seed = [2]u64{ 0, 0 };
            for (0..16) |k| seed[k / 8] |= @as(u64, rx[2 + k]) << @intCast(8 * (k % 8));
            startMatch(.client, 1, seed[0], seed[1]);
        },
        else => {
            again_opp = true;
            if (again_me and mode == .host) startHost(again_seed[0], again_seed[1]);
        },
    }
}

/// "play again" pressed. The host brings the new seeds (they are only used by the host).
pub fn voteAgain(seed0: u64, seed1: u64) void {
    if (again_me) return;
    again_me = true;
    again_seed = .{ seed0, seed1 };
    txPush(magic);
    txPush(t_again);
    if (again_opp and mode == .host) startHost(seed0, seed1);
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
        if (kind >= core.unit_defs.len or replay_buf[i + 5] >= 18 or replay_buf[i + 6] >= 32 or replay_buf[i + 7] > 1) return false;
        if (!insert(.{ .tick = tick, .kind = @fromBackingInt(kind), .x = replay_buf[i + 5], .y = replay_buf[i + 6], .team = replay_buf[i + 7] })) return false;
    }
    return true;
}
