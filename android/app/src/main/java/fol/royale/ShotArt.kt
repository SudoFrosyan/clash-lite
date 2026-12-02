package fol.royale

import android.graphics.Canvas
import android.graphics.Path
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.sin

/**
 * How every kind of shot looks in flight. Everything is computed from where the shot started, where it is and
 * where it is going, so nothing has to be remembered between frames.
 */
class ShotArt(private val ink: Ink) {
    companion object {
        const val NONE = 0
        const val BULLET = 1   // musketeer: a quick spark with a streak
        const val TRACER = 2   // flying machine: orange tracer
        const val DART = 3     // dart goblin
        const val ARROW = 4    // archers
        const val FIRE_ARROW = 5 // princess: burning arrow
        const val SPEAR = 6    // spear goblins
        const val FIRE = 7     // wizard, furnace: fireball
        const val DRAGON = 8   // baby dragon: big flame
        const val EMBER = 9    // lava pups: small red ember
        const val ICE = 10     // ice wizard: shard
        const val MAGIC = 11   // witch: violet orb with orbiting sparks
        const val BOMB = 12    // bomber: lobbed black bomb
        const val ROCK = 13    // bowler: rolling boulder
        const val AXE = 14     // executioner: spinning axe
        const val DARK = 15    // minions: dark bolt
        const val BALL = 16    // cannons: iron ball
        const val KING = 17    // king tower: heavy ball
        const val TOWER = 18   // princess tower: arrow
        const val ORB = 19     // sparky: crackling ball

        fun styleOf(id: String): Int = when (id) {
            "musketeer", "three_musketeers" -> BULLET
            "flying_machine" -> TRACER
            "dart_goblin" -> DART
            "archers" -> ARROW
            "princess" -> FIRE_ARROW
            "spear_goblins" -> SPEAR
            "wizard", "furnace" -> FIRE
            "baby_dragon" -> DRAGON
            "lava_hound" -> EMBER
            "ice_wizard" -> ICE
            "witch" -> MAGIC
            "bomber" -> BOMB
            "bowler" -> ROCK
            "executioner" -> AXE
            "minions", "minion_horde", "mega_minion" -> DARK
            "cannon", "cannon_cart", "royal_giant" -> BALL
            "sparky", "zappies", "electro_dragon", "tesla" -> ORB
            "firecracker", "hunter" -> BULLET
            "skeleton_dragons" -> FIRE
            "goblin_demolisher", "mortar", "bomb_tower" -> BOMB
            "magic_archer", "x_bow" -> ARROW
            "mother_witch", "spirit_empress" -> MAGIC
            else -> NONE
        }

        // how high a shot arcs, as a part of the distance it flies
        private val lob = floatArrayOf(0f, 0f, 0f, 0.05f, 0.12f, 0.12f, 0.1f, 0.04f, 0.05f, 0.04f, 0.04f, 0f, 0.2f, 0f, 0.1f, 0f, 0.03f, 0.03f, 0.14f, 0f)
        private val muzzle = booleanArrayOf(false, true, true, false, false, false, false, false, false, false, false, false, false, false, false, false, true, true, false, true)
    }

    var tile = 1f
    var now = 0L
    private val path = Path()

    fun draw(c: Canvas, style: Int, x: Float, y: Float, ox: Float, oy: Float, tx: Float, ty: Float, team: Int) {
        if (style <= NONE || style >= lob.size) return
        val t = tile
        val total = max(hypot(tx - ox, ty - oy), 1f)
        val done = hypot(x - ox, y - oy)
        val f = (done / total).coerceIn(0f, 1f)
        val arcH = lob[style] * total
        val lift = sin(PIF * f) * arcH

        if (muzzle[style] && done < t * 0.55f) {
            val k = 1f - done / (t * 0.55f)
            ink.disc(c, ox, oy, t * 0.32f * k, Pal.alpha(0xFFFFE9A8.toInt(), 0.85f * k))
        }
        if (arcH > t * 0.25f) {
            ink.fill.shader = null
            ink.fill.color = 0x40000000
            c.drawOval(x - t * 0.18f, y - t * 0.07f, x + t * 0.18f, y + t * 0.07f, ink.fill)
        }

        var dx = tx - x
        var dy = ty - y
        var dd = hypot(dx, dy)
        if (dd < 1f) {
            dx = tx - ox
            dy = ty - oy
            dd = max(hypot(dx, dy), 1f)
        }
        val hx = dx / dd * total
        val hy = dy / dd * total - arcH * PIF * cos(PIF * f)
        val deg = atan2(hy, hx) * 57.29578f

        c.save()
        c.translate(x, y - lift)
        c.rotate(deg)
        when (style) {
            BULLET -> bullet(c, team, false)
            TRACER -> bullet(c, team, true)
            DART -> dart(c, team)
            ARROW -> arrow(c, team, t * 0.95f, false)
            FIRE_ARROW -> arrow(c, team, t * 0.95f, true)
            SPEAR -> spear(c, team)
            FIRE -> fireball(c, 1f, 0xFFFF6A13.toInt(), 0xFFFFC93C.toInt(), 4)
            DRAGON -> fireball(c, 1.45f, 0xFFFF4A17.toInt(), 0xFFFFB02E.toInt(), 6)
            EMBER -> fireball(c, 0.6f, 0xFFE8391D.toInt(), 0xFFFF9A2E.toInt(), 3)
            ICE -> ice(c)
            MAGIC -> magic(c)
            BOMB -> bomb(c, deg)
            ROCK -> rock(c, f)
            AXE -> axe(c)
            DARK -> dark(c)
            BALL -> ball(c, 1f, false)
            KING -> ball(c, 1.5f, true)
            TOWER -> arrow(c, team, t * 0.72f, false, 0.62f)
            ORB -> orb(c)
        }
        c.restore()
    }

    // ------------------------------------------------------------------ shapes, all drawn along +x around (0, 0)

    private fun bullet(c: Canvas, team: Int, tracer: Boolean) {
        val len = tile * (if (tracer) 0.7f else 1.0f)
        val col = if (tracer) 0xFFFFC857.toInt() else Pal.teamL(team)
        for (k in 0 until 4) {
            ink.line.strokeWidth = ink.dp(2.8f) * (1f - k * 0.18f)
            ink.line.color = Pal.alpha(col, 0.6f * (1f - k / 4f))
            c.drawLine(-len * (k + 1) / 4f, 0f, -len * k / 4f, 0f, ink.line)
        }
        ink.disc(c, 0f, 0f, ink.dp(3.6f), Pal.INK)
        ink.disc(c, 0f, 0f, ink.dp(2.5f), 0xFFFFE08A.toInt())
        ink.disc(c, 0f, 0f, ink.dp(1.1f), 0xFFFFFFFF.toInt())
    }

    private fun feathers(c: Canvas, x: Float, team: Int, size: Float) {
        ink.line.strokeWidth = ink.dp(2f)
        ink.line.color = Pal.teamL(team)
        c.drawLine(x, 0f, x - size, -size * 0.8f, ink.line)
        c.drawLine(x, 0f, x - size, size * 0.8f, ink.line)
        c.drawLine(x + size * 0.9f, 0f, x - size * 0.1f, -size * 0.8f, ink.line)
        c.drawLine(x + size * 0.9f, 0f, x - size * 0.1f, size * 0.8f, ink.line)
    }

    // k: size of the whole arrow (the head, the feathers and the shaft width), the tower's arrows are small
    private fun arrow(c: Canvas, team: Int, len: Float, fire: Boolean, k: Float = 1f) {
        val t = tile * k
        val h = len / 2f
        ink.line.strokeWidth = ink.dp(3.8f) * k
        ink.line.color = Pal.INK
        c.drawLine(-h, 0f, h, 0f, ink.line)
        ink.line.strokeWidth = ink.dp(1.9f) * k
        ink.line.color = 0xFFB87C42.toInt()
        c.drawLine(-h, 0f, h, 0f, ink.line)
        feathers(c, -h, team, t * 0.1f)
        path.reset()
        path.moveTo(h - t * 0.03f, -t * 0.1f)
        path.lineTo(h + t * 0.22f, 0f)
        path.lineTo(h - t * 0.03f, t * 0.1f)
        path.close()
        ink.fill.shader = null
        ink.fill.color = Pal.STEEL
        c.drawPath(path, ink.fill)
        ink.line.strokeWidth = ink.dp(1.4f) * k
        ink.line.color = Pal.INK
        c.drawPath(path, ink.line)
        if (fire) {
            for (j in 1..3) ink.disc(c, -h - j * t * 0.15f, sin(now * 0.03f + j) * t * 0.04f, t * 0.12f * (1f - j * 0.2f), Pal.alpha(0xFFFF7A18.toInt(), 0.75f - j * 0.18f))
            ink.disc(c, h + t * 0.05f, 0f, t * 0.17f, Pal.alpha(0xFFFF6A13.toInt(), 0.85f))
            ink.disc(c, h + t * 0.07f, 0f, t * 0.09f, 0xFFFFD54A.toInt())
        }
    }

    private fun spear(c: Canvas, team: Int) {
        val t = tile
        val h = t * 0.55f
        ink.line.strokeWidth = ink.dp(3.6f)
        ink.line.color = Pal.INK
        c.drawLine(-h, 0f, h, 0f, ink.line)
        ink.line.strokeWidth = ink.dp(1.8f)
        ink.line.color = 0xFF9A6A3A.toInt()
        c.drawLine(-h, 0f, h, 0f, ink.line)
        disc3(c, -h, team, t)
        path.reset()
        path.moveTo(h - t * 0.05f, 0f)
        path.lineTo(h + t * 0.04f, -t * 0.09f)
        path.lineTo(h + t * 0.3f, 0f)
        path.lineTo(h + t * 0.04f, t * 0.09f)
        path.close()
        ink.fill.shader = null
        ink.fill.color = Pal.STEEL
        c.drawPath(path, ink.fill)
        ink.line.strokeWidth = ink.dp(1.4f)
        ink.line.color = Pal.INK
        c.drawPath(path, ink.line)
    }

    /** the tuft at the back of a spear */
    private fun disc3(c: Canvas, x: Float, team: Int, t: Float) {
        ink.disc(c, x, 0f, t * 0.07f, Pal.teamL(team))
        ink.ring(c, x, 0f, t * 0.07f, ink.dp(1.2f), Pal.INK)
    }

    private fun dart(c: Canvas, team: Int) {
        val t = tile
        val h = t * 0.3f
        ink.line.strokeWidth = ink.dp(3f)
        ink.line.color = Pal.INK
        c.drawLine(-h, 0f, h, 0f, ink.line)
        ink.line.strokeWidth = ink.dp(1.4f)
        ink.line.color = 0xFF3F9142.toInt()
        c.drawLine(-h, 0f, h, 0f, ink.line)
        feathers(c, -h, team, t * 0.07f)
        ink.disc(c, h + t * 0.02f, 0f, ink.dp(2.4f), Pal.INK)
        ink.disc(c, h + t * 0.02f, 0f, ink.dp(1.4f), 0xFFB9F6CA.toInt())
    }

    private fun fireball(c: Canvas, scale: Float, core: Int, mid: Int, trail: Int) {
        val t = tile * scale
        ink.disc(c, 0f, 0f, t * 0.36f, Pal.alpha(core, 0.28f))
        for (k in trail downTo 1) {
            val j = sin(now * 0.03f + k * 1.7f) * t * 0.06f
            ink.disc(c, -k * t * 0.16f, j, t * 0.2f * (1f - k * 0.12f), Pal.alpha(if (k % 2 == 0) mid else core, 0.8f - k * 0.1f))
        }
        ink.disc(c, 0f, 0f, t * 0.21f, core)
        ink.disc(c, 0f, 0f, t * 0.13f, mid)
        ink.disc(c, 0f, 0f, t * 0.05f, 0xFFFFFFFF.toInt())
    }

    private fun ice(c: Canvas) {
        val t = tile
        for (k in 1..3) {
            ink.disc(c, -k * t * 0.17f, sin(now * 0.02f + k) * t * 0.05f, t * 0.06f * (1.1f - k * 0.25f), Pal.alpha(0xFFFFFFFF.toInt(), 0.85f - k * 0.2f))
        }
        path.reset()
        path.moveTo(t * 0.3f, 0f)
        path.lineTo(0f, t * 0.13f)
        path.lineTo(-t * 0.22f, 0f)
        path.lineTo(0f, -t * 0.13f)
        path.close()
        ink.fill.shader = null
        ink.fill.color = 0xFFBFE9FF.toInt()
        c.drawPath(path, ink.fill)
        ink.line.strokeWidth = ink.dp(1.7f)
        ink.line.color = 0xFF1E6FB8.toInt()
        c.drawPath(path, ink.line)
        ink.line.strokeWidth = ink.dp(1f)
        ink.line.color = 0xFFFFFFFF.toInt()
        c.drawLine(-t * 0.12f, 0f, t * 0.2f, 0f, ink.line)
    }

    private fun magic(c: Canvas) {
        val t = tile
        for (k in 1..3) ink.disc(c, -k * t * 0.14f, 0f, t * 0.15f * (1f - k * 0.2f), Pal.alpha(0xFF7A35C9.toInt(), 0.6f - k * 0.15f))
        ink.disc(c, 0f, 0f, t * 0.2f, 0xFF4B1D8F.toInt())
        ink.ring(c, 0f, 0f, t * 0.2f, ink.dp(1.5f), Pal.INK)
        ink.disc(c, 0f, 0f, t * 0.11f, 0xFFD8AEFF.toInt())
        for (k in 0 until 3) {
            val a = now * 0.012f + k * 2.0944f
            ink.disc(c, cos(a) * t * 0.3f, sin(a) * t * 0.3f, ink.dp(1.8f), 0xFFF1DDFF.toInt())
        }
    }

    private fun bomb(c: Canvas, headingDeg: Float) {
        val t = tile
        c.rotate(-headingDeg)
        ink.disc(c, 0f, 0f, t * 0.23f, Pal.INK)
        ink.disc(c, 0f, 0f, t * 0.19f, 0xFF2B2B33.toInt())
        ink.disc(c, -t * 0.06f, -t * 0.07f, t * 0.06f, 0xFF7C7F8A.toInt())
        ink.line.strokeWidth = ink.dp(2f)
        ink.line.color = 0xFFC9A66B.toInt()
        path.reset()
        path.moveTo(t * 0.05f, -t * 0.17f)
        path.quadTo(t * 0.1f, -t * 0.3f, t * 0.2f, -t * 0.3f)
        c.drawPath(path, ink.line)
        val flick = ((now / 70L) % 2L) == 0L
        ink.disc(c, t * 0.2f, -t * 0.3f, t * 0.07f, if (flick) 0xFFFFE066.toInt() else 0xFFFF7A18.toInt())
        ink.disc(c, t * 0.2f, -t * 0.3f, t * 0.03f, 0xFFFFFFFF.toInt())
    }

    private fun rock(c: Canvas, f: Float) {
        val t = tile
        for (k in 1..3) ink.disc(c, -k * t * 0.22f, 0f, t * 0.2f * (1f - k * 0.2f), Pal.alpha(0xFFD9CDB0.toInt(), 0.45f - k * 0.1f))
        c.rotate(f * 900f)
        path.reset()
        val n = 7
        for (k in 0 until n) {
            val a = k * 6.2832f / n
            val rr = t * 0.3f * (0.82f + 0.35f * noise(k * 7 + 3))
            if (k == 0) path.moveTo(cos(a) * rr, sin(a) * rr) else path.lineTo(cos(a) * rr, sin(a) * rr)
        }
        path.close()
        ink.fill.shader = null
        ink.fill.color = 0xFF8F949C.toInt()
        c.drawPath(path, ink.fill)
        ink.line.strokeWidth = ink.dp(2f)
        ink.line.color = Pal.INK
        c.drawPath(path, ink.line)
        ink.line.strokeWidth = ink.dp(1.2f)
        ink.line.color = 0x66000000
        c.drawLine(-t * 0.12f, -t * 0.05f, t * 0.08f, t * 0.13f, ink.line)
        ink.disc(c, -t * 0.1f, -t * 0.1f, t * 0.05f, 0xFFC6CAD2.toInt())
    }

    /** the executioner's axe at a point, turned by `turn` degrees */
    fun drawAxeAt(c: Canvas, x: Float, y: Float, turn: Float) {
        c.save()
        c.translate(x, y)
        axe(c, turn)
        c.restore()
    }

    private fun axe(c: Canvas, turn: Float = (now * 0.9f) % 360f) {
        val t = tile
        c.rotate(turn % 360f)
        ink.line.strokeWidth = ink.dp(3.6f)
        ink.line.color = Pal.INK
        c.drawLine(-t * 0.3f, 0f, t * 0.3f, 0f, ink.line)
        ink.line.strokeWidth = ink.dp(1.8f)
        ink.line.color = 0xFF9A6A3A.toInt()
        c.drawLine(-t * 0.3f, 0f, t * 0.3f, 0f, ink.line)
        path.reset()
        path.moveTo(t * 0.14f, 0f)
        path.lineTo(t * 0.2f, -t * 0.3f)
        path.quadTo(t * 0.52f, -t * 0.2f, t * 0.52f, 0f)
        path.quadTo(t * 0.52f, t * 0.2f, t * 0.2f, t * 0.3f)
        path.close()
        ink.fill.shader = null
        ink.fill.color = Pal.STEEL
        c.drawPath(path, ink.fill)
        ink.line.strokeWidth = ink.dp(1.8f)
        ink.line.color = Pal.INK
        c.drawPath(path, ink.line)
    }

    private fun dark(c: Canvas) {
        val t = tile
        for (k in 1..3) ink.disc(c, -k * t * 0.13f, 0f, t * 0.14f * (1f - k * 0.2f), Pal.alpha(0xFF5B3FA8.toInt(), 0.55f - k * 0.13f))
        ink.disc(c, 0f, 0f, t * 0.18f, Pal.INK)
        ink.disc(c, 0f, 0f, t * 0.15f, 0xFF2A1A52.toInt())
        ink.ring(c, 0f, 0f, t * 0.15f, ink.dp(1.4f), 0xFF9B7BFF.toInt())
        ink.disc(c, -t * 0.04f, -t * 0.04f, t * 0.05f, 0xFFD9C8FF.toInt())
    }

    private fun ball(c: Canvas, scale: Float, king: Boolean) {
        val t = tile * scale
        for (k in 1..3) {
            val col = if (king) 0xFFFF9A3C.toInt() else 0xFFB9BEC6.toInt()
            ink.disc(c, -k * t * 0.2f, 0f, t * 0.12f * (1f - k * 0.2f), Pal.alpha(col, 0.55f - k * 0.13f))
        }
        ink.disc(c, 0f, 0f, t * 0.22f, Pal.INK)
        ink.disc(c, 0f, 0f, t * 0.18f, 0xFF3C3F48.toInt())
        ink.disc(c, -t * 0.06f, -t * 0.06f, t * 0.06f, 0xFF8A909B.toInt())
    }

    private fun orb(c: Canvas) {
        val t = tile
        val frame = (now / 55L).toInt()
        ink.disc(c, 0f, 0f, t * 0.46f, Pal.alpha(0xFF8FD8FF.toInt(), 0.25f))
        ink.disc(c, 0f, 0f, t * 0.32f, Pal.alpha(0xFFCFF1FF.toInt(), 0.4f))
        ink.line.strokeWidth = ink.dp(1.7f)
        ink.line.color = 0xFFE9F8FF.toInt()
        for (k in 0 until 7) {
            val a = noise(frame * 13 + k) * 6.2832f
            val len = t * (0.4f + 0.35f * noise(frame * 7 + k))
            val j = (noise(frame * 5 + k * 3) - 0.5f) * t * 0.25f
            path.reset()
            path.moveTo(0f, 0f)
            path.lineTo(cos(a) * len * 0.5f - sin(a) * j, sin(a) * len * 0.5f + cos(a) * j)
            path.lineTo(cos(a) * len, sin(a) * len)
            c.drawPath(path, ink.line)
        }
        ink.disc(c, 0f, 0f, t * 0.2f, 0xFFFFF3A0.toInt())
        ink.disc(c, 0f, 0f, t * 0.1f, 0xFFFFFFFF.toInt())
    }
}
