//! fol_server: standalone lobby + authoritative match server (TCP, IPv4, Linux).
//!
//! Build (from the zig/ folder, next to core.zig and net.zig):   ./build_server.sh
//! Run:                                                           ./fol_server [port]   (default 7777)
//!
//! Flow
//!   1. client connects and sends HELLO (nick), optionally DECK (its own 8 cards)
//!   2. the server pushes the list of everybody connected, and again on every change
//!   3. client A taps a nick -> CHALLENGE; client B gets INCOMING (nick, buttons NO / YES)
//!   4. YES -> two different seeds from OS entropy, one per player; each deck is built from its own seed
//!      with net.makeDeck (a player without a DECK gets 8 random cards, a player with a DECK keeps his 8
//!      and only their order comes from the seed). Nobody ever learns the other deck.
//!      NO / no answer for 15 s / A cancels -> everybody back to the lobby
//!   5. the server runs the same core.zig simulation on its own clock (20 ticks/s).
//!      A card goes client #1 -> server (checks) -> client #2 (puts it at the given tick).
//!      A card that does not pass is answered to the sender with REJECT and never reaches #2.
//!
//! Checked on every PLACE
//!   - the tick is not in the past and not more than max_ahead ticks ahead
//!   - the card is in this player's deck (the 8 cards of core.queue[team])
//!   - the card is in the hand now (first 4) and is not already on its way
//!   - the elixir is enough, counting the cards that are still on their way (same rule as net.submit)
//!   - the cell: own zone, free footprint (core.check)
//!
//! Wire format. Every packet starts with 0xFC (checked first); a broken packet drops the connection.
//! Numbers are little endian. Cells are in the common frame (team 0 plays from the bottom), as in net.zig.
//!
//!  client -> server
//!   FC 10 nlen nick[nlen]         HELLO: nick is 1..24 bytes of UTF-8, no control characters
//!   FC 11                         send me the list again
//!   FC 12 id(u16)                 CHALLENGE this player
//!   FC 13 yes(u8)                 ANSWER to INCOMING: 1 = YES, 0 = NO
//!   FC 14 kind x y tick(u32)      PLACE: card `kind` on cell (x, y), lands at `tick`
//!                                 x = 255, y = 0 (update 13): the button of the ability of the champion `kind`, lands at `tick`
//!   FC 15                         CANCEL my challenge
//!   FC 16                         LEAVE the match (counts as a loss)
//!   FC 17 card[8]                 DECK: my own deck, 8 different Kind values (kept until DECK_RANDOM or disconnect)
//!   FC 18                         DECK_RANDOM: back to a random deck
//!
//!  server -> client
//!   FC 20 count { id(u16) busy(u8) nlen nick }*count     LIST, without yourself (busy: 0 free, 1 busy)
//!   FC 21 id(u16) nlen nick       INCOMING challenge: show a window with the nick and NO / YES
//!   FC 22 code                    CHALLENGE RESULT: 0 declined, 1 not available, 2 no answer, 3 server full
//!   FC 23 team seed(u64)          START: your team (0 or 1) and your deck seed, deck = net.makeDeck(seed, your DECK or null)
//!   FC 24 kind x y tick(u32)      the opponent placed a card: put it on the cell at that tick
//!   FC 25 reason kind             REJECT: your card was not accepted (see Reason), remove its see-through token
//!   FC 27 code                    END: 0 you win, 1 you lose, 2 draw, 3 opponent left (you win)
//!   FC 29                         the challenge to you was cancelled: close the window
//!
//! Modes (update 10)
//!   friendly (mode 0): the old flow. Decks may now hold evolutions, heroes and champions ("<card>_evolution", "<card>_hero",
//!       Kind values 0x5F..): at most 2 evolutions, at most 2 heroes + champions together, 3 of all of them, never the same card twice.
//!   mirror (mode 1) / mirror with evolution + hero (mode 2): ONE deck of 8 for both players, picked together in a
//!       draft, 4 cards each. Every round the picker gets two cards and takes one, the other is thrown away. The
//!       two players alternate (the challenger starts). In mode 2 the first three places of the deck are special:
//!         round 0 (challenger) place 1 (hero)       two hero cards
//!         round 1 (the other)  place 0 (evolution)  two evolutions only
//!         round 2 (challenger) place 2 (universal)  hero or evolution, his choice
//!       rounds 3..7 are plain cards. Both then play the same deck with the SAME seed: same shuffle, same first hand.
//!       A pick that does not arrive in 20 s is made at random.
//!
//!  client -> server (new)
//!   FC 19 id(u16) mode(u8)        CHALLENGE with a mode (0 = same as FC 12, 1 mirror, 2 mirror with evo + hero)
//!   FC 1A index(u8)               PICK: card 0 or 1 of the two offered
//!
//!  server -> client (new)
//!   FC 2A mode id(u16) nlen nick  INCOMING challenge with a mode other than 0
//!   FC 2E team special(u8)        DRAFT begins (team 0 = the challenger)
//!   FC 2B round yourturn slot a b DRAFT round: if yourturn the two offered Kind values a, b (else both 0xFF), `slot` is the
//!                                 deck place the pick goes to (0xFF = the next free one)
//!   FC 2C card[8]                 the shared deck so far (0xFF = empty place), after every pick
//!   FC 2D team seed(u64) card[8]  START of a mirror match: both players get the same seed and the same 8 cards,
//!                                 deck = net.makeDeck(seed, card)
//!   FC 22 code 4                  (CHALLENGE RESULT) the other player is busy drafting / bad mode
//!
//! Tick 0 of a match is the moment the server sent START; a client starts its clock when START arrives, so its
//! tick runs about half a ping behind the server's. The 20 ticks of place_delay cover that.

const std = @import("std");
const core = @import("core.zig");
const net = @import("net.zig");

comptime {
    std.debug.assert(core.unit_defs.len <= 255); // a Kind is one byte, 0xFF means "empty" in the draft
}

// ---------------------------------------------------------------- forms of a card

/// 0 plain card, 1 evolution, 2 hero (by the name of the card in core.unit_defs)
const variant_of = blk: {
    @setEvalBranchQuota(2_000_000);
    var t: [core.unit_defs.len]u8 = undefined;
    for (core.unit_defs, 0..) |d, i| {
        t[i] = if (std.mem.endsWith(u8, d.name, "_evolution")) 1 else if (std.mem.endsWith(u8, d.name, "_hero")) 2 else 0;
    }
    break :blk t;
};

/// the plain card of every form (a plain card is its own base)
const base_of = blk: {
    @setEvalBranchQuota(2_000_000);
    var t: [core.unit_defs.len]u8 = undefined;
    for (core.unit_defs, 0..) |d, i| {
        t[i] = @intCast(i);
        const suffix: []const u8 = if (variant_of[i] == 1) "_evolution" else if (variant_of[i] == 2) "_hero" else "";
        if (suffix.len > 0) {
            const want = d.name[0 .. d.name.len - suffix.len];
            for (core.unit_defs, 0..) |e, j| {
                if (std.mem.eql(u8, e.name, want)) t[i] = @intCast(j);
            }
        }
    }
    break :blk t;
};

// ---------------------------------------------------------------- settings

const default_port: u16 = 7777;
const max_clients = 64;
const max_matches = 32;
const max_nick = 24;
const tick_ns: u64 = 50_000_000; // 20 ticks per second, like the clients
const max_ahead: u64 = 60; // a client stamps now + 20, anything beyond this is not a real client
const ask_timeout_ns: u64 = 15 * 1_000_000_000;

const magic: u8 = 0xFC;
const t_hello: u8 = 0x10;
const t_list: u8 = 0x11;
const t_challenge: u8 = 0x12;
const t_answer: u8 = 0x13;
const t_place: u8 = 0x14;
const t_cancel: u8 = 0x15;
const t_leave: u8 = 0x16;
const t_deck: u8 = 0x17;
const t_deck_random: u8 = 0x18;
const t_challenge_mode: u8 = 0x19;
const t_pick: u8 = 0x1A;
const s_list: u8 = 0x20;
const s_incoming: u8 = 0x21;
const s_result: u8 = 0x22;
const s_start: u8 = 0x23;
const s_placed: u8 = 0x24;
const s_reject: u8 = 0x25;
const s_end: u8 = 0x27;
const s_cancelled: u8 = 0x29;
const s_incoming_mode: u8 = 0x2A;
const s_draft: u8 = 0x2B;
const s_draft_deck: u8 = 0x2C;
const s_start_mirror: u8 = 0x2D;
const s_draft_begin: u8 = 0x2E;
const draft_pick_ns: u64 = 20 * 1_000_000_000;

const Reason = enum(u8) {
    stale = 1, // the tick is in the past
    too_far = 2, // the tick is too far ahead
    not_in_deck = 3, // the card is not in this player's deck
    not_in_hand = 4, // in the deck, but not in the hand, or already on its way
    no_elixir = 5,
    bad_position = 6, // the cell is blocked
    enemy_side = 7, // the cell is not in the player's zone
    busy = 8, // too many cards on their way
    not_playing = 9, // there is no match
    ability = 10, // the ability button was refused (no such champion, cooling down, one already on its way, no elixir)
};

// ---------------------------------------------------------------- libc (own declarations, no std.posix / std.Io)

const c = struct {
    const SockAddrIn = extern struct { family: u16, port: u16, addr: u32, zero: [8]u8 = @splat(0) };
    const PollFd = extern struct { fd: c_int, events: i16, revents: i16 };
    const Timespec = extern struct { sec: c_long, nsec: c_long };
    const Tm = extern struct {
        sec: c_int,
        min: c_int,
        hour: c_int,
        mday: c_int,
        mon: c_int,
        year: c_int,
        wday: c_int,
        yday: c_int,
        isdst: c_int,
        gmtoff: c_long,
        zone: ?[*:0]const u8,
    };

    extern "c" fn socket(domain: c_int, kind: c_int, proto: c_int) c_int;
    extern "c" fn setsockopt(fd: c_int, level: c_int, name: c_int, val: *const anyopaque, len: u32) c_int;
    extern "c" fn bind(fd: c_int, addr: *const SockAddrIn, len: u32) c_int;
    extern "c" fn listen(fd: c_int, backlog: c_int) c_int;
    extern "c" fn accept4(fd: c_int, addr: ?*anyopaque, len: ?*u32, flags: c_int) c_int;
    extern "c" fn recv(fd: c_int, buf: [*]u8, n: usize, flags: c_int) isize;
    extern "c" fn send(fd: c_int, buf: [*]const u8, n: usize, flags: c_int) isize;
    extern "c" fn write(fd: c_int, buf: [*]const u8, n: usize) isize;
    extern "c" fn close(fd: c_int) c_int;
    extern "c" fn poll(fds: [*]PollFd, n: c_ulong, timeout: c_int) c_int;
    extern "c" fn clock_gettime(clk: c_int, ts: *Timespec) c_int;
    extern "c" fn localtime_r(t: *const c_long, out: *Tm) ?*Tm;
    extern "c" fn isatty(fd: c_int) c_int;
    extern "c" fn getrandom(buf: [*]u8, len: usize, flags: c_uint) isize;
    extern "c" fn __errno_location() *c_int;

    // Linux values
    const AF_INET = 2;
    const SOCK_STREAM = 1;
    const SOCK_NONBLOCK = 0o4000;
    const SOL_SOCKET = 1;
    const SO_REUSEADDR = 2;
    const SO_KEEPALIVE = 9;
    const IPPROTO_TCP = 6;
    const TCP_NODELAY = 1;
    const MSG_NOSIGNAL = 0x4000;
    const POLLIN = 0x001;
    const POLLOUT = 0x004;
    const POLLERR = 0x008;
    const POLLHUP = 0x010;
    const EINTR = 4;
    const EAGAIN = 11;
    const CLOCK_REALTIME = 0;
    const CLOCK_MONOTONIC = 1;
};

fn errno() c_int {
    return c.__errno_location().*;
}

fn nowNs() u64 {
    var ts: c.Timespec = undefined;
    _ = c.clock_gettime(c.CLOCK_MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
}

/// 64 random bits from the OS (getrandom), never from the clock
fn randomU64() u64 {
    var v: u64 = 0;
    const p: [*]u8 = @ptrCast(&v);
    var got: usize = 0;
    while (got < 8) {
        const n = c.getrandom(p + got, 8 - got, 0);
        if (n > 0) {
            got += @intCast(n);
        } else if (errno() != c.EINTR) {
            @panic("getrandom failed");
        }
    }
    return v;
}

// ---------------------------------------------------------------- console

const Style = struct { icon: []const u8, color: []const u8 };
const st_info = Style{ .icon = "•", .color = "\x1b[90m" };
const st_join = Style{ .icon = "＋", .color = "\x1b[32m" };
const st_leave = Style{ .icon = "－", .color = "\x1b[31m" };
const st_ask = Style{ .icon = "?", .color = "\x1b[33m" };
const st_match = Style{ .icon = "⚔", .color = "\x1b[36m" };
const st_result = Style{ .icon = "★", .color = "\x1b[35m" };
const st_warn = Style{ .icon = "✗", .color = "\x1b[91m" };

var use_color = false;

/// one console line:  12:03:41  ⚔  text
fn log(style: Style, comptime fmt: []const u8, args: anytype) void {
    var buf: [512]u8 = undefined;
    var ts: c.Timespec = undefined;
    _ = c.clock_gettime(c.CLOCK_REALTIME, &ts);
    var tm: c.Tm = undefined;
    const secs: c_long = ts.sec;
    _ = c.localtime_r(&secs, &tm);
    const on: []const u8 = if (use_color) style.color else "";
    const dim: []const u8 = if (use_color) "\x1b[90m" else "";
    const off: []const u8 = if (use_color) "\x1b[0m" else "";
    const head = std.fmt.bufPrint(&buf, "{s}{d:0>2}:{d:0>2}:{d:0>2}{s}  {s}{s}{s}  ", .{ dim, @as(u32, @intCast(tm.hour)), @as(u32, @intCast(tm.min)), @as(u32, @intCast(tm.sec)), off, on, style.icon, off }) catch return;
    const body = std.fmt.bufPrint(buf[head.len..], fmt ++ "\n", args) catch return;
    _ = c.write(1, &buf, head.len + body.len);
}

fn banner(port: u16) void {
    const bold: []const u8 = if (use_color) "\x1b[1;36m" else "";
    const dim: []const u8 = if (use_color) "\x1b[90m" else "";
    const off: []const u8 = if (use_color) "\x1b[0m" else "";
    var buf: [512]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "\n  {s}⚔  FOL ROYALE SERVER{s}\n  {s}port {d}  ·  up to {d} players  ·  {d} matches at once{s}\n\n", .{ bold, off, dim, port, max_clients, max_matches, off }) catch return;
    _ = c.write(1, s.ptr, s.len);
}

// ---------------------------------------------------------------- state

const State = enum { hello, lobby, asking, asked, drafting, playing };

const Client = struct {
    used: bool = false,
    dead: bool = false,
    fd: c_int = -1,
    id: u16 = 0,
    state: State = .hello,
    nick: [max_nick]u8 = undefined,
    nick_len: u8 = 0,
    /// own deck (DECK packet); without it the deck is random
    deck: [8]u8 = undefined,
    has_deck: bool = false,
    /// asking / asked: the other side
    peer: u8 = 0,
    /// asking / asked: the mode of the challenge (0 friendly, 1 mirror, 2 mirror with evolution + hero)
    mode: u8 = 0,
    /// playing: match slot and team (0 bottom, 1 top)
    match: u8 = 0,
    team: u8 = 0,
    /// asking / asked: when the question runs out
    deadline: u64 = 0,
    rx: [64]u8 = undefined,
    rx_len: usize = 0,
    tx: [4096]u8 = undefined,
    tx_len: usize = 0,

    fn name(self: *const Client) []const u8 {
        return self.nick[0..self.nick_len];
    }
};

const Cmd = struct { tick: u64, kind: core.Kind, x: u8, y: u8, team: u8 };

const Match = struct {
    used: bool = false,
    players: [2]u8 = .{ 0, 0 },
    start_ns: u64 = 0,
    placed: [2]u16 = .{ 0, 0 },
    /// accepted cards that have not landed yet, sorted by (tick, team)
    log: [64]Cmd = undefined,
    log_len: usize = 0,
    /// the whole core state of this match: core.zig keeps one match in globals, so it is loaded before
    /// and saved after every use
    snap: core.Snapshot = undefined,
    /// mirror draft: the match is not running yet, the two players pick the one deck
    drafting: bool = false,
    special: bool = false,
    round: u8 = 0,
    deck: [8]u8 = @splat(0xFF),
    offer: [2]u8 = .{ 0xFF, 0xFF },
    used_base: [256]bool = @splat(false),
    deadline: u64 = 0,
};

var clients: [max_clients]Client = @splat(.{});
var matches: [max_matches]Match = @splat(.{});
var next_id: u16 = 1;

fn online() usize {
    var n: usize = 0;
    for (&clients) |*o| {
        if (o.used and o.state != .hello) n += 1;
    }
    return n;
}

// ---------------------------------------------------------------- sending

fn put(cl: *Client, data: []const u8) void {
    if (!cl.used or cl.dead) return;
    if (cl.tx_len + data.len > cl.tx.len) {
        cl.dead = true; // does not read what we send: drop it
        return;
    }
    @memcpy(cl.tx[cl.tx_len..][0..data.len], data);
    cl.tx_len += data.len;
}

/// a packet of just a type and, if the type has one, a one byte code
fn putCode(cl: *Client, kind: u8, code: ?u8) void {
    if (code) |cd| {
        put(cl, &[_]u8{ magic, kind, cd });
    } else {
        put(cl, &[_]u8{ magic, kind });
    }
}

fn flush(cl: *Client) void {
    while (cl.tx_len > 0 and !cl.dead) {
        const n = c.send(cl.fd, &cl.tx, cl.tx_len, c.MSG_NOSIGNAL);
        if (n < 0) {
            const e = errno();
            if (e == c.EINTR) continue;
            if (e != c.EAGAIN) cl.dead = true;
            return;
        }
        const k: usize = @intCast(n);
        for (0..cl.tx_len - k) |j| cl.tx[j] = cl.tx[k + j];
        cl.tx_len -= k;
    }
}

fn sendList(i: usize) void {
    var b: [2048]u8 = undefined;
    b[0] = magic;
    b[1] = s_list;
    var n: usize = 3;
    var count: u8 = 0;
    for (&clients, 0..) |*o, j| {
        if (j == i or !o.used or o.dead or o.state == .hello) continue;
        if (count == 60) break;
        b[n] = @truncate(o.id);
        b[n + 1] = @truncate(o.id >> 8);
        b[n + 2] = if (o.state == .lobby) 0 else 1;
        b[n + 3] = o.nick_len;
        @memcpy(b[n + 4 ..][0..o.nick_len], o.name());
        n += 4 + o.nick_len;
        count += 1;
    }
    b[2] = count;
    put(&clients[i], b[0..n]);
}

/// everybody who is free in the lobby gets a fresh list
fn broadcastList() void {
    for (&clients, 0..) |*o, i| {
        if (o.used and !o.dead and o.state == .lobby) sendList(i);
    }
}

// ---------------------------------------------------------------- matches

fn putU64(b: []u8, v: u64) void {
    for (0..8) |k| b[k] = @truncate(v >> @intCast(8 * k));
}

/// `a` challenged `b` and `b` said yes: a plays team 0, b team 1
fn startMatch(a: usize, b: usize, now: u64) void {
    var mi: usize = 0;
    while (mi < max_matches and matches[mi].used) : (mi += 1) {}
    if (mi == max_matches) {
        putCode(&clients[a], s_result, 3);
        clients[a].state = .lobby;
        clients[b].state = .lobby;
        log(st_warn, "no free match slot for {s} and {s}", .{ clients[a].name(), clients[b].name() });
        return;
    }
    const s0 = randomU64();
    var s1 = randomU64();
    while (s1 == s0) s1 = randomU64();
    const seeds = [2]u64{ s0, s1 };

    const m = &matches[mi];
    m.* = .{ .used = true, .players = .{ @intCast(a), @intCast(b) }, .start_ns = now };
    core.reset();
    for (0..2) |team| {
        const cl = &clients[m.players[team]];
        core.queue[team] = net.makeDeck(seeds[team], if (cl.has_deck) &cl.deck else null);
    }
    core.save(&m.snap);

    for (0..2) |team| {
        const cl = &clients[m.players[team]];
        cl.state = .playing;
        cl.match = @intCast(mi);
        cl.team = @intCast(team);
        var p: [11]u8 = undefined;
        p[0] = magic;
        p[1] = s_start;
        p[2] = @intCast(team);
        putU64(p[3..11], seeds[team]);
        put(cl, &p);
    }
    const ca = &clients[a];
    const cb = &clients[b];
    log(st_match, "{s} ({s})  vs  {s} ({s})", .{
        ca.name(), if (ca.has_deck) "own deck" else "random deck",
        cb.name(), if (cb.has_deck) "own deck" else "random deck",
    });
}

/// "m:ss" of a match that has run for this many ticks
fn clock(ticks: u64) struct { m: u64, s: u64 } {
    const secs = ticks / 20;
    return .{ .m = secs / 60, .s = secs % 60 };
}

/// the match is over: both players are told and go back to the lobby
fn finish(mi: usize, oc: core.Outcome) void {
    const m = &matches[mi];
    m.used = false;
    for (0..2) |team| {
        const cl = &clients[m.players[team]];
        const code: u8 = switch (oc) {
            .win => if (team == 0) 0 else 1,
            .lose => if (team == 0) 1 else 0,
            else => 2,
        };
        putCode(cl, s_end, code);
        cl.state = .lobby;
    }
    const t = clock(m.snap.tick_no);
    const p0 = clients[m.players[0]].name();
    const p1 = clients[m.players[1]].name();
    switch (oc) {
        .win => log(st_result, "{s} beat {s}  ·  {d}:{d:0>2}, cards {d}:{d}", .{ p0, p1, t.m, t.s, m.placed[0], m.placed[1] }),
        .lose => log(st_result, "{s} beat {s}  ·  {d}:{d:0>2}, cards {d}:{d}", .{ p1, p0, t.m, t.s, m.placed[1], m.placed[0] }),
        else => log(st_result, "{s} and {s} drew  ·  {d}:{d:0>2}", .{ p0, p1, t.m, t.s }),
    }
    broadcastList();
}

/// a player left (or gave up): the other one wins
fn abandon(mi: usize, leaver_team: usize, tell_leaver: bool) void {
    const m = &matches[mi];
    m.used = false;
    const leaver = &clients[m.players[leaver_team]];
    const other = &clients[m.players[1 - leaver_team]];
    putCode(other, s_end, 3);
    other.state = .lobby;
    if (tell_leaver) {
        putCode(leaver, s_end, 1);
        leaver.state = .lobby;
    }
    log(st_result, "{s} left the match, {s} wins", .{ leaver.name(), other.name() });
    broadcastList();
}

/// put the cards of this tick on the arena (team 0 first, the log is sorted), then forget them
fn land(m: *Match) void {
    var w: usize = 0;
    for (m.log[0..m.log_len]) |cmd| {
        if (cmd.tick == core.tick_no) {
            if (cmd.x == core.ab_x) {
                _ = core.useAbility(cmd.kind, cmd.team);
            } else {
                _ = core.place(cmd.kind, cmd.x, cmd.y, cmd.team);
            }
        }
        if (cmd.tick > core.tick_no) {
            m.log[w] = cmd;
            w += 1;
        }
    }
    m.log_len = w;
}

/// run the match up to the real time
fn pump(mi: usize, now: u64) void {
    const m = &matches[mi];
    const target = (now - m.start_ns) / tick_ns;
    if (m.snap.tick_no >= target) return;
    core.load(&m.snap);
    var n: u32 = 0;
    while (core.tick_no < target and n < 40) : (n += 1) {
        land(m);
        core.step();
        if (core.outcome() != .running) break;
    }
    const oc = core.outcome();
    core.save(&m.snap);
    if (oc != .running) finish(mi, oc);
}

// ---------------------------------------------------------------- mirror draft

/// can kind k be offered in the current round of this draft
fn inPool(m: *const Match, k: usize) bool {
    if (core.unit_defs[k].stats.cost == 0 or m.used_base[base_of[k]]) return false;
    if (core.unit_defs[k].stats.champ != 0) return false; // champions are not part of the draft (yet)
    const v = variant_of[k];
    if (!m.special or m.round >= 3) return v == 0;
    return switch (m.round) {
        0 => v == 2,
        1 => v == 1,
        else => v != 0,
    };
}

/// a random kind of the pool, not of the base `avoid` (0xFF = none)
fn randomOffer(m: *const Match, avoid: u8) u8 {
    var count: u64 = 0;
    for (0..core.unit_defs.len) |k| {
        if (inPool(m, k) and (avoid == 0xFF or base_of[k] != avoid)) count += 1;
    }
    if (count == 0) return 0xFF;
    var n = randomU64() % count;
    for (0..core.unit_defs.len) |k| {
        if (inPool(m, k) and (avoid == 0xFF or base_of[k] != avoid)) {
            if (n == 0) return @intCast(k);
            n -= 1;
        }
    }
    return 0xFF;
}

/// the deck place of the card picked in this round
fn draftSlot(m: *const Match) usize {
    if (m.special and m.round < 3) return ([3]usize{ 1, 0, 2 })[m.round];
    var i: usize = if (m.special) 3 else 0;
    while (i < 8 and m.deck[i] != 0xFF) : (i += 1) {}
    return @min(i, 7);
}

fn makeOffer(m: *Match, now: u64) void {
    m.offer[0] = randomOffer(m, 0xFF);
    m.offer[1] = if (m.offer[0] == 0xFF) 0xFF else randomOffer(m, base_of[m.offer[0]]);
    if (m.offer[1] == 0xFF) m.offer[1] = m.offer[0];
    m.deadline = now + draft_pick_ns;
}

/// round r is played by players[r % 2]; both get the round, only the picker sees the two cards
fn sendDraft(mi: usize) void {
    const m = &matches[mi];
    const picker: usize = m.round % 2;
    for (0..2) |team| {
        const cl = &clients[m.players[team]];
        const mine = team == picker;
        put(cl, &[_]u8{
            magic,                   s_draft,
            m.round,                 if (mine) 1 else 0,
            if (m.special and m.round < 3) @intCast(draftSlot(m)) else 0xFF,
            if (mine) m.offer[0] else 0xFF,
            if (mine) m.offer[1] else 0xFF,
        });
        var d: [10]u8 = undefined;
        d[0] = magic;
        d[1] = s_draft_deck;
        @memcpy(d[2..10], &m.deck);
        put(cl, &d);
    }
}

fn startDraft(a: usize, b: usize, special: bool, now: u64) void {
    var mi: usize = 0;
    while (mi < max_matches and matches[mi].used) : (mi += 1) {}
    if (mi == max_matches) {
        putCode(&clients[a], s_result, 3);
        clients[a].state = .lobby;
        clients[b].state = .lobby;
        return;
    }
    const m = &matches[mi];
    m.* = .{ .used = true, .drafting = true, .special = special, .players = .{ @intCast(a), @intCast(b) }, .start_ns = now };
    for (0..2) |team| {
        const cl = &clients[m.players[team]];
        cl.state = .drafting;
        cl.match = @intCast(mi);
        cl.team = @intCast(team);
        put(cl, &[_]u8{ magic, s_draft_begin, @intCast(team), if (special) 1 else 0 });
    }
    makeOffer(m, now);
    sendDraft(mi);
    log(st_match, "{s} and {s} draft a mirror deck{s}", .{ clients[a].name(), clients[b].name(), if (special) " (evolution + hero)" else "" });
}

/// the 8 cards are there: both play this deck with the same seed
fn startMirror(mi: usize, now: u64) void {
    const m = &matches[mi];
    m.drafting = false;
    m.start_ns = now;
    const seed = randomU64();
    core.reset();
    for (0..2) |team| core.queue[team] = net.makeDeck(seed, &m.deck);
    core.save(&m.snap);
    for (0..2) |team| {
        const cl = &clients[m.players[team]];
        cl.state = .playing;
        var p: [19]u8 = undefined;
        p[0] = magic;
        p[1] = s_start_mirror;
        p[2] = @intCast(team);
        putU64(p[3..11], seed);
        @memcpy(p[11..19], &m.deck);
        put(cl, &p);
    }
    log(st_match, "{s}  vs  {s}  (mirror deck)", .{ clients[m.players[0]].name(), clients[m.players[1]].name() });
}

fn draftPick(mi: usize, index: u8, now: u64) void {
    const m = &matches[mi];
    const k = m.offer[@min(index, 1)];
    if (k == 0xFF) return;
    m.deck[draftSlot(m)] = k;
    m.used_base[base_of[k]] = true;
    m.round += 1;
    if (m.round >= 8) {
        var d: [10]u8 = undefined;
        d[0] = magic;
        d[1] = s_draft_deck;
        @memcpy(d[2..10], &m.deck);
        put(&clients[m.players[0]], &d);
        put(&clients[m.players[1]], &d);
        startMirror(mi, now);
        return;
    }
    makeOffer(m, now);
    sendDraft(mi);
}

/// a pick that did not come in time is made at random
fn checkDrafts(now: u64) void {
    for (&matches, 0..) |*m, mi| {
        if (m.used and m.drafting and now > m.deadline) draftPick(mi, @intCast(randomU64() & 1), now);
    }
}

// ---------------------------------------------------------------- challenges

fn findById(id: u16) ?usize {
    for (&clients, 0..) |*o, j| {
        if (o.used and !o.dead and o.state != .hello and o.id == id) return j;
    }
    return null;
}

/// a question came to nothing: both go back to the lobby; `code` goes to the asker (null = nothing to say)
fn endAsk(asker: usize, code: ?u8) void {
    const a = &clients[asker];
    const t = &clients[a.peer];
    if (a.state == .asking) a.state = .lobby;
    if (code) |cd| putCode(a, s_result, cd);
    if (t.used and t.state == .asked and t.peer == asker) {
        t.state = .lobby;
        putCode(t, s_cancelled, null);
    }
    broadcastList();
}

fn checkAsks(now: u64) void {
    for (&clients, 0..) |*o, i| {
        if (o.used and !o.dead and o.state == .asking and now > o.deadline) endAsk(i, 2);
    }
}

fn challenge(i: usize, id: u16, mode: u8, now: u64) void {
    const cl = &clients[i];
    const j = findById(id) orelse {
        putCode(cl, s_result, 1);
        return;
    };
    const t = &clients[j];
    if (j == i or t.state != .lobby) {
        putCode(cl, s_result, 1);
        return;
    }
    cl.state = .asking;
    cl.mode = mode;
    cl.peer = @intCast(j);
    cl.deadline = now + ask_timeout_ns;
    t.state = .asked;
    t.peer = @intCast(i);
    t.deadline = cl.deadline;
    var b: [5 + max_nick]u8 = undefined;
    b[0] = magic;
    b[1] = s_incoming;
    b[2] = @truncate(cl.id);
    b[3] = @truncate(cl.id >> 8);
    b[4] = cl.nick_len;
    @memcpy(b[5..][0..cl.nick_len], cl.name());
    if (mode == 0) {
        put(t, b[0 .. 5 + @as(usize, cl.nick_len)]);
    } else {
        var b2: [6 + max_nick]u8 = undefined;
        b2[0] = magic;
        b2[1] = s_incoming_mode;
        b2[2] = mode;
        @memcpy(b2[3..][0 .. 3 + @as(usize, cl.nick_len)], b[2 .. 5 + @as(usize, cl.nick_len)]);
        put(t, b2[0 .. 6 + @as(usize, cl.nick_len)]);
    }
    log(st_ask, "{s} challenges {s}", .{ cl.name(), t.name() });
    broadcastList();
}

fn answer(i: usize, yes: bool, now: u64) void {
    const cl = &clients[i];
    if (cl.state != .asked) return;
    const asker: usize = cl.peer;
    const a = &clients[asker];
    if (!a.used or a.state != .asking or a.peer != i) {
        cl.state = .lobby;
        broadcastList();
        return;
    }
    if (yes) {
        if (a.mode == 0) startMatch(asker, i, now) else startDraft(asker, i, a.mode == 2, now);
    } else {
        log(st_ask, "{s} declined {s}", .{ cl.name(), a.name() });
        cl.state = .lobby; // said NO: nothing to cancel on this side
        endAsk(asker, 0);
        return;
    }
    broadcastList();
}

// ---------------------------------------------------------------- PLACE

/// tell the sender his card did not pass; always returns true (a rejected card is not a protocol violation)
fn reject(cl: *Client, why: Reason, kind: u8) bool {
    put(cl, &[_]u8{ magic, s_reject, @backingInt(why), kind });
    log(st_warn, "{s}: card refused ({s})", .{ cl.name(), @tagName(why) });
    return true;
}

/// the button of a champion's or hero's ability (the snapshot of the match is loaded, the tick is already checked): it has
/// to be on the arena and ready, no press of it on its way, and the elixir of everything queued has to be there
fn handleAbility(cl: *Client, mi: usize, kind: core.Kind, tick: u64, kind_raw: u8) bool {
    const m = &matches[mi];
    const team: u8 = cl.team;
    const st = core.unit_defs[@backingInt(kind)].stats;
    if (!core.hasButton(st) or core.abilityWait(kind, team) != 0) return reject(cl, .ability, kind_raw);
    var reserved: u16 = 0;
    for (m.log[0..m.log_len]) |q| {
        if (q.team != team) continue;
        if (q.x == core.ab_x) {
            if (q.kind == kind) return reject(cl, .ability, kind_raw);
            reserved += core.unit_defs[@backingInt(q.kind)].stats.ab_cost;
        } else {
            reserved += core.unit_defs[@backingInt(q.kind)].stats.cost;
        }
    }
    if (core.elixir[team] < reserved + st.ab_cost) return reject(cl, .ability, kind_raw);
    if (m.log_len == m.log.len) return reject(cl, .busy, kind_raw);

    const cmd = Cmd{ .tick = tick, .kind = kind, .x = core.ab_x, .y = 0, .team = team };
    var pos = m.log_len;
    while (pos > 0 and (m.log[pos - 1].tick > cmd.tick or (m.log[pos - 1].tick == cmd.tick and m.log[pos - 1].team > cmd.team))) : (pos -= 1) {
        m.log[pos] = m.log[pos - 1];
    }
    m.log[pos] = cmd;
    m.log_len += 1;

    var out: [9]u8 = undefined;
    out[0] = magic;
    out[1] = s_placed;
    out[2] = kind_raw;
    out[3] = core.ab_x;
    out[4] = 0;
    for (0..4) |b| out[5 + b] = @truncate(tick >> @intCast(8 * b));
    put(&clients[m.players[1 - team]], &out);
    return true;
}

/// false = the packet is nonsense and the connection goes
fn handlePlace(i: usize, p: []const u8, now: u64) bool {
    const cl = &clients[i];
    const kind_raw = p[2];
    const x = p[3];
    const y = p[4];
    const is_ab = x == core.ab_x and y == 0;
    if (kind_raw >= core.unit_defs.len or (!is_ab and (x >= 18 or y >= 32))) return false;
    if (cl.state != .playing) return reject(cl, .not_playing, kind_raw);

    const mi: usize = cl.match;
    pump(mi, now); // the server tick has to be the real one before anything is compared
    const m = &matches[mi];
    if (!m.used) return true; // the match ended while pumping, END is already on its way

    var tick: u64 = 0;
    for (0..4) |k| tick |= @as(u64, p[5 + k]) << @intCast(8 * k);
    const kind: core.Kind = @fromBackingInt(kind_raw);
    const team: u8 = cl.team;

    core.load(&m.snap);
    if (tick < core.tick_no) return reject(cl, .stale, kind_raw);
    if (tick > core.tick_no + max_ahead) return reject(cl, .too_far, kind_raw);

    var in_deck = false;
    var in_hand = false;
    for (core.queue[team][0..8], 0..) |k, idx| {
        if (k != kind) continue;
        in_deck = true;
        in_hand = idx < 4;
    }
    if (!in_deck) return reject(cl, .not_in_deck, kind_raw);
    if (is_ab) return handleAbility(cl, mi, kind, tick, kind_raw);
    if (!in_hand) return reject(cl, .not_in_hand, kind_raw);

    // cards of this player that are still on their way: the same card cannot be queued twice,
    // and the elixir of everything queued has to be there
    var reserved: u16 = 0;
    for (m.log[0..m.log_len]) |q| {
        if (q.team != team) continue;
        if (q.x == core.ab_x) {
            reserved += core.unit_defs[@backingInt(q.kind)].stats.ab_cost;
            continue;
        }
        if (q.kind == kind) return reject(cl, .not_in_hand, kind_raw);
        reserved += core.unit_defs[@backingInt(q.kind)].stats.cost;
    }
    if (core.elixir[team] < reserved + core.unit_defs[@backingInt(kind)].stats.cost) return reject(cl, .no_elixir, kind_raw);

    switch (core.check(kind, x, y, team)) {
        .ok => {},
        .enemy_side => return reject(cl, .enemy_side, kind_raw),
        .no_elixir => return reject(cl, .no_elixir, kind_raw),
        .not_in_hand => return reject(cl, .not_in_hand, kind_raw),
        .bad_position => return reject(cl, .bad_position, kind_raw),
    }
    if (m.log_len == m.log.len) return reject(cl, .busy, kind_raw);

    // accepted: keep it for the server's own simulation (sorted by tick, then team) ...
    const cmd = Cmd{ .tick = tick, .kind = kind, .x = x, .y = y, .team = team };
    var pos = m.log_len;
    while (pos > 0 and (m.log[pos - 1].tick > cmd.tick or (m.log[pos - 1].tick == cmd.tick and m.log[pos - 1].team > cmd.team))) : (pos -= 1) {
        m.log[pos] = m.log[pos - 1];
    }
    m.log[pos] = cmd;
    m.log_len += 1;
    m.placed[team] +|= 1;

    // ... and pass it on to the other player
    var out: [9]u8 = undefined;
    out[0] = magic;
    out[1] = s_placed;
    out[2] = kind_raw;
    out[3] = x;
    out[4] = y;
    for (0..4) |b| out[5 + b] = @truncate(tick >> @intCast(8 * b));
    put(&clients[m.players[1 - team]], &out);
    return true;
}

// ---------------------------------------------------------------- packets

fn validNick(nick: []const u8) bool {
    for (nick) |ch| {
        if (ch < 0x20 or ch == 0x7F) return false;
    }
    return std.unicode.utf8ValidateSlice(nick);
}

/// 8 different cards: no card twice (an evolution or a hero counts as its plain card). Three special places: at most 2
/// evolutions, at most 2 heroes / champions together (they share the hero places), and 3 of all of them together. So a
/// deck holds 2 champions and 1 evolution, or 2 evolutions and 1 champion, or 1 hero and 1 champion ...
fn validDeck(cards: []const u8) bool {
    var seen: [256]bool = @splat(false);
    var seen_base: [256]bool = @splat(false);
    var evo: u8 = 0;
    var hero: u8 = 0; // heroes and champions
    for (cards) |k| {
        if (k >= core.unit_defs.len or seen[k]) return false;
        seen[k] = true;
        const b = base_of[k];
        if (seen_base[b]) return false;
        seen_base[b] = true;
        if (core.unit_defs[k].stats.champ != 0) {
            hero += 1;
            continue;
        }
        switch (variant_of[k]) {
            1 => evo += 1,
            2 => hero += 1,
            else => {},
        }
    }
    return evo <= 2 and hero <= 2 and evo + hero <= 3;
}

/// -1 broken, 0 need more bytes, otherwise the length of the packet (the magic is checked first)
fn packetLen(b: []const u8) isize {
    if (b[0] != magic) return -1;
    if (b.len < 2) return 0;
    return switch (b[1]) {
        t_hello => if (b.len < 3) 0 else 3 + @as(isize, b[2]),
        t_list, t_cancel, t_leave, t_deck_random => 2,
        t_challenge => 4,
        t_challenge_mode => 5,
        t_pick => 3,
        t_answer => 3,
        t_place => 9,
        t_deck => 10,
        else => -1,
    };
}

fn hello(i: usize, p: []const u8) bool {
    const cl = &clients[i];
    const n = p[2];
    if (cl.state != .hello or n == 0 or n > max_nick or !validNick(p[3..][0..n])) return false;
    @memcpy(cl.nick[0..n], p[3..][0..n]);
    cl.nick_len = n;
    cl.id = next_id;
    next_id +%= 1;
    if (next_id == 0) next_id = 1;
    cl.state = .lobby;
    log(st_join, "{s} joined  ·  {d} online", .{ cl.name(), online() });
    broadcastList();
    return true;
}

/// false = protocol violation, the connection goes
fn handle(i: usize, p: []const u8, now: u64) bool {
    const cl = &clients[i];
    if (cl.state == .hello and p[1] != t_hello) return false;
    switch (p[1]) {
        t_hello => return hello(i, p),
        t_list => if (cl.state == .lobby) sendList(i),
        t_challenge => if (cl.state == .lobby) challenge(i, @as(u16, p[2]) | (@as(u16, p[3]) << 8), 0, now),
        t_challenge_mode => {
            if (p[4] > 2) return false;
            if (cl.state == .lobby) challenge(i, @as(u16, p[2]) | (@as(u16, p[3]) << 8), p[4], now);
        },
        t_pick => {
            if (p[2] > 1) return false;
            if (cl.state == .drafting and matches[cl.match].used and matches[cl.match].round % 2 == cl.team) draftPick(cl.match, p[2], now);
        },
        t_answer => answer(i, p[2] == 1, now),
        t_cancel => if (cl.state == .asking) endAsk(i, null),
        t_leave => if (cl.state == .playing or cl.state == .drafting) abandon(cl.match, cl.team, true),
        t_place => return handlePlace(i, p, now),
        t_deck => {
            if (!validDeck(p[2..10])) return false;
            if (cl.state == .playing or cl.state == .drafting) return true; // the deck of a running match cannot change
            @memcpy(cl.deck[0..8], p[2..10]);
            cl.has_deck = true;
        },
        t_deck_random => {
            if (cl.state != .playing and cl.state != .drafting) cl.has_deck = false;
        },
        else => return false,
    }
    return true;
}

fn readClient(i: usize, now: u64) void {
    const cl = &clients[i];
    const n = c.recv(cl.fd, cl.rx[cl.rx_len..].ptr, cl.rx.len - cl.rx_len, 0);
    if (n == 0) {
        cl.dead = true;
        return;
    }
    if (n < 0) {
        const e = errno();
        if (e != c.EAGAIN and e != c.EINTR) cl.dead = true;
        return;
    }
    cl.rx_len += @intCast(n);
    while (cl.rx_len > 0 and !cl.dead) {
        const need = packetLen(cl.rx[0..cl.rx_len]);
        if (need < 0) {
            cl.dead = true;
            return;
        }
        const len: usize = @intCast(need);
        if (len == 0 or cl.rx_len < len) break;
        if (!handle(i, cl.rx[0..len], now)) {
            cl.dead = true;
            return;
        }
        for (0..cl.rx_len - len) |k| cl.rx[k] = cl.rx[len + k];
        cl.rx_len -= len;
    }
}

// ---------------------------------------------------------------- connections

fn drop(i: usize) void {
    const cl = &clients[i];
    switch (cl.state) {
        .asking => endAsk(i, null),
        .asked => {
            const a = &clients[cl.peer];
            if (a.used and a.state == .asking and a.peer == i) endAsk(cl.peer, 1);
        },
        .playing, .drafting => {
            if (matches[cl.match].used) abandon(cl.match, cl.team, false);
        },
        else => {},
    }
    const was_in = cl.state != .hello;
    if (was_in) log(st_leave, "{s} left", .{cl.name()});
    _ = c.close(cl.fd);
    cl.* = .{};
    if (was_in) log(st_info, "{d} online", .{online()});
    broadcastList();
}

fn reap() void {
    var again = true;
    while (again) {
        again = false;
        for (&clients, 0..) |*o, i| {
            if (o.used and o.dead) {
                drop(i);
                again = true;
            }
        }
    }
}

fn acceptAll(lfd: c_int) void {
    while (true) {
        const fd = c.accept4(lfd, null, null, c.SOCK_NONBLOCK);
        if (fd < 0) return;
        var slot: usize = 0;
        while (slot < max_clients and clients[slot].used) : (slot += 1) {}
        if (slot == max_clients) {
            _ = c.close(fd);
            continue;
        }
        const one: c_int = 1;
        _ = c.setsockopt(fd, c.IPPROTO_TCP, c.TCP_NODELAY, &one, 4);
        _ = c.setsockopt(fd, c.SOL_SOCKET, c.SO_KEEPALIVE, &one, 4);
        clients[slot] = .{ .used = true, .fd = fd };
    }
}

// ---------------------------------------------------------------- main

pub export fn main(argc: c_int, argv: [*]const [*:0]const u8) c_int {
    use_color = c.isatty(1) == 1;
    var port = default_port;
    if (argc > 1) {
        port = std.fmt.parseInt(u16, std.mem.span(argv[1]), 10) catch {
            log(st_warn, "usage: fol_server [port]", .{});
            return 2;
        };
    }
    core.snapshotInitial(); // core.reset() starts every match from this tower state

    const lfd = c.socket(c.AF_INET, c.SOCK_STREAM | c.SOCK_NONBLOCK, 0);
    if (lfd < 0) {
        log(st_warn, "socket failed", .{});
        return 1;
    }
    const one: c_int = 1;
    _ = c.setsockopt(lfd, c.SOL_SOCKET, c.SO_REUSEADDR, &one, 4);
    const addr = c.SockAddrIn{ .family = c.AF_INET, .port = std.mem.nativeToBig(u16, port), .addr = 0 };
    if (c.bind(lfd, &addr, @sizeOf(c.SockAddrIn)) < 0 or c.listen(lfd, 16) < 0) {
        log(st_warn, "cannot listen on port {d} (already in use?)", .{port});
        return 1;
    }
    banner(port);

    var pf: [max_clients + 1]c.PollFd = undefined;
    var who: [max_clients + 1]usize = undefined;
    while (true) {
        pf[0] = .{ .fd = lfd, .events = c.POLLIN, .revents = 0 };
        var n: usize = 1;
        for (&clients, 0..) |*o, i| {
            if (!o.used) continue;
            pf[n] = .{ .fd = o.fd, .events = c.POLLIN | (if (o.tx_len > 0) @as(i16, c.POLLOUT) else 0), .revents = 0 };
            who[n] = i;
            n += 1;
        }
        var any_match = false;
        for (&matches) |*m| {
            if (m.used) any_match = true; // a draft also needs the short poll: its 20 s timeouts
        }
        _ = c.poll(&pf, n, if (any_match) 10 else 200);

        if (pf[0].revents != 0) acceptAll(lfd);
        const now = nowNs();
        for (1..n) |k| {
            const cl = &clients[who[k]];
            if (cl.used and !cl.dead and pf[k].revents & (c.POLLIN | c.POLLERR | c.POLLHUP) != 0) readClient(who[k], now);
        }
        checkAsks(now);
        checkDrafts(now);
        for (&matches, 0..) |*m, mi| {
            if (m.used and !m.drafting) pump(mi, now);
        }
        for (&clients) |*o| {
            if (o.used and o.tx_len > 0) flush(o);
        }
        reap();
    }
}
