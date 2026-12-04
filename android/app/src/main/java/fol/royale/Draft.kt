package fol.royale

import java.util.Random

/**
 * Mirror battle: both players play ONE shared deck of 8 cards and pick it together, 4 cards each.
 * Every round the picker gets two cards and takes one, the other is thrown away.
 *
 * special = false: plain deck, you and the bot alternate.
 * special = true: the first three places of the deck are the evolution / hero places:
 *   round 0 (you)  : place 1 (hero)       - two hero cards
 *   round 1 (bot)  : place 0 (evolution)  - two evolutions, nothing else (the other player only gets evolutions)
 *   round 2 (you)  : place 2 (universal)  - hero or evolution cards, you choose (this player sees both kinds)
 *   rounds 3..7    : normal cards, bot, you, bot, you, bot (4 cards each in all)
 * Both players then play the same deck with the same shuffle (same start hand and rotation).
 */
class Draft(
    val special: Boolean,
    private val rnd: Random,
    private val normal: List<Int>,
    private val evo: List<Int>,
    private val hero: List<Int>,
    private val baseOf: (Int) -> Int,
) {
    val deck = IntArray(8) { -1 }
    var round = 0
        private set
    val done get() = round >= 8
    private val used = HashSet<Int>()
    var offered = IntArray(2)
        private set

    /** 0 = you, 1 = the bot */
    fun picker(): Int = if (!special) round % 2 else when (round) {
        0 -> 0
        1 -> 1
        2 -> 0
        else -> if ((round - 3) % 2 == 0) 1 else 0
    }

    fun slot(): Int = if (special && round < 3) intArrayOf(1, 0, 2)[round]
    else (if (special) (3..7) else (0..7)).first { deck[it] < 0 }

    fun title(): String = if (special && round < 3) {
        arrayOf("Место героя", "Место эволюции", "Универсальное место")[round]
    } else "Карта"

    private fun gen() {
        if (done) return
        val pool = when {
            special && round == 0 -> hero
            special && round == 1 -> evo
            special && round == 2 -> evo + hero
            else -> normal
        }.filter { baseOf(it) !in used }
        if (pool.isEmpty()) {
            offered = intArrayOf(-1, -1)
            return
        }
        val a = pool[rnd.nextInt(pool.size)]
        var b = a
        var tries = 0
        while (baseOf(b) == baseOf(a) && tries++ < 60) b = pool[rnd.nextInt(pool.size)]
        offered = intArrayOf(a, b)
    }

    fun pick(i: Int) {
        if (done) return
        val k = offered[i.coerceIn(0, 1)]
        if (k < 0) return
        deck[slot()] = k
        used.add(baseOf(k))
        round++
        gen()
    }

    fun botPick() = pick(rnd.nextInt(2))

    init { gen() }
}
