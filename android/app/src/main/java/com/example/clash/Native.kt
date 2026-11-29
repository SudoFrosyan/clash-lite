package com.example.clash

/** Thin wrapper over libclash.so (built from zig/jni.zig). All values are plain ints. */
object Native {
    init {
        System.loadLibrary("clash")
        boot() // runs once per process: remembers the start state for reset()
    }

    external fun boot()
    external fun reset()
    external fun step()

    /** 0 ok, 1 bad position, 2 enemy side, 3 no elixir, 4 not in hand */
    external fun place(kind: Int, x: Int, y: Int): Int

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
    /** 0 x, 1 y, 2 half, 3 hp, 4 maxHp, 5 team, 6 king, 7 active */
    external fun tower(i: Int, field: Int): Int
    external fun unitCount(): Int
    /** 0 x, 1 y, 2 prevX, 3 prevY, 4 team, 5 hp, 6 maxHp, 7 shield, 8 maxShield, 9 glyph, 10 state, 11 size, 12 fly, 13 kind, 14 isBuilding, 15 slowed */
    external fun unit(i: Int, field: Int): Int
    external fun shotCount(): Int
    external fun shot(i: Int, field: Int): Int
    external fun projectileCount(): Int
    external fun projectile(i: Int, field: Int): Int
}
