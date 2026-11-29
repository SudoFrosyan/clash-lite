package fol.royale

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.app.AlertDialog
import android.view.MotionEvent
import android.view.View
import kotlin.math.max
import kotlin.math.min

/**
 * Whole game screen on one Canvas: arena on top, then 4 hand cards with the next card
 * (smaller) on the left, elixir bar at the very bottom.
 * Card art: put PNGs in res/drawable-nodpi named card_<id>.png (ids are in Cards.kt),
 * cards without a picture are drawn with their glyph letter.
 */
class GameView(ctx: Context) : View(ctx) {
    private val density = resources.displayMetrics.density
    private fun dp(v: Float) = v * density

    private val tickNs = 50_000_000L
    private var last = 0L
    private var acc = 0L

    // layout
    private var tile = 1f
    private var arenaL = 0f
    private var arenaT = 0f
    private var topH = 0f
    private val cardRects = Array(4) { RectF() }
    private val nextRect = RectF()
    private val elixRect = RectF()
    private var arenaBmp: Bitmap? = null

    // input
    private var selected = -1
    private var dragging = false
    private var tapPlace = false
    private var dragX = 0f
    private var dragY = 0f
    private var msg = ""
    private var msgUntil = 0L

    // screens: everything outside a match is drawn and tapped by hand, like the match itself
    private enum class Screen { MENU, VS, HOST_WAIT, CONNECT, REPLAYS, GAME }
    private var screen = Screen.MENU
    private var vsBot = true
    private var isReplay = false
    private var againSent = false
    private var replaySaved = false
    private var lastIp = ""
    private var replayFiles: List<java.io.File> = emptyList()
    private class Btn(val r: RectF, val act: () -> Unit)
    private val buttons = ArrayList<Btn>()
    private val replayDir get() = java.io.File(context.filesDir, "replays")

    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val line = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val txt = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        typeface = Typeface.DEFAULT_BOLD
    }

    private val art = arrayOfNulls<Drawable>(Cards.ids.size)
    private val artTried = BooleanArray(Cards.ids.size)

    // round pictures of the cards for units on the arena (made lazily from the same card art)
    private val useArtOnField = true
    private val tokens = arrayOfNulls<Bitmap>(Cards.ids.size)
    private val tokenTried = BooleanArray(Cards.ids.size)
    private val tokenPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)

    private fun tokenFor(kind: Int): Bitmap? {
        if (!useArtOnField || kind < 0 || kind >= tokens.size) return null
        if (!tokenTried[kind]) {
            tokenTried[kind] = true
            val src = (artFor(kind) as? BitmapDrawable)?.bitmap
            if (src != null) tokens[kind] = makeToken(src)
        }
        return tokens[kind]
    }

    private fun makeToken(src: Bitmap): Bitmap {
        val size = 96
        // middle of the card, a bit above the center: that is where the portrait is
        val side = (src.width * 0.86f).toInt().coerceIn(1, min(src.width, src.height))
        val left = (src.width - side) / 2
        val top = ((src.height - side) * 0.42f).toInt()
        val crop = Bitmap.createScaledBitmap(Bitmap.createBitmap(src, left, top, side, side), size, size, true)
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val p = Paint(Paint.ANTI_ALIAS_FLAG)
        p.shader = BitmapShader(crop, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
        Canvas(out).drawCircle(size / 2f, size / 2f, size / 2f, p)
        return out
    }

    private fun artFor(kind: Int): Drawable? {
        if (kind < 0 || kind >= art.size) return null
        if (!artTried[kind]) {
            artTried[kind] = true
            val id = resources.getIdentifier("card_" + Cards.ids[kind], "drawable", context.packageName)
            if (id != 0) art[kind] = context.getDrawable(id)
        }
        return art[kind]
    }

    // ------------------------------------------------------------------ layout

    override fun onSizeChanged(w: Int, h: Int, ow: Int, oh: Int) {
        val gap = dp(6f)
        topH = 0f // no top bar: the arena starts at the very top
        val cw = (w - gap * 5) / 4.6f
        val ch = cw * 1.25f
        val elixH = dp(26f)
        elixRect.set(gap, h - gap - elixH, w - gap, h - gap)
        val cardTop = elixRect.top - gap - ch
        val nw = cw * 0.6f
        val nh = nw * 1.25f
        nextRect.set(gap, cardTop + (ch - nh) / 2f, gap + nw, cardTop + (ch - nh) / 2f + nh)
        for (i in 0 until 4) {
            val l = gap + nw + gap + i * (cw + gap)
            cardRects[i].set(l, cardTop, l + cw, cardTop + ch)
        }
        val arenaTop = topH
        val arenaBottom = cardTop - gap - dp(14f) // room for the NEXT label
        val ah = arenaBottom - arenaTop
        tile = max(1f, min(w / 18f, ah / 32f))
        arenaL = (w - 18 * tile) / 2f
        arenaT = arenaTop // glued to the top, free space (if any) goes above the cards
        buildArena()
    }

    private fun buildArena() {
        val bw = max(1, (18 * tile).toInt())
        val bh = max(1, (32 * tile).toInt())
        val bmp = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        for (r in 0 until 32) for (col in 0 until 18) {
            fill.color = when (Native.cell(r, col)) {
                2 -> 0xFF3E8EDE.toInt()
                4 -> 0xFF9C7B4F.toInt()
                3 -> 0xFF3B6B33.toInt()
                else -> when {
                    // the trodden path: one tile wide along the princess towers' column, from tower to tower
                    // (the bridge keeps its own colour, it is part of the path too); same in the turned view
                    (col == 3 || col == 14) && r in 8..23 ->
                        if ((r + col) % 2 == 0) 0xFFCDB866.toInt() else 0xFFC2AC5C.toInt()
                    (r + col) % 2 == 0 -> 0xFF6BBF59.toInt()
                    else -> 0xFF62B552.toInt()
                }
            }
            c.drawRect(col * tile, r * tile, (col + 1) * tile + 1f, (r + 1) * tile + 1f, fill)
        }
        arenaBmp = bmp
    }

    // ------------------------------------------------------------------ main loop

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        last = System.nanoTime()
        postInvalidateOnAnimation()
    }

    override fun onDraw(c: Canvas) {
        val now = System.nanoTime()
        buttons.clear()
        if (screen != Screen.GAME) {
            last = now
            acc = 0
            c.drawColor(0xFF1B1F2E.toInt())
            drawMenus(c)
            postInvalidateOnAnimation()
            return
        }
        if (!vsBot && !isReplay) Net.pump()
        acc = min(acc + (now - last), 5 * tickNs)
        last = now
        val over = Native.outcome() != 0
        while (acc >= tickNs) {
            Native.step()
            acc -= tickNs
        }
        val alpha = if (over || Native.outcome() != 0) 1f else acc.toFloat() / tickNs
        c.drawColor(0xFF1B1F2E.toInt())
        drawArena(c, alpha)
        drawTime(c)
        drawHand(c)
        drawElixir(c)
        drawOverlay(c)
        postInvalidateOnAnimation()
    }

    // ------------------------------------------------------------------ helpers

    private fun label(c: Canvas, s: String, x: Float, y: Float, size: Float, color: Int) {
        txt.textSize = size
        txt.color = color
        c.drawText(s, x, y + size * 0.35f, txt)
    }

    private fun roundRect(c: Canvas, r: RectF, rad: Float, color: Int) {
        fill.color = color
        c.drawRoundRect(r, rad, rad, fill)
    }

    private fun wx(x: Float) = arenaL + x / 1600f * tile
    private fun wy(y: Float) = arenaT + (32f - y / 1600f) * tile

    // ------------------------------------------------------------------ time

    // timer in the top-right corner (that corner of the arena is out of play anyway)
    private fun drawTime(c: Canvas) {
        val sec = Native.secondsLeft()
        val ot = if (Native.overtime() == 1) "OT " else ""
        val t = ot + String.format("%d:%02d", sec / 60, sec % 60)
        val h = tile * 0.8f
        val w = tile * (if (ot.isEmpty()) 2.6f else 3.8f)
        val right = arenaL + 18 * tile - tile * 0.15f
        val top = arenaT + (tile - h) / 2f
        roundRect(c, RectF(right - w, top, right, top + h), h * 0.3f, 0x99000000.toInt())
        label(c, t, right - w / 2f, top + h / 2f, h * 0.68f, Color.WHITE)
    }

    // ------------------------------------------------------------------ arena

    private fun drawArena(c: Canvas, alpha: Float) {
        arenaBmp?.let { c.drawBitmap(it, arenaL, arenaT, null) }

        // own half highlight while a unit card is picked
        if (selected >= 0) {
            val kind = Native.handKind(selected)
            if (Native.defAnywhere(kind) == 1) {
                // miner: any cell (the river, towers and buildings are refused by the ghost)
                fill.color = 0x33FFFFFF
                c.drawRect(arenaL, arenaT, arenaL + 18 * tile, arenaT + 32 * tile, fill)
            } else if (Native.defIsSpell(kind) == 0) {
                // deploy zone: own half, plus the pocket of a destroyed enemy princess tower (per half, merged rows)
                fill.color = 0x33FFFFFF
                for (half in 0 until 2) {
                    val l = arenaL + half * 9 * tile
                    val r = arenaL + (half * 9 + 9) * tile
                    var from = -1
                    for (row in 0..32) {
                        val ok = row < 32 && Native.deployCell(half * 9, 31 - row) == 1
                        if (ok && from < 0) from = row
                        if (!ok && from >= 0) {
                            c.drawRect(l, arenaT + from * tile, r, arenaT + row * tile, fill)
                            from = -1
                        }
                    }
                }
            }
        }

        for (i in 0 until Native.towerCount()) drawTower(c, i)

        // units: far ones first so near ones overlap them
        val n = Native.unitCount()
        for (i in 0 until n) drawUnit(c, i, alpha)

        drawBombs(c)
        drawBeams(c, alpha)
        drawPending(c)

        for (i in 0 until Native.shotCount()) {
            val icy = Native.shot(i, 3) == 1
            val sx = wx(Native.shot(i, 0).toFloat())
            val sy = wy(Native.shot(i, 1).toFloat())
            if (icy) {
                fill.color = 0xFF4FC3F7.toInt()
                c.drawCircle(sx, sy, tile * 0.16f, fill)
                fill.color = 0xFFE1F5FE.toInt()
                c.drawCircle(sx, sy, tile * 0.07f, fill)
            } else {
                fill.color = 0xFFFFF176.toInt()
                c.drawCircle(sx, sy, tile * 0.12f, fill)
            }
        }
        fill.color = 0xFFFF9800.toInt()
        for (i in 0 until Native.projectileCount()) {
            c.drawCircle(wx(Native.projectile(i, 0).toFloat()), wy(Native.projectile(i, 1).toFloat()), tile * 0.3f, fill)
        }

        // ghost under the finger
        if (dragging && selected >= 0 && inArena(dragX, dragY)) {
            val kind = Native.handKind(selected)
            val col = ((dragX - arenaL) / tile).toInt()
            val row = ((dragY - arenaT) / tile).toInt()
            // whole footprint (cannon 3x3, giant 2 wide x 1 long), red when it can't be placed here.
            // Same anchoring as the core: an even size grows to the right / up
            val fw = Native.defFootprint(kind, 0)
            val fh = Native.defFootprint(kind, 1)
            val wyCell = 31 - row
            val x0 = col - (fw - 1) / 2
            val topRow = 31 - (wyCell - (fh - 1) / 2 + fh - 1)
            val fits = Native.canPlace(kind, col, wyCell) == 0
            fill.color = if (fits) 0x55FFFFFF else 0x66FF3030
            c.drawRoundRect(
                RectF(
                    arenaL + x0 * tile, arenaT + topRow * tile,
                    arenaL + (x0 + fw) * tile, arenaT + (topRow + fh) * tile
                ),
                tile * 0.3f, tile * 0.3f, fill
            )
            fill.color = 0x883B82F6.toInt()
            c.drawCircle(dragX, dragY, tile * 0.45f, fill)
            label(c, glyph(kind), dragX, dragY, tile * 0.6f, Color.WHITE)
        }
    }

    // cards you have placed that have not landed yet: see-through token with a progress ring, only you see it
    private fun drawPending(c: Canvas) {
        for (i in 0 until Native.pendingCount()) {
            val kind = Native.pending(i, 2)
            val x = wx(Native.pending(i, 0).toFloat())
            val y = wy(Native.pending(i, 1).toFloat())
            val rad = tile * 0.5f * max(Native.defFootprint(kind, 0), Native.defFootprint(kind, 1))
            val total = max(1, Native.pending(i, 4))
            val done = (1f - Native.pending(i, 3).toFloat() / total).coerceIn(0f, 1f)
            fill.color = 0xFF3B82F6.toInt()
            fill.alpha = 90
            c.drawCircle(x, y, rad, fill)
            fill.alpha = 255
            val token = tokenFor(kind)
            if (token != null) {
                tokenPaint.alpha = 90
                c.drawBitmap(token, null, RectF(x - rad * 0.88f, y - rad * 0.88f, x + rad * 0.88f, y + rad * 0.88f), tokenPaint)
                tokenPaint.alpha = 255
            } else {
                txt.alpha = 140
                label(c, glyph(kind), x, y, rad * 1.3f, Color.WHITE)
                txt.alpha = 255
            }
            line.color = Color.WHITE
            line.alpha = 200
            line.strokeWidth = dp(2f)
            c.drawArc(RectF(x - rad, y - rad, x + rad, y + rad), -90f, 360f * done, false, line)
            line.alpha = 255
        }
    }

    // balloon bombs: a dark bomb with a burning fuse and a ring that fills up to the blast radius
    private fun drawBombs(c: Canvas) {
        for (i in 0 until Native.blastCount()) {
            val x = wx(Native.blast(i, 0).toFloat())
            val y = wy(Native.blast(i, 1).toFloat())
            val total = max(1, Native.blast(i, 4))
            val left = Native.blast(i, 3)
            val done = (1f - left.toFloat() / total).coerceIn(0f, 1f)
            val radius = Native.blast(i, 5) / 1600f * tile
            fill.color = 0x22FF5722
            c.drawCircle(x, y, radius, fill)
            line.color = 0x88FF5722.toInt()
            line.strokeWidth = dp(1.5f)
            c.drawCircle(x, y, radius, line)
            line.color = 0xFFFF9800.toInt()
            line.strokeWidth = dp(2.5f)
            c.drawCircle(x, y, radius * done, line)
            val br = tile * 0.32f
            fill.color = 0xFF212121.toInt()
            c.drawCircle(x, y, br, fill)
            fill.color = 0xFF616161.toInt()
            c.drawCircle(x - br * 0.3f, y - br * 0.3f, br * 0.3f, fill)
            // the fuse flickers faster when the bomb is about to go off
            val spark = if ((left / (if (left < 20) 2 else 5)) % 2 == 0) 0xFFFFEB3B.toInt() else 0xFFFF5722.toInt()
            fill.color = spark
            c.drawCircle(x + br * 0.55f, y - br * 1.05f, br * 0.28f, fill)
        }
    }

    // inferno dragon: a beam from the dragon to the unit / tower it burns, thicker and hotter with every stage
    private fun drawBeams(c: Canvas, alpha: Float) {
        for (i in 0 until Native.unitCount()) {
            val stage = Native.unit(i, 16)
            if (stage == 0) continue
            val fly = Native.unit(i, 12) == 1
            val rad = max(Native.unit(i, 11) / 1600f * tile, tile * 0.28f)
            val px = Native.unit(i, 2) + (Native.unit(i, 0) - Native.unit(i, 2)) * alpha
            val py = Native.unit(i, 3) + (Native.unit(i, 1) - Native.unit(i, 3)) * alpha
            val sx = wx(px)
            val sy = wy(py) - (if (fly) rad * 0.5f else 0f)
            val tx = wx(Native.unit(i, 17).toFloat())
            val ty = wy(Native.unit(i, 19).toFloat())
            line.strokeCap = Paint.Cap.ROUND
            line.color = when (stage) { 1 -> 0xFFFF9800.toInt(); 2 -> 0xFFFF5722.toInt(); else -> 0xFFE53935.toInt() }
            line.strokeWidth = dp(2f + stage * 1.5f)
            c.drawLine(sx, sy, tx, ty, line)
            line.color = 0xFFFFF176.toInt()
            line.strokeWidth = dp(0.8f + stage * 0.6f)
            c.drawLine(sx, sy, tx, ty, line)
            line.strokeCap = Paint.Cap.BUTT
        }
    }

    private fun glyph(kind: Int): String = Native.defGlyph(kind).toChar().toString()

    private fun drawTower(c: Canvas, i: Int) {
        val x = wx(Native.tower(i, 0).toFloat())
        val y = wy(Native.tower(i, 1).toFloat())
        val half = Native.tower(i, 2) / 1600f * tile
        val hp = Native.tower(i, 3)
        val maxHp = max(1, Native.tower(i, 4))
        val team = Native.tower(i, 5)
        val king = Native.tower(i, 6) == 1
        val r = RectF(x - half, y - half, x + half, y + half)
        if (hp == 0) {
            roundRect(c, RectF(x - half * 0.6f, y - half * 0.6f, x + half * 0.6f, y + half * 0.6f), dp(3f), 0xFF555555.toInt())
            return
        }
        val corner = tile * 0.3f // same rounding as the collision shape in the core
        roundRect(c, r, corner, if (team == 0) 0xFF2F6FDB.toInt() else 0xFFD84040.toInt())
        line.color = Color.WHITE
        line.strokeWidth = dp(1.5f)
        c.drawRoundRect(r, corner, corner, line)
        if (Native.tower(i, 8) == 1) {
            roundRect(c, r, corner, 0x889BE7FF.toInt()) // frozen: icy overlay
        }
        if (Native.tower(i, 9) == 1 || Native.tower(i, 8) == 1) {
            line.color = 0xFF7DD3FC.toInt()
            line.strokeWidth = dp(3f)
            c.drawRoundRect(r, corner, corner, line)
        }
        label(c, if (king) "K" else "T", x, y - half * 0.15f, half * 0.9f, Color.WHITE)
        label(c, hp.toString(), x, y + half * 0.62f, max(dp(8f), half * 0.4f), Color.WHITE)
        bar(c, x - half, y + half + dp(2f), half * 2, dp(4f), hp.toFloat() / maxHp, 0xFF4CAF50.toInt())
    }

    private fun bar(c: Canvas, x: Float, y: Float, w: Float, h: Float, f: Float, color: Int) {
        fill.color = 0xAA000000.toInt()
        c.drawRect(x, y, x + w, y + h, fill)
        fill.color = color
        c.drawRect(x, y, x + w * f.coerceIn(0f, 1f), y + h, fill)
    }

    private fun drawUnit(c: Canvas, i: Int, alpha: Float) {
        val team = Native.unit(i, 4)
        val state = Native.unit(i, 10)
        // invisible units are hidden from the enemy, own ones are drawn faded
        if (state == 4 && team != 0) return
        val px = Native.unit(i, 2) + (Native.unit(i, 0) - Native.unit(i, 2)) * alpha
        val py = Native.unit(i, 3) + (Native.unit(i, 1) - Native.unit(i, 3)) * alpha
        val rad = max(Native.unit(i, 11) / 1600f * tile, tile * 0.28f)
        val fly = Native.unit(i, 12) == 1
        val x = wx(px)
        var y = wy(py)
        if (fly) y -= rad * 0.5f
        val digging = Native.unit(i, 20) == 1
        if (state == 3 && !digging) y -= rad * 0.9f // spirit mid-jump
        val a = when {
            state == 4 -> 110
            state == 3 -> 170
            else -> 255
        }
        if (fly || (state == 3 && !digging)) {
            fill.color = 0x44000000
            c.drawOval(RectF(x - rad, wy(py) + rad * 0.3f, x + rad, wy(py) + rad * 0.8f), fill)
        }
        if (Native.unit(i, 15) == 1) {
            line.color = 0xFF7DD3FC.toInt()
            line.strokeWidth = dp(2.5f)
            c.drawCircle(x, y, rad * 1.15f, line)
        }
        val teamColor = if (team == 0) 0xFF3B82F6.toInt() else 0xFFEF4444.toInt()
        if (digging) {
            // miner underground: only a mound of earth, nothing to hit
            fill.color = 0xFF6D4C41.toInt()
            c.drawOval(RectF(x - rad * 0.8f, y - rad * 0.45f, x + rad * 0.8f, y + rad * 0.45f), fill)
            fill.color = 0xFF8D6E63.toInt()
            c.drawOval(RectF(x - rad * 0.5f, y - rad * 0.3f, x + rad * 0.5f, y + rad * 0.2f), fill)
            return
        }
        val token = tokenFor(Native.unit(i, 18))
        if (Native.unit(i, 14) == 1) {
            val r = RectF(x - rad, y - rad, x + rad, y + rad)
            fill.color = teamColor
            fill.alpha = 200
            c.drawRoundRect(r, rad * 0.2f, rad * 0.2f, fill)
            fill.alpha = 255
            if (token != null) {
                c.drawBitmap(token, null, RectF(x - rad * 0.6f, y - rad * 0.6f, x + rad * 0.6f, y + rad * 0.6f), tokenPaint)
            }
            line.color = Color.WHITE
            line.strokeWidth = dp(1.5f)
            c.drawRoundRect(r, rad * 0.2f, rad * 0.2f, line)
        } else if (token != null) {
            fill.color = teamColor
            fill.alpha = a
            c.drawCircle(x, y, rad, fill)
            tokenPaint.alpha = a
            c.drawBitmap(token, null, RectF(x - rad * 0.88f, y - rad * 0.88f, x + rad * 0.88f, y + rad * 0.88f), tokenPaint)
            tokenPaint.alpha = 255
            line.color = if (state == 2) 0xFFFFEB3B.toInt() else teamColor
            line.strokeWidth = if (state == 2) dp(2.5f) else dp(2f)
            line.alpha = a
            c.drawCircle(x, y, rad, line)
            line.alpha = 255
            fill.alpha = 255
        } else {
            fill.color = teamColor
            fill.alpha = a
            c.drawCircle(x, y, rad, fill)
            line.color = if (state == 2) 0xFFFFEB3B.toInt() else Color.WHITE
            line.strokeWidth = if (state == 2) dp(2.5f) else dp(1f)
            line.alpha = a
            c.drawCircle(x, y, rad, line)
            line.alpha = 255
            fill.alpha = 255
            txt.alpha = a
            label(c, Native.unit(i, 9).toChar().toString(), x, y, rad * 1.3f, Color.WHITE)
            txt.alpha = 255
        }

        val hp = Native.unit(i, 5)
        val maxHp = max(1, Native.unit(i, 6))
        val sh = Native.unit(i, 7)
        val maxSh = Native.unit(i, 8)
        if (hp < maxHp || sh > 0) {
            val bw = rad * 2f
            bar(c, x - bw / 2, y - rad - dp(5f), bw, dp(3f), hp.toFloat() / maxHp, 0xFF66BB6A.toInt())
            if (maxSh > 0 && sh > 0) bar(c, x - bw / 2, y - rad - dp(9f), bw, dp(3f), sh.toFloat() / maxSh, 0xFF4FC3F7.toInt())
        }
    }

    // ------------------------------------------------------------------ cards

    private fun drawHand(c: Canvas) {
        label(c, "NEXT", nextRect.centerX(), nextRect.top - dp(7f), dp(10f), 0xFFB0B8D8.toInt())
        drawCard(c, nextRect, Native.handKind(4), true, false, true)
        val elixir = Native.elixir(0)
        for (i in 0 until 4) {
            val kind = Native.handKind(i)
            val r = RectF(cardRects[i])
            if (i == selected) r.offset(0f, -dp(10f))
            drawCard(c, r, kind, false, i == selected, Native.defCost(kind) <= elixir)
        }
    }

    private fun drawCard(c: Canvas, r: RectF, kind: Int, small: Boolean, picked: Boolean, affordable: Boolean) {
        val rad = dp(8f)
        roundRect(c, r, rad, 0xFF2A2F4A.toInt())
        val d = artFor(kind)
        if (d != null) {
            val iw = max(1, d.intrinsicWidth).toFloat()
            val ih = max(1, d.intrinsicHeight).toFloat()
            val k = min(r.width() / iw, r.height() / ih)
            val w = iw * k
            val h = ih * k
            val l = r.centerX() - w / 2f
            val t = r.centerY() - h / 2f
            d.setBounds(l.toInt(), t.toInt(), (l + w).toInt(), (t + h).toInt())
            d.draw(c)
        } else {
            label(c, glyph(kind), r.centerX(), r.centerY() - if (small) 0f else dp(5f), r.width() * 0.5f, 0xFFE8EAF6.toInt())
            if (!small) label(c, Cards.title(kind), r.centerX(), r.bottom - dp(8f), dp(9f), Color.WHITE)
        }
        // elixir cost
        val br = r.width() * if (small) 0.2f else 0.17f
        fill.color = 0xFFD946EF.toInt()
        c.drawCircle(r.left + br * 0.9f, r.top + br * 0.9f, br, fill)
        label(c, Native.defCost(kind).toString(), r.left + br * 0.9f, r.top + br * 0.9f, br * 1.3f, Color.WHITE)
        line.color = if (picked) 0xFFFFD54F.toInt() else 0xFFB0B8D8.toInt()
        line.strokeWidth = if (picked) dp(3f) else dp(1.5f)
        c.drawRoundRect(r, rad, rad, line)
        if (!affordable) roundRect(c, r, rad, 0x88000000.toInt())
    }

    // ------------------------------------------------------------------ elixir

    private fun drawElixir(c: Canvas) {
        val e = Native.elixir(0)
        roundRect(c, elixRect, dp(8f), 0xFF2A2F4A.toInt())
        val badge = elixRect.height()
        val bx = elixRect.left + badge / 2f
        fill.color = 0xFFD946EF.toInt()
        c.drawCircle(bx, elixRect.centerY(), badge / 2f, fill)
        label(c, e.toString(), bx, elixRect.centerY(), badge * 0.6f, Color.WHITE)
        val left = elixRect.left + badge + dp(6f)
        val segW = (elixRect.right - dp(6f) - left) / 10f
        for (i in 0 until 10) {
            fill.color = if (i < e) 0xFFE040FB.toInt() else 0xFF3A4060.toInt()
            c.drawRoundRect(left + i * segW + dp(1.5f), elixRect.top + dp(5f), left + (i + 1) * segW - dp(1.5f), elixRect.bottom - dp(5f), dp(3f), dp(3f), fill)
        }
        if (Native.doubleElixir() == 1) label(c, "x2", elixRect.right - dp(18f), elixRect.centerY(), dp(11f), 0xFFFFF176.toInt())
    }

    // ------------------------------------------------------------------ overlay

    private fun drawOverlay(c: Canvas) {
        val o = Native.outcome()
        if (o == 0 && (againSent || replaySaved) && !isReplay && Native.netState() == 1) {
            againSent = false // a new match has started
            replaySaved = false
            selected = -1
        }
        val waitingHost = !vsBot && !isReplay && Native.netState() == 0
        if (waitingHost || o != 0) {
            fill.color = 0xAA000000.toInt()
            c.drawRect(0f, 0f, width.toFloat(), height.toFloat(), fill)
        }
        if (waitingHost) {
            label(c, "Ждем хоста...", width / 2f, height * 0.42f, dp(22f), Color.WHITE)
            button(c, "Отмена", 0, 1) { toMenu() }
        } else if (o != 0) {
            if (!replaySaved && !isReplay) saveReplay()
            replaySaved = true
            label(c, when (o) { 1 -> "ПОБЕДА"; 2 -> "ПОРАЖЕНИЕ"; else -> "НИЧЬЯ" }, width / 2f, height * 0.3f, dp(40f), 0xFFFFD54F.toInt())
            if (againSent && !vsBot) {
                label(c, "Ждем ответа...", width / 2f, height * 0.42f, dp(18f), Color.WHITE)
                button(c, "Отмена", 0, 1) { toMenu() }
            } else if (isReplay) {
                button(c, "В меню", 0, 1) { toMenu() }
            } else {
                button(c, "В меню", 0, 2) { toMenu() }
                val again = if (vsBot) "Заново" else "Заново ${Native.againCount()}/2"
                button(c, again, 1, 2) {
                    if (vsBot) {
                        Native.reset()
                        newMatch()
                    } else {
                        Native.again()
                        againSent = true
                    }
                }
            }
        } else if (System.currentTimeMillis() < msgUntil) {
            roundRect(c, RectF(width * 0.2f, arenaT + dp(8f), width * 0.8f, arenaT + dp(40f)), dp(8f), 0xCC000000.toInt())
            label(c, msg, width / 2f, arenaT + dp(24f), dp(13f), Color.WHITE)
        }
        if (isReplay && o == 0) smallButton(c, "Меню", RectF(width - dp(76f), height - dp(70f), width - dp(8f), height - dp(34f))) { toMenu() }
        if (!isReplay && !vsBot && Native.netDesync() == 1) label(c, "РАССИНХРОН", width / 2f, arenaT + dp(60f), dp(12f), 0xFFFF5252.toInt())
    }

    // ------------------------------------------------------------------ menus and flow

    // button number i of n in a column in the lower middle of the screen
    private fun button(c: Canvas, text: String, i: Int, n: Int, act: () -> Unit) {
        val bw = width * (if (n == 2) 0.4f else 0.7f)
        val bh = dp(52f)
        val x = if (n == 2) width * (0.08f + i * 0.44f) else (width - bw) / 2f
        val y = height * 0.5f + (if (n == 2) 0f else i * (bh + dp(14f)))
        smallButton(c, text, RectF(x, y, x + bw, y + bh), act)
    }

    private fun smallButton(c: Canvas, text: String, r: RectF, act: () -> Unit) {
        roundRect(c, r, dp(10f), 0xFF3B82F6.toInt())
        label(c, text, r.centerX(), r.centerY(), min(dp(18f), r.height() * 0.5f), Color.WHITE)
        buttons.add(Btn(r, act))
    }

    private fun back(c: Canvas, to: Screen) {
        smallButton(c, "<", RectF(dp(8f), dp(8f), dp(52f), dp(52f))) {
            Net.close()
            screen = to
        }
    }

    private fun drawMenus(c: Canvas) {
        val w = width / 2f
        when (screen) {
            Screen.MENU -> {
                label(c, "FOL ROYALE", w, height * 0.25f, dp(36f), 0xFFFFD54F.toInt())
                button(c, "Против бота", 0, 3) { Native.reset(); vsBot = true; isReplay = false; newMatch() }
                button(c, "Против игрока", 1, 3) { screen = Screen.VS }
                button(c, "Реплеи", 2, 3) {
                    replayFiles = replayDir.listFiles()?.sortedByDescending { it.name }?.take(8) ?: emptyList()
                    screen = Screen.REPLAYS
                }
                if (System.currentTimeMillis() < msgUntil) label(c, msg, w, height * 0.4f, dp(14f), Color.WHITE)
            }
            Screen.VS -> {
                back(c, Screen.MENU)
                label(c, "Против игрока", w, height * 0.25f, dp(28f), Color.WHITE)
                button(c, "Хост", 0, 2) { startHost() }
                button(c, "Клиент", 1, 2) { askIp(false) }
            }
            Screen.HOST_WAIT -> {
                label(c, "Ждем игрока...", w, height * 0.3f, dp(26f), Color.WHITE)
                label(c, "Ваш IP: ${Net.localIp()}  порт ${Net.PORT}", w, height * 0.4f, dp(16f), 0xFFB0B8D8.toInt())
                button(c, "Отмена", 0, 1) { Net.close(); screen = Screen.VS }
            }
            Screen.CONNECT -> {
                label(c, "Подключение...", w, height * 0.3f, dp(26f), Color.WHITE)
                button(c, "Отмена", 0, 1) { Net.close(); screen = Screen.VS }
            }
            Screen.REPLAYS -> {
                back(c, Screen.MENU)
                label(c, "Реплеи", w, dp(30f), dp(24f), Color.WHITE)
                if (replayFiles.isEmpty()) label(c, "Пока пусто", w, height * 0.4f, dp(16f), 0xFFB0B8D8.toInt())
                for ((i, f) in replayFiles.withIndex()) {
                    val r = RectF(width * 0.1f, dp(70f) + i * dp(56f), width * 0.9f, dp(70f) + i * dp(56f) + dp(46f))
                    smallButton(c, f.nameWithoutExtension, r) { playReplay(f) }
                }
            }
            Screen.GAME -> {}
        }
    }

    private fun newMatch() {
        selected = -1
        dragging = false
        againSent = false
        replaySaved = false
        screen = Screen.GAME
    }

    private fun toMenu() {
        Net.close()
        screen = Screen.MENU
    }

    private fun lost() {
        if (screen == Screen.GAME && !vsBot) {
            msg = "Соединение потеряно"
            msgUntil = System.currentTimeMillis() + 3000
            toMenu()
        }
    }

    private fun startHost() {
        screen = Screen.HOST_WAIT
        Net.host(this, {
            vsBot = false; isReplay = false
            Native.host()
            newMatch()
        }, {
            msg = "Не удалось открыть порт"
            msgUntil = System.currentTimeMillis() + 3000
            screen = Screen.VS
        }, { lost() })
    }

    private fun askIp(notFound: Boolean) {
        val et = android.widget.EditText(context)
        et.hint = "192.168.0.10"
        et.setText(lastIp)
        AlertDialog.Builder(context)
            .setTitle(if (notFound) "Не найдено. Введите IP хоста" else "IP хоста")
            .setView(et)
            .setPositiveButton("OK") { _, _ ->
                lastIp = et.text.toString().trim()
                screen = Screen.CONNECT
                Net.join(lastIp, this, {
                    vsBot = false; isReplay = false
                    Native.netJoin()
                    newMatch()
                }, { askIp(true) }, { lost() })
            }
            .setNegativeButton("Отмена", null)
            .show()
    }

    private fun saveReplay() {
        val n = Native.replayBuild()
        val bytes = ByteArray(n) { Native.replayByte(it).toByte() }
        try {
            replayDir.mkdirs()
            val name = java.text.SimpleDateFormat("yyyy-MM-dd_HH-mm-ss", java.util.Locale.US).format(java.util.Date())
            java.io.File(replayDir, "$name.rep").writeBytes(bytes)
        } catch (e: Exception) {
        }
    }

    private fun playReplay(f: java.io.File) {
        val bytes = try { f.readBytes() } catch (e: Exception) { return }
        Native.replayClear()
        for (b in bytes) Native.replayPut(b.toInt() and 0xFF)
        if (Native.replayPlay() == 1) {
            vsBot = false
            isReplay = true
            newMatch()
        }
    }

    // ------------------------------------------------------------------ input

    private fun inArena(x: Float, y: Float) =
        x >= arenaL && x < arenaL + 18 * tile && y >= arenaT && y < arenaT + 32 * tile

    private fun cardAt(x: Float, y: Float): Int {
        for (i in 0 until 4) {
            val r = RectF(cardRects[i])
            if (i == selected) r.offset(0f, -dp(10f))
            if (r.contains(x, y)) return i
        }
        return -1
    }

    private fun tryPlace(x: Float, y: Float) {
        if (selected < 0 || !inArena(x, y)) return
        val col = ((x - arenaL) / tile).toInt()
        val row = ((y - arenaT) / tile).toInt()
        val res = Native.place(Native.handKind(selected), col, 31 - row)
        if (res == 0) {
            selected = -1
        } else {
            msg = when (res) {
                3 -> "Not enough elixir"
                2 -> "Out of your deploy zone"
                4 -> "Card is not in hand"
                5 -> "Wait for the match"
                else -> "Can't place here"
            }
            msgUntil = System.currentTimeMillis() + 1200
        }
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        val x = e.x
        val y = e.y
        if (e.actionMasked == MotionEvent.ACTION_UP) {
            val hit = buttons.lastOrNull { it.r.contains(x, y) }
            if (hit != null) {
                hit.act()
                return true
            }
        }
        // menus, and the end / waiting overlays, only have buttons
        if (screen != Screen.GAME || Native.outcome() != 0 || (!vsBot && !isReplay && Native.netState() == 0)) return true
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                val i = cardAt(x, y)
                if (i >= 0) {
                    selected = i
                    dragging = true
                    tapPlace = false
                } else {
                    dragging = false
                    tapPlace = selected >= 0 && inArena(x, y)
                }
                dragX = x
                dragY = y
            }
            MotionEvent.ACTION_MOVE -> {
                dragX = x
                dragY = y
            }
            MotionEvent.ACTION_UP -> {
                if (dragging || tapPlace) tryPlace(x, y)
                dragging = false
                tapPlace = false
            }
            MotionEvent.ACTION_CANCEL -> {
                dragging = false
                tapPlace = false
            }
        }
        return true
    }
}
