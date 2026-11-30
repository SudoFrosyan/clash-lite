package fol.royale

import android.graphics.Canvas
import android.graphics.Path
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.sin

internal const val PIF = 3.1415927f

internal fun easeOut(t: Float): Float {
    val u = 1f - t.coerceIn(0f, 1f)
    return 1f - u * u
}

internal fun easeIn(t: Float): Float {
    val u = t.coerceIn(0f, 1f)
    return u * u
}

internal fun smooth(t: Float): Float {
    val u = t.coerceIn(0f, 1f)
    return u * u * (3f - 2f * u)
}

internal fun lerp(a: Float, b: Float, t: Float) = a + (b - a) * t

/** overshoots a little and settles: used for things that pop in */
internal fun backOut(t: Float): Float {
    val u = t.coerceIn(0f, 1f) - 1f
    return 1f + 2.2f * u * u * u + 1.2f * u * u
}

/** out fast, back slowly: the shape of one blow, 0 -> 1 -> 0 */
internal fun hitPulse(t: Float): Float =
    if (t < 0.25f) easeOut(t / 0.25f) else 1f - smooth((t - 0.25f) / 0.75f)

/** cheap stable noise in 0..1 for a given number (no allocation, same result every frame) */
internal fun noise(seed: Int): Float {
    var x = seed * 374761393 + 668265263
    x = (x xor (x ushr 13)) * 1274126177
    x = x xor (x ushr 16)
    return (x and 0xFFFF) / 65535f
}

/**
 * Short-lived pictures: sparks, dust, rings, flashes, lightning, debris. They only exist on screen, the
 * simulation never reads them, so a rollback or a new match cannot change the game because of them.
 */
class Fx(private val ink: Ink) {
    companion object {
        const val SPARK = 0
        const val DUST = 1
        const val RING = 2
        const val STAR = 3
        const val BOLT = 4
        const val CHUNK = 5
        const val SCRATCH = 6
    }

    private class P(val type: Int, val x: Float, val y: Float, val born: Long, val life: Int) {
        var x2 = 0f
        var y2 = 0f
        var ang = 0f
        var size = 0f
        var color = 0
        var vx = 0f
        var vy = 0f
        var seed = 0
    }

    private val list = ArrayList<P>()
    private val rnd = java.util.Random()
    private val path = Path()
    var tile = 1f
    var now = 0L

    fun clear() = list.clear()

    private fun add(p: P) {
        if (list.size >= 360) list.removeAt(0)
        list.add(p)
    }

    private fun r(a: Float, b: Float) = a + (b - a) * rnd.nextFloat()

    // ------------------------------------------------------------------ makers

    fun spark(x: Float, y: Float, ang: Float, len: Float, color: Int, life: Int = 260) {
        val p = P(SPARK, x, y, now, life)
        p.ang = ang
        p.size = len
        p.color = color
        add(p)
    }

    /** n sparks flying out of one point */
    fun burst(x: Float, y: Float, len: Float, n: Int, color: Int, life: Int = 280) {
        val off = rnd.nextFloat() * 6.28f
        for (k in 0 until n) spark(x, y, off + k * 6.2832f / n + r(-0.25f, 0.25f), len * r(0.7f, 1.2f), color, life)
    }

    fun dust(x: Float, y: Float, size: Float, vx: Float, vy: Float, color: Int = 0xFFE7DCC2.toInt(), life: Int = 460) {
        val p = P(DUST, x, y, now, life)
        p.size = size
        p.vx = vx
        p.vy = vy
        p.color = color
        add(p)
    }

    fun puffs(x: Float, y: Float, rad: Float, n: Int, color: Int = 0xFFE7DCC2.toInt()) {
        for (k in 0 until n) {
            val a = rnd.nextFloat() * 6.28f
            dust(x + cos(a) * rad * 0.4f, y + sin(a) * rad * 0.3f, rad * r(0.45f, 0.75f), cos(a) * rad * r(0.4f, 1.1f), sin(a) * rad * r(0.2f, 0.8f) - rad * 0.3f, color)
        }
    }

    fun ring(x: Float, y: Float, size: Float, color: Int, life: Int = 320, filled: Boolean = false) {
        val p = P(RING, x, y, now, life)
        p.size = size
        p.color = color
        p.seed = if (filled) 1 else 0
        add(p)
    }

    fun star(x: Float, y: Float, size: Float, color: Int, life: Int = 180) {
        val p = P(STAR, x, y, now, life)
        p.size = size
        p.color = color
        p.ang = rnd.nextFloat() * 1.5f
        add(p)
    }

    fun bolt(x1: Float, y1: Float, x2: Float, y2: Float, color: Int, life: Int = 170) {
        val p = P(BOLT, x1, y1, now, life)
        p.x2 = x2
        p.y2 = y2
        p.color = color
        p.seed = rnd.nextInt(1000)
        add(p)
    }

    fun chunk(x: Float, y: Float, vx: Float, vy: Float, size: Float, color: Int, life: Int = 650) {
        val p = P(CHUNK, x, y, now, life)
        p.vx = vx
        p.vy = vy
        p.size = size
        p.color = color
        p.seed = rnd.nextInt(360)
        add(p)
    }

    fun scratch(x: Float, y: Float, ang: Float, size: Float, color: Int, life: Int = 230) {
        val p = P(SCRATCH, x, y, now, life)
        p.ang = ang
        p.size = size
        p.color = color
        add(p)
    }

    // ------------------------------------------------------------------ ready-made events

    /** something small was hit */
    fun hurt(x: Float, y: Float, rad: Float) {
        star(x, y, rad * 0.9f, 0xFFFFFFFF.toInt(), 150)
        burst(x, y, rad * 1.1f, 3, 0xFFFFE9A8.toInt(), 220)
    }

    /** a unit was put on the field */
    fun landing(x: Float, y: Float, rad: Float) {
        ring(x, y + rad * 0.3f, rad * 1.9f, 0xAAFFFFFF.toInt(), 300)
        puffs(x, y + rad * 0.3f, rad * 1.1f, 4)
    }

    /** a unit is gone */
    fun poof(x: Float, y: Float, rad: Float, building: Boolean) {
        puffs(x, y, rad * 1.2f, 6)
        ring(x, y, rad * 1.8f, 0x88FFFFFF.toInt(), 320)
        if (building) {
            for (k in 0 until 7) {
                val a = r(0f, 6.28f)
                chunk(x, y, cos(a) * rad * r(1.5f, 3.5f), sin(a) * rad * r(1.0f, 3.0f) - rad * 2f, rad * r(0.12f, 0.22f), 0xFF9C9485.toInt())
            }
        }
    }

    /** a spirit goes off: a coloured blast of the size of its splash */
    fun blast(x: Float, y: Float, radius: Float, color: Int, light: Int) {
        ring(x, y, radius, color, 380, true)
        ring(x, y, radius * 0.6f, light, 300)
        star(x, y, radius * 0.55f, light, 240)
        burst(x, y, radius * 0.9f, 9, light, 360)
        puffs(x, y, radius * 0.6f, 5, color)
    }

    /** a tower falls apart */
    fun collapse(x: Float, y: Float, half: Float) {
        puffs(x, y, half * 1.4f, 10, 0xFFCFC6B2.toInt())
        ring(x, y, half * 2.6f, 0xAAFFFFFF.toInt(), 420)
        for (k in 0 until 12) {
            val a = r(0f, 6.28f)
            chunk(x, y, cos(a) * half * r(1.2f, 3.4f), sin(a) * half * r(0.8f, 2.8f) - half * 2.2f, half * r(0.1f, 0.2f), if (k % 3 == 0) 0xFFC3BBA9.toInt() else 0xFF8A8375.toInt(), 800)
        }
    }

    /** the lightning spell hits the ground */
    fun zap(x: Float, y: Float, radius: Float) {
        ring(x, y, radius, 0xFF9FE0FF.toInt(), 360, true)
        ring(x, y, radius * 0.55f, 0xFFFFFFFF.toInt(), 260)
        star(x, y, radius * 0.5f, 0xFFFFF5B0.toInt(), 260)
        for (k in 0 until 6) {
            val a = k * 1.0472f + r(-0.2f, 0.2f)
            bolt(x, y, x + cos(a) * radius * 0.85f, y + sin(a) * radius * 0.85f, 0xFFBFEFFF.toInt(), 220)
        }
    }

    // ------------------------------------------------------------------ drawing

    fun draw(c: Canvas) {
        if (list.isEmpty()) return
        var w = 0
        for (k in 0 until list.size) {
            val p = list[k]
            val age = (now - p.born).toFloat()
            if (age >= p.life) continue
            list[w++] = p
            if (age < 0f) continue
            drawOne(c, p, age, age / p.life)
        }
        while (list.size > w) list.removeAt(list.size - 1)
    }

    private fun drawOne(c: Canvas, p: P, age: Float, t: Float) {
        val line = ink.line
        when (p.type) {
            SPARK -> {
                val s0 = p.size * (0.25f + 0.75f * easeOut(t))
                val s1 = s0 + p.size * 0.4f * (1f - t)
                line.strokeWidth = ink.dp(2.4f) * (1f - t * 0.6f)
                line.color = Pal.alpha(p.color, 1f - t * t)
                val cs = cos(p.ang)
                val sn = sin(p.ang)
                c.drawLine(p.x + cs * s0, p.y + sn * s0, p.x + cs * s1, p.y + sn * s1, line)
            }
            DUST -> {
                val sec = age * 0.001f
                ink.disc(c, p.x + p.vx * sec, p.y + p.vy * sec, p.size * (0.45f + 0.9f * easeOut(t)), Pal.alpha(p.color, 0.55f * (1f - t)))
            }
            RING -> {
                val rr = p.size * easeOut(t)
                if (p.seed == 1) ink.disc(c, p.x, p.y, rr, Pal.alpha(p.color, 0.16f * (1f - t)))
                ink.ring(c, p.x, p.y, rr, ink.dp(3.2f) * (1f - t) + 1f, Pal.alpha(p.color, 1f - t))
            }
            STAR -> {
                val s = p.size * (1f - 0.35f * t)
                path.reset()
                for (k in 0 until 8) {
                    val a = p.ang + k * 0.7854f
                    val rr = if (k % 2 == 0) s else s * 0.36f
                    val px = p.x + cos(a) * rr
                    val py = p.y + sin(a) * rr
                    if (k == 0) path.moveTo(px, py) else path.lineTo(px, py)
                }
                path.close()
                ink.fill.shader = null
                ink.fill.color = Pal.alpha(p.color, 1f - t)
                c.drawPath(path, ink.fill)
                ink.disc(c, p.x, p.y, s * 0.28f, Pal.alpha(0xFFFFFFFF.toInt(), 1f - t))
            }
            BOLT -> {
                val frame = (now / 45L).toInt()
                val dx = p.x2 - p.x
                val dy = p.y2 - p.y
                val d = hypot(dx, dy)
                if (d > 1f) {
                    val nx = -dy / d
                    val ny = dx / d
                    val seg = max(3, (d / (tile * 0.5f)).toInt())
                    path.reset()
                    path.moveTo(p.x, p.y)
                    for (k in 1 until seg) {
                        val f = k / seg.toFloat()
                        val j = (noise(p.seed * 131 + frame * 17 + k) - 0.5f) * tile * 0.5f
                        path.lineTo(p.x + dx * f + nx * j, p.y + dy * f + ny * j)
                    }
                    path.lineTo(p.x2, p.y2)
                    line.strokeWidth = ink.dp(5f)
                    line.color = Pal.alpha(p.color, 0.45f * (1f - t))
                    c.drawPath(path, line)
                    line.strokeWidth = ink.dp(1.8f)
                    line.color = Pal.alpha(0xFFFFFFFF.toInt(), 1f - t * 0.6f)
                    c.drawPath(path, line)
                }
            }
            CHUNK -> {
                val sec = age * 0.001f
                val gx = p.x + p.vx * sec
                val gy = p.y + p.vy * sec + 0.5f * tile * 16f * sec * sec
                c.save()
                c.translate(gx, gy)
                c.rotate(p.seed + age * 0.6f)
                ink.fill.shader = null
                ink.fill.color = Pal.alpha(Pal.INK, 1f - t * t)
                c.drawRect(-p.size - ink.dp(1f), -p.size * 0.8f - ink.dp(1f), p.size + ink.dp(1f), p.size * 0.8f + ink.dp(1f), ink.fill)
                ink.fill.color = Pal.alpha(p.color, 1f - t * t)
                c.drawRect(-p.size, -p.size * 0.8f, p.size, p.size * 0.8f, ink.fill)
                c.restore()
            }
            SCRATCH -> {
                val len = p.size * easeOut(t)
                val cs = cos(p.ang)
                val sn = sin(p.ang)
                line.strokeWidth = ink.dp(2.2f) * (1f - t * 0.5f)
                line.color = Pal.alpha(p.color, 1f - t)
                for (k in -1..1) {
                    val ox = -sn * p.size * 0.28f * k
                    val oy = cs * p.size * 0.28f * k
                    c.drawLine(p.x + ox - cs * len * 0.5f, p.y + oy - sn * len * 0.5f, p.x + ox + cs * len * 0.5f, p.y + oy + sn * len * 0.5f, line)
                }
            }
        }
    }
}
