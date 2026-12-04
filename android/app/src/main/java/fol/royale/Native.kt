package fol.royale

/** Thin wrapper over libclash.so (built from zig/jni.zig). All values are plain ints. */
object Native {
    // seeds come from OS entropy, never from the clock
    private val rnd = java.security.SecureRandom()

    init {
        System.loadLibrary("clash")
        // runs once per process: remembers the start state and deals the first decks
        boot(rnd.nextLong(), rnd.nextLong(), rnd.nextLong())
    }

    external fun boot(deck0: Long, deck1: Long, bot: Long)
    external fun resetWith(deck0: Long, deck1: Long, bot: Long)

    /** new game: arena back to start, fresh random decks (new seeds for each stream) */
    fun reset() = resetWith(rnd.nextLong(), rnd.nextLong(), rnd.nextLong())

    external fun step()

    // ---- play against a player (Zig keeps the match, Kotlin only moves the bytes of the socket)
    /** your own deck for the next friendly fight / online match: netDeckClear, then the 8 cards (fewer than 8 = a random deck) */
    external fun netDeckClear()
    external fun netDeckPut(slot: Int, kind: Int)
    /** a match through the lobby server (its START packet): team 0 / 1, the seed, mirror = 1 when both play the staged deck */
    external fun netServer(team: Int, seed: Long, mirror: Int)
    /** the server refused your card `kind`: its see-through token goes away */
    external fun netReject(kind: Int)
    /** the server refused the ability button of champion `kind` */
    external fun netRejectAbility(kind: Int)

    // ---- champion / hero abilities (update 13, 16): the press lands 20 ticks later, like a card
    /** the n-th (0, 1) card of your deck whose champion / hero is on the arena now, by card number (-1 = none): its button is shown */
    external fun abilityKind(n: Int): Int
    /** field: 0 elixir cost, 1 ticks of cooldown left, 2 cooldown in total, 3 ticks until your press lands (0 = none on its way),
     *  4 ticks of the effect left, 5 souls (skeleton king), 6 1 when the button can be pressed now, 7 1 when the ability is spent (one use) */
    external fun abilityInfo(kind: Int, field: Int): Int
    /** 1 = the press is on its way, 0 = refused (cooling down, no elixir, a press is already on its way) */
    external fun abilityPress(kind: Int): Int
    /** team of this phone in the common frame (host 0, client 1, server match 0 or 1); replays are kept in this frame */
    external fun netTeam(): Int
    /** host: a client has connected; the match starts as soon as it has sent its deck (netState() becomes 1) */
    fun host() = netHost(rnd.nextLong(), rnd.nextLong())
    external fun netHost(seed0: Long, seed1: Long)
    /** client: connected to the host, the match starts when its packet arrives (netState() == 1) */
    external fun netJoin()
    /** a byte from the socket; call it on the same thread that calls step() */
    external fun netFeed(b: Int)
    /** next byte for the socket, -1 when nothing is waiting */
    external fun netTx(): Int
    /** 0 waiting for the match to start (a host waits for the deck of the client), 1 running */
    external fun netState(): Int
    /** 0 bot, 1 host, 2 client, 3 replay, 4 through the server */
    external fun netMode(): Int
    /** 1 if the two simulations may have drifted apart */
    external fun netDesync(): Int
    /** "Again" pressed in a match against a player */
    fun again() = netAgain(rnd.nextLong(), rnd.nextLong())
    external fun netAgain(seed0: Long, seed1: Long)
    /** the n of "Again n/2" */
    external fun againCount(): Int
    /** your cards that have not landed yet: 0 x, 1 y (world units), 2 kind, 3 ticks left, 4 delay */
    external fun pendingCount(): Int
    external fun pending(i: Int, field: Int): Int

    // ---- replays: build the file of the finished match / play a file
    external fun replayBuild(): Int
    external fun replayByte(i: Int): Int
    external fun replayClear()
    external fun replayPut(b: Int)
    /** 1 = started, 0 = broken file */
    external fun replayPlay(): Int

    /** the card lands 20 ticks later. 0 ok, 1 bad position, 2 enemy side, 3 no elixir, 4 not in hand, 5 not allowed now */
    external fun place(kind: Int, x: Int, y: Int): Int

    /** like place() but nothing is spent or spawned, elixir is not checked: 0 ok, 1 bad position, 2 enemy side, 4 not in hand */
    external fun canPlace(kind: Int, x: Int, y: Int): Int

    /** 1 if you may deploy on this cell now (own half + pocket of a destroyed enemy princess tower); y = 0 is your back row */
    external fun deployCell(x: Int, y: Int): Int

    /** 1 if the card can be played on any cell of the arena (miner) */
    external fun defAnywhere(i: Int): Int

    /** footprint of a card in tiles: axis 0 = width (x), 1 = height (y) */
    external fun defFootprint(i: Int, axis: Int): Int

    /** 0 running, 1 win, 2 lose, 3 draw */
    external fun outcome(): Int
    external fun secondsLeft(): Int
    external fun overtime(): Int
    external fun doubleElixir(): Int
    external fun elixir(team: Int): Int

    /** slot 0..3 = hand, 4 = next card */
    external fun handKind(slot: Int): Int

    /** the 8 cards of a deck: side 0 = yours, 1 = the enemy's, slot 0..7 (queue order) */
    external fun deckKind(side: Int, slot: Int): Int

    /** put a card into a deck: side 0 = yours, 1 = the enemy's, slot 0..7 */
    external fun setDeck(side: Int, slot: Int, kind: Int)
    external fun defCount(): Int
    external fun defCost(i: Int): Int
    external fun evoLeft(i: Int, team: Int): Int
    external fun evoDone(i: Int, team: Int): Int
    external fun defIsSpell(i: Int): Int

    external fun cell(row: Int, col: Int): Int
    external fun towerCount(): Int
    /** 0 x, 1 y, 2 half, 3 hp, 4 maxHp, 5 team, 6 king, 7 active, 8 frozen, 9 slowed */
    external fun tower(i: Int, field: Int): Int
    external fun unitCount(): Int
    /** 0 x, 1 y, 2 prevX, 3 prevY, 4 team, 5 hp, 6 maxHp, 7 shield, 8 maxShield, 9 unused, 10 state, 11 size, 12 fly, 13 kind, 14 isBuilding, 15 slowed,
     *  16 beam stage (0 none, 1..3), 17 / 19 x / y of the beam target, 20 1 while a miner digs, 18 card whose picture to draw (-1 none),
     *  21 id, 22 ticks until its next hit, 23 ticks between hits, 24 id of the unit it is hitting (0 = none or a tower), 25 splash radius, 26 1 while raging */
    external fun unit(i: Int, field: Int): Int
    external fun shotCount(): Int
    /** 0 x, 1 y, 2 team, 3 icy (1 = blue ice shot), 4 card that fired it (-1 tower / helper), 5 / 6 start x / y, 7 / 8 target x / y, 9 1 = tower shot */
    external fun shot(i: Int, field: Int): Int
    /** bombs on the ground that explode later (balloon): 0 x, 1 y, 2 team, 3 ticks left, 4 delay in total, 5 radius */
    external fun blastCount(): Int
    external fun blast(i: Int, field: Int): Int
    /** rage zones left by dead lumberjacks: 0 x, 1 y, 2 team, 3 ticks left, 4 ticks in total, 5 radius (world units) */
    external fun rageCount(): Int
    external fun rage(i: Int, field: Int): Int
    /** spells at work on the ground (arrows, poison, tornado ...): 0 x, 1 y, 2 team, 3 ticks left, 4 ticks in total, 5 radius (world units), 6 card, 7 mechanic, 8 ticks before it starts */
    external fun zoneCount(): Int
    external fun zone(i: Int, field: Int): Int
    external fun projectileCount(): Int
    /** spell on its way: 0 x, 1 y, 2 team, 3 card, 4 / 5 start x / y, 6 / 7 landing x / y */
    external fun projectile(i: Int, field: Int): Int
    /** 0..1000: how full the next elixir drop is */
    external fun elixirProgress(): Int
}
