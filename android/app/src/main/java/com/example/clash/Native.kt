package com.example.clash

/** Thin wrapper over libclash.so (built from zig/jni.zig). All values are plain ints. */
object Native {
    init {
        System.loadLibrary("clash")
        // runs once per process: seeds the RNG from the clock (random decks every launch) and remembers the start state
        boot(System.nanoTime() xor (System.currentTimeMillis() shl 20))
    }

    external fun boot(seed: Long)
    external fun reset()
    external fun step()

    /** 0 ok, 1 bad position, 2 enemy side, 3 no elixir, 4 not in hand */
    external fun place(kind: Int, x: Int, y: Int): Int

    /** like place() but nothing is spent or spawned, elixir is not checked: 0 ok, 1 bad position, 2 enemy side, 4 not in hand */
    external fun canPlace(kind: Int, x: Int, y: Int): Int

    /** 1 if you may deploy on this cell now (own half + pocket of a destroyed enemy princess tower); y = 0 is your back row */
    external fun deployCell(x: Int, y: Int): Int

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
    external fun defCount(): Int
    external fun defCost(i: Int): Int
    external fun defIsSpell(i: Int): Int
    external fun defGlyph(i: Int): Int

    external fun cell(row: Int, col: Int): Int
    external fun towerCount(): Int
    /** 0 x, 1 y, 2 half, 3 hp, 4 maxHp, 5 team, 6 king, 7 active, 8 frozen, 9 slowed */
    external fun tower(i: Int, field: Int): Int
    external fun unitCount(): Int
    /** 0 x, 1 y, 2 prevX, 3 prevY, 4 team, 5 hp, 6 maxHp, 7 shield, 8 maxShield, 9 glyph, 10 state, 11 size, 12 fly, 13 kind, 14 isBuilding, 15 slowed, 16 deploy ticks left (>0 = see-through token), 17 deploy time */
    external fun unit(i: Int, field: Int): Int
    external fun shotCount(): Int
    /** 0 x, 1 y, 2 team, 3 icy (1 = blue ice shot) */
    external fun shot(i: Int, field: Int): Int
    external fun projectileCount(): Int
    external fun projectile(i: Int, field: Int): Int
}
