package fol.royale

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import kotlin.math.max
import kotlin.math.min

/**
 * Every colour of the app. Dark neutral surfaces, one muted gold accent, and muted team colours (steel blue and brick red).
 * The names are the ones the other files already use; what a name means is in its comment.
 */
object Pal {
    /** outlines and the darkest tone */
    val INK = 0xFF121614.toInt()

    /** the dark surfaces: page background, panel, raised (buttons) */
    val WOOD_D = 0xFF161B19.toInt()
    val WOOD = 0xFF212925.toInt()
    val WOOD_L = 0xFF2D3733.toInt()
    val SURF = WOOD
    /** hairlines and borders */
    val LINE = 0xFF3A4540.toInt()
    /** secondary text */
    val MUTED = 0xFF98A29C.toInt()

    val STONE_D = 0xFF4E5552.toInt()
    val STONE = 0xFF7A827D.toInt()
    val STONE_L = 0xFFA7AEA8.toInt()

    /** main text on the dark surfaces */
    val PARCH = 0xFFE8E3D3.toInt()
    /** border of a plate */
    val PARCH_D = LINE

    /** the one accent: muted gold */
    val BRASS = 0xFFC9A55D.toInt()
    val BRASS_D = 0xFF8C7340.toInt()
    val BRASS_L = 0xFFE3CB8F.toInt()

    val ALLY = 0xFF4A7BA8.toInt()
    val ALLY_D = 0xFF2C4D6E.toInt()
    val ALLY_L = 0xFF9BBBD9.toInt()

    val FOE = 0xFFB85D52.toInt()
    val FOE_D = 0xFF7A3A33.toInt()
    val FOE_L = 0xFFE3A89E.toInt()

    val ELIXIR = 0xFF9A5590.toInt()
    val ELIXIR_D = 0xFF62355B.toInt()
    val ELIXIR_L = 0xFFC992BF.toInt()

    val GREEN = 0xFF6F9263.toInt()
    val GREEN_D = 0xFF47613F.toInt()
    val GREEN_L = 0xFFA9C79A.toInt()

    val STEEL = 0xFFD9DEDB.toInt()
    val STEEL_D = 0xFF8B9590.toInt()

    /** spells and what they leave on the arena */
    val EMBER = 0xFFD9793A.toInt()
    val EMBER_L = 0xFFEBCB8C.toInt()
    val EMBER_D = 0xFF8A4E27.toInt()
    val ICE = 0xFF8DBCD0.toInt()
    val ICE_L = 0xFFDCEEF6.toInt()
    val RAGE = 0xFF8E6BB0.toInt()
    val RAGE_L = 0xFFC9B3E0.toInt()
    val SPARK = 0xFFE6CF7A.toInt()

    /** the grass of the arena: muted sage, two close tones */
    val GRASS_A = 0xFF5E7B52.toInt()
    val GRASS_B = 0xFF566F4C.toInt()
    val GRASS_D = 0xAA2F3F28.toInt()
    val GRASS_L = 0xAA8CA27A.toInt()

    fun team(t: Int) = if (t == 0) ALLY else FOE
    fun teamD(t: Int) = if (t == 0) ALLY_D else FOE_D
    fun teamL(t: Int) = if (t == 0) ALLY_L else FOE_L

    /** the main colour of a unit, drawn as the ring of its body on the arena (by card id) */
    fun unitColor(id: String): Int = when (id) {
        "hog_rider" -> 0xFFC08A4A.toInt()
        "knight" -> 0xFF9AA7B4.toInt()
        "giant" -> 0xFFB58B5C.toInt()
        "mini_pekka" -> 0xFF6F93B5.toInt()
        "musketeer" -> 0xFFB2634E.toInt()
        "baby_dragon" -> 0xFF7FA070.toInt()
        "goblins", "goblin_gang", "spear_goblins", "dart_goblin", "gang_spear_goblin" -> 0xFF8BA64F.toInt()
        "skeleton_army", "skeletons" -> 0xFFDCD6C2.toInt()
        "ice_wizard" -> 0xFF8DC3DA.toInt()
        "cannon" -> 0xFF6E747C.toInt()
        "archers" -> 0xFFB08D62.toInt()
        "barbarians", "ram_barbarian" -> 0xFFA27A4E.toInt()
        "bats" -> 0xFF7E6A8F.toInt()
        "bomber" -> 0xFF8E8A62.toInt()
        "elite_barbarians" -> 0xFF8E6D44.toInt()
        "fire_spirit" -> 0xFFD08A4C.toInt()
        "ice_spirit" -> 0xFFA5D4E6.toInt()
        "minion_horde", "minions", "mega_minion" -> 0xFF8F7AAE.toInt()
        "royal_giant" -> 0xFFB8A063.toInt()
        "skeleton_barrel" -> 0xFF8A7556.toInt()
        "battle_ram" -> 0xFF8C6B45.toInt()
        "flying_machine" -> 0xFF9A9E8C.toInt()
        "furnace" -> 0xFFC0683F.toInt()
        "ice_golem" -> 0xFF8FC1D2.toInt()
        "three_musketeers" -> 0xFFB2634E.toInt()
        "valkyrie" -> 0xFFC2A463.toInt()
        "wizard" -> 0xFF7F8FC4.toInt()
        "balloon" -> 0xFFB9574E.toInt()
        "bowler" -> 0xFFA8885A.toInt()
        "cannon_cart", "cannon_cart_building" -> 0xFF7A7F86.toInt()
        "dark_prince" -> 0xFF5F5377.toInt()
        "executioner" -> 0xFF857768.toInt()
        "giant_skeleton" -> 0xFFCFC9B5.toInt()
        "golem" -> 0xFF8D8F8A.toInt()
        "guards" -> 0xFF9AA5AE.toInt()
        "pekka" -> 0xFF6F93B5.toInt()
        "prince" -> 0xFFB59A5C.toInt()
        "witch" -> 0xFF8E6FA6.toInt()
        "bandit" -> 0xFF6F6A60.toInt()
        "electro_wizard" -> 0xFF78B2C2.toInt()
        "inferno_dragon" -> 0xFFC0603A.toInt()
        "lava_hound", "lava_pup" -> 0xFFB0553A.toInt()
        "lumberjack" -> 0xFF8A6842.toInt()
        "mega_knight" -> 0xFF7F8296.toInt()
        "miner" -> 0xFF9C7450.toInt()
        "night_witch" -> 0xFF5E4F80.toInt()
        "princess" -> 0xFFB58AC0.toInt()
        "sparky" -> 0xFFC9B35E.toInt()
        "electro_spirit", "electro_dragon", "electro_giant", "tesla" -> 0xFF6FB3C8.toInt()
        "skeleton_dragons", "tombstone" -> 0xFFD2CDB8.toInt()
        "royal_recruits", "royal_hogs", "royal_ghost" -> 0xFF8FA0BC.toInt()
        "berserker" -> 0xFFB5704E.toInt()
        "firecracker", "hunter" -> 0xFFC58B52.toInt()
        "rascals" -> 0xFFB48A5A.toInt()
        "battle_healer", "heal_spirit" -> 0xFFD8C5A0.toInt()
        "zappies" -> 0xFF7FB6A8.toInt()
        "goblin_demolisher", "goblin_giant", "goblin_machine", "goblin_cage", "goblin_hut", "goblin_drill", "suspicious_bush" -> 0xFF86A04E.toInt()
        "elixir_golem", "elixir_collector" -> 0xFFB06FA0.toInt()
        "rune_giant" -> 0xFF8C86B8.toInt()
        "wall_breakers" -> 0xFF9A8F6A.toInt()
        "ram_rider" -> 0xFF9B7448.toInt()
        "phoenix" -> 0xFFD07B45.toInt()
        "magic_archer" -> 0xFF6E9AC0.toInt()
        "spirit_empress" -> 0xFFB98FC4.toInt()
        "mother_witch", "cursed_hog" -> 0xFF7E5E9A.toInt()
        "fisherman" -> 0xFF5F8FA0.toInt()
        "ronin" -> 0xFFA8554E.toInt()
        "mortar", "bomb_tower", "x_bow" -> 0xFF777D84.toInt()
        "inferno_tower" -> 0xFFC0603A.toInt()
        "barbarian_hut" -> 0xFFA27A4E.toInt()
        "little_prince" -> 0xFFC9A14A.toInt()
        "goblinstein" -> 0xFF86A04E.toInt()
        "rage" -> RAGE
        "arrows" -> 0xFFD8C08A.toInt()
        "fireball", "rocket" -> EMBER
        "giant_snowball", "freeze" -> ICE
        "lightning" -> SPARK
        "poison", "vines" -> 0xFF5FAF45.toInt()
        "earthquake", "the_log" -> 0xFF9A7448.toInt()
        "tornado" -> 0xFFA9C4D6.toInt()
        "goblin_curse", "goblin_barrel" -> 0xFF8BA64F.toInt()
        "void" -> 0xFF6A3FA0.toInt()
        "graveyard" -> 0xFFB9C2B0.toInt()
        "royal_delivery" -> 0xFF5F8FD0.toInt()
        "clone" -> 0xFF7FD6E0.toInt()
        "mirror" -> 0xFFC9D2DA.toInt()
        else -> 0xFF9AA39C.toInt()
    }

    fun shift(color: Int, d: Int): Int {
        val a = color ushr 24
        val r = (((color shr 16) and 0xFF) + d).coerceIn(0, 255)
        val g = (((color shr 8) and 0xFF) + d).coerceIn(0, 255)
        val b = ((color and 0xFF) + d).coerceIn(0, 255)
        return (a shl 24) or (r shl 16) or (g shl 8) or b
    }

    fun alpha(color: Int, a: Float): Int = (((color ushr 24) * a.coerceIn(0f, 1f)).toInt() shl 24) or (color and 0xFFFFFF)
}

/** Paints and the small drawing helpers that every screen shares: flat surfaces, hairline borders, one accent. */
class Ink(val density: Float, font: Typeface) {
    fun dp(v: Float) = v * density

    val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    val line = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeJoin = Paint.Join.ROUND
        strokeCap = Paint.Cap.ROUND
    }
    val text = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        typeface = font
    }
    val path = Path()
    private val r1 = RectF()
    private val r2 = RectF()
    private val faceR = RectF()

    // ------------------------------------------------------------------ text

    /** text, with an optional outline (outline = 0 for none); (x, y) is the middle of the line */
    fun label(
        c: Canvas, s: String, x: Float, y: Float, size: Float, color: Int,
        outline: Int = Pal.INK, align: Paint.Align = Paint.Align.CENTER, a: Float = 1f
    ) {
        text.textSize = size
        text.textAlign = align
        val by = y + size * 0.35f
        if (outline != 0) {
            text.style = Paint.Style.STROKE
            text.strokeWidth = size * 0.2f
            text.strokeJoin = Paint.Join.ROUND
            text.color = Pal.alpha(outline, a)
            c.drawText(s, x, by, text)
        }
        text.style = Paint.Style.FILL
        text.color = Pal.alpha(color, a)
        c.drawText(s, x, by, text)
    }

    // ------------------------------------------------------------------ basic shapes

    fun rrect(c: Canvas, r: RectF, rad: Float, color: Int) {
        fill.shader = null
        fill.color = color
        c.drawRoundRect(r, rad, rad, fill)
    }

    fun outline(c: Canvas, r: RectF, rad: Float, w: Float, color: Int = Pal.INK) {
        line.strokeWidth = w
        line.color = color
        c.drawRoundRect(r, rad, rad, line)
    }

    fun disc(c: Canvas, x: Float, y: Float, r: Float, color: Int) {
        fill.shader = null
        fill.color = color
        c.drawCircle(x, y, r, fill)
    }

    fun ring(c: Canvas, x: Float, y: Float, r: Float, w: Float, color: Int) {
        line.strokeWidth = w
        line.color = color
        c.drawCircle(x, y, r, line)
    }

    // no gradients any more: a flat fill in the lower (base) colour; the signature is kept for the callers
    fun vgrad(top: Float, bottom: Float, c1: Int, c2: Int) =
        LinearGradient(0f, top, 0f, bottom, c2, c2, Shader.TileMode.CLAMP)

    /** rounded rect with a vertical gradient and an outline */
    fun slab(c: Canvas, r: RectF, rad: Float, top: Int, bottom: Int, w: Float = dp(2f)) {
        fill.shader = vgrad(r.top, r.bottom, top, bottom)
        c.drawRoundRect(r, rad, rad, fill)
        fill.shader = null
        outline(c, r, rad, w)
    }

    // ------------------------------------------------------------------ buttons and plates

    /**
     * a flat button: `light` at the top fading into `face`, a hairline in `edge`, a soft shadow under it
     * that goes away when it is pressed; returns the rect of its face (for the label)
     */
    fun button(c: Canvas, r: RectF, face: Int, light: Int, edge: Int, pressed: Boolean): RectF {
        val rad = min(r.height() * 0.3f, dp(12f))
        val dy = if (pressed) dp(2f) else 0f
        faceR.set(r.left, r.top + dy, r.right, r.bottom + dy)
        fill.shader = vgrad(faceR.top, faceR.bottom, light, face)
        c.drawRoundRect(faceR, rad, rad, fill)
        fill.shader = null
        outline(c, faceR, rad, dp(1.2f), edge)
        return faceR
    }

    /** a flat card: surface colour and a hairline border (timer, toasts, list rows, info boxes) */
    fun plate(c: Canvas, r: RectF, rad: Float, face: Int = Pal.WOOD, edge: Int = Pal.LINE) {
        rrect(c, r, rad, face)
        outline(c, r, rad, dp(1.2f), edge)
    }

    /** a thin bar with a gradient fill, used for hp and elixir */
    fun pillBar(c: Canvas, r: RectF, frac: Float, top: Int, bottom: Int, back: Int = 0xFF1C2320.toInt(), border: Float = dp(2f)) {
        val rad = r.height() / 2f
        rrect(c, r, rad, back)
        val f = frac.coerceIn(0f, 1f)
        if (f > 0f) {
            val i = border * 0.75f
            r2.set(r.left + i, r.top + i, r.right - i, r.bottom - i)
            path.reset()
            path.addRoundRect(r2, rad, rad, Path.Direction.CW)
            c.save()
            c.clipPath(path)
            r1.set(r2.left, r2.top, r2.left + r2.width() * f, r2.bottom)
            fill.shader = vgrad(r2.top, r2.bottom, top, bottom)
            c.drawRect(r1, fill)
            fill.shader = null
            c.restore()
        }
        outline(c, r, rad, border)
    }

    // ------------------------------------------------------------------ icons

    fun dropPath(p: Path, cx: Float, cy: Float, r: Float) {
        p.reset()
        p.moveTo(cx, cy - r * 1.55f)
        p.cubicTo(cx + r * 0.25f, cy - r * 0.95f, cx + r, cy - r * 0.45f, cx + r, cy + r * 0.1f)
        r1.set(cx - r, cy - r * 0.9f, cx + r, cy + r * 1.1f)
        p.arcTo(r1, 0f, 180f)
        p.cubicTo(cx - r, cy - r * 0.45f, cx - r * 0.25f, cy - r * 0.95f, cx, cy - r * 1.55f)
        p.close()
    }

    /** elixir drop with an outline; (cx, cy) is the middle of the round part */
    fun drop(c: Canvas, cx: Float, cy: Float, r: Float, light: Int = Pal.ELIXIR_L, base: Int = Pal.ELIXIR, dark: Int = Pal.ELIXIR_D) {
        dropPath(path, cx, cy, r)
        fill.shader = null
        fill.color = base
        c.drawPath(path, fill)
        line.strokeWidth = max(dp(1.2f), r * 0.14f)
        line.color = Pal.INK
        c.drawPath(path, line)
    }

    fun crown(c: Canvas, cx: Float, cy: Float, s: Float) {
        path.reset()
        path.moveTo(cx - s, cy + s * 0.6f)
        path.lineTo(cx - s * 1.05f, cy - s * 0.35f)
        path.lineTo(cx - s * 0.5f, cy + s * 0.15f)
        path.lineTo(cx, cy - s * 0.75f)
        path.lineTo(cx + s * 0.5f, cy + s * 0.15f)
        path.lineTo(cx + s * 1.05f, cy - s * 0.35f)
        path.lineTo(cx + s, cy + s * 0.6f)
        path.close()
        fill.shader = vgrad(cy - s * 0.8f, cy + s * 0.6f, Pal.BRASS_L, Pal.BRASS_D)
        c.drawPath(path, fill)
        fill.shader = null
        line.strokeWidth = max(dp(1.2f), s * 0.1f)
        line.color = Pal.INK
        c.drawPath(path, line)
        disc(c, cx, cy + s * 0.2f, s * 0.17f, Pal.FOE)
        disc(c, cx - s * 0.58f, cy + s * 0.32f, s * 0.11f, Pal.ALLY)
        disc(c, cx + s * 0.58f, cy + s * 0.32f, s * 0.11f, Pal.ALLY)
        disc(c, cx, cy - s * 0.78f, s * 0.14f, Pal.BRASS_L)
        disc(c, cx - s * 1.05f, cy - s * 0.38f, s * 0.12f, Pal.BRASS_L)
        disc(c, cx + s * 1.05f, cy - s * 0.38f, s * 0.12f, Pal.BRASS_L)
    }

    /** one sword pointing up, drawn around (0, 0) in the current canvas transform; s = blade length */
    private fun sword(c: Canvas, s: Float) {
        val w = s * 0.12f
        path.reset()
        path.moveTo(-w, -s * 0.05f)
        path.lineTo(-w, -s * 0.85f)
        path.lineTo(0f, -s * 1.05f)
        path.lineTo(w, -s * 0.85f)
        path.lineTo(w, -s * 0.05f)
        path.close()
        fill.shader = null
        fill.color = Pal.STEEL
        c.drawPath(path, fill)
        line.strokeWidth = max(dp(1.5f), s * 0.07f)
        line.color = Pal.INK
        c.drawPath(path, line)
        line.strokeWidth = max(1f, s * 0.03f)
        line.color = Pal.STEEL_D
        c.drawLine(0f, -s * 0.1f, 0f, -s * 0.8f, line)
        r1.set(-s * 0.3f, -s * 0.05f, s * 0.3f, s * 0.05f)
        rrect(c, r1, s * 0.04f, Pal.BRASS)
        outline(c, r1, s * 0.04f, max(dp(1.5f), s * 0.06f))
        r1.set(-w * 0.8f, s * 0.05f, w * 0.8f, s * 0.32f)
        rrect(c, r1, s * 0.04f, Pal.WOOD_L)
        outline(c, r1, s * 0.04f, max(dp(1.2f), s * 0.05f))
        disc(c, 0f, s * 0.36f, s * 0.08f, Pal.BRASS)
        ring(c, 0f, s * 0.36f, s * 0.08f, max(dp(1.2f), s * 0.05f), Pal.INK)
    }

    fun swords(c: Canvas, cx: Float, cy: Float, s: Float) {
        c.save()
        c.translate(cx, cy)
        c.rotate(-38f)
        sword(c, s)
        c.restore()
        c.save()
        c.translate(cx, cy)
        c.rotate(38f)
        sword(c, s)
        c.restore()
    }

    /** a flat band with two short tails (tails = false: just the band) */
    fun ribbon(c: Canvas, cx: Float, cy: Float, w: Float, h: Float, base: Int, dark: Int, light: Int, tails: Boolean = true) {
        val t = h * 0.6f
        val drop = h * 0.2f
        for (side in (if (tails) intArrayOf(-1, 1) else intArrayOf())) {
            val sx = side.toFloat()
            val ex = cx + sx * (w / 2f)
            path.reset()
            path.moveTo(ex + sx * t * 0.2f, cy - h / 2f + drop)
            path.lineTo(ex + sx * t, cy - h / 2f + drop)
            path.lineTo(ex + sx * (t - h * 0.3f), cy + drop)
            path.lineTo(ex + sx * t, cy + h / 2f + drop)
            path.lineTo(ex + sx * t * 0.2f, cy + h / 2f + drop)
            path.close()
            fill.shader = null
            fill.color = dark
            c.drawPath(path, fill)
            line.strokeWidth = dp(1.5f)
            line.color = Pal.INK
            c.drawPath(path, line)
        }
        r1.set(cx - w / 2f, cy - h / 2f, cx + w / 2f, cy + h / 2f)
        rrect(c, r1, h * 0.12f, base)
        outline(c, r1, h * 0.12f, dp(1.2f), dark)
    }

    // ------------------------------------------------------------------ textures (made once, not per frame)

    fun woodBitmap(w: Int, h: Int, seed: Long, plank: Float): Bitmap {
        val bmp = Bitmap.createBitmap(max(1, w), max(1, h), Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        val rnd = java.util.Random(seed)
        val ph = plank
        var y = 0f
        while (y < h) {
            fill.shader = null
            fill.color = Pal.shift(Pal.WOOD, rnd.nextInt(26) - 13)
            c.drawRect(0f, y, w.toFloat(), min(y + ph, h.toFloat()), fill)
            for (k in 0 until 9) {
                val gy = y + rnd.nextFloat() * ph
                val gx = rnd.nextFloat() * w
                val gl = dp(40f) + rnd.nextFloat() * dp(170f)
                line.strokeWidth = dp(1f)
                line.color = if (rnd.nextBoolean()) 0x26000000 else 0x14FFFFFF
                c.drawLine(gx, gy, gx + gl, gy + (rnd.nextFloat() - 0.5f) * dp(3f), line)
            }
            fill.color = 0x70000000
            c.drawRect(0f, y + ph - dp(1.8f), w.toFloat(), min(y + ph, h.toFloat()), fill)
            y += ph
        }
        return bmp
    }

    /** darkens the corners of the whole screen */
    fun vignette(c: Canvas, w: Float, h: Float, strength: Int) {
        fill.shader = RadialGradient(
            w / 2f, h * 0.45f, max(w, h) * 0.75f,
            intArrayOf(0x00000000, 0x00000000, strength shl 24),
            floatArrayOf(0f, 0.45f, 1f), Shader.TileMode.CLAMP
        )
        c.drawRect(0f, 0f, w, h, fill)
        fill.shader = null
    }

    /** one cell of grass: two close tones like a mown lawn, a few blades */
    fun grassCell(c: Canvas, l: Float, t: Float, cell: Float, col: Int, row: Int, rnd: java.util.Random) {
        fill.shader = null
        fill.color = if ((col + row) % 2 == 0) Pal.GRASS_A else Pal.GRASS_B
        c.drawRect(l, t, l + cell + 1f, t + cell + 1f, fill)
        line.strokeWidth = max(1f, cell * 0.05f)
        for (k in 0 until 3) {
            val bx = l + rnd.nextFloat() * cell
            val by = t + (0.25f + 0.65f * rnd.nextFloat()) * cell
            line.color = if (rnd.nextInt(3) == 0) Pal.GRASS_L else Pal.GRASS_D
            val h = cell * (0.1f + 0.1f * rnd.nextFloat())
            c.drawLine(bx, by, bx - h * 0.45f, by - h, line)
            c.drawLine(bx, by, bx + h * 0.45f, by - h, line)
        }
    }
}
