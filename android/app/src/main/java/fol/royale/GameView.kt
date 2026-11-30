package fol.royale

import android.app.AlertDialog
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.view.MotionEvent
import android.view.View
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * Whole game screen on one Canvas: arena on top, then 4 hand cards with the next card
 * (smaller) on the left, elixir bar at the very bottom.
 * Card art: put PNGs in res/drawable-nodpi named card_<id>.png (ids are in Cards.kt),
 * cards without a picture are drawn with their glyph letter.
 *
 * Look: warm wood, stone and brass, every shape outlined in dark ink (see Ui.kt). What happens on the arena
 * (blows, shots, towers) is drawn by Battle.kt, the ground by Arena.kt.
 */
class GameView(ctx: Context) : View(ctx) {
    private val density = resources.displayMetrics.density
    private fun dp(v: Float) = v * density
    // the game font: put the .ttf at android/app/src/main/assets/fonts/royale.ttf, without it the system font is used
    private val ink = Ink(density, try {
        android.graphics.Typeface.createFromAsset(context.assets, "fonts/royale.ttf")
    } catch (e: Exception) {
        null
    })
    private val arena = Arena(ink)
    private val battle = Battle(ink) { tokenFor(it) }

    private val tickNs = 50_000_000L
    private var last = 0L
    private var acc = 0L
    private var nowMs = 0L

    // layout
    private var tile = 1f
    private var arenaL = 0f
    private var arenaT = 0f
    private var panelTop = 0f
    private val cardRects = Array(4) { RectF() }
    private val nextRect = RectF()
    private val elixRect = RectF()
    private val rect = RectF()
    private var arenaBmp: Bitmap? = null
    private var panelBmp: Bitmap? = null
    private var menuBmp: Bitmap? = null

    // input
    private var selected = -1
    private var dragging = false
    private var tapPlace = false
    private var dragX = 0f
    private var dragY = 0f
    private var msg = ""
    private var msgUntil = 0L
    private var pressing = false
    private var pressX = 0f
    private var pressY = 0f

    // screens: everything outside a match is drawn and tapped by hand, like the match itself
    private enum class Screen { MENU, VS, HOST_WAIT, CONNECT, REPLAYS, DECK, GAME }
    private var screen = Screen.MENU
    private var vsBot = true
    private var isReplay = false
    private var againSent = false
    private var replaySaved = false
    private var lastIp = ""
    private var replayFiles: List<java.io.File> = emptyList()
    private class Btn(val r: RectF, val act: () -> Unit)

    // your own deck for matches against the bot (8 cards, kept between launches); fewer than 8 = a random deck
    private val myDeck = ArrayList<Int>()
    private var deckLoaded = false
    private var startDecks: ByteArray? = null // both decks at the start of a bot match, kept in its replay

    // card ids by kind: the core also has Rage (kind 55), which is added here if Cards.kt does not list it yet
    // (art: res/drawable-nodpi/card_rage.png, without it the glyph is drawn)
    private val ids: List<String> = Cards.ids.toList().let { if ("rage" in it) it else it + "rage" }

    private fun playable(k: Int) = k in 0 until ids.size && Native.defCost(k) > 0

    private fun loadDeck() {
        deckLoaded = true
        val saved = context.getSharedPreferences("fol_royale", android.content.Context.MODE_PRIVATE).getString("deck", "") ?: ""
        myDeck.clear()
        for (id in saved.split(",")) {
            val k = ids.indexOf(id)
            if (k >= 0 && playable(k) && k !in myDeck && myDeck.size < 8) myDeck.add(k)
        }
    }

    private fun saveDeck() {
        context.getSharedPreferences("fol_royale", android.content.Context.MODE_PRIVATE).edit()
            .putString("deck", myDeck.joinToString(",") { ids[it] }).apply()
    }

    /** a new game against the bot: random decks from the core, then yours over your own */
    private fun resetBot() {
        Native.reset()
        if (!deckLoaded) loadDeck()
        if (myDeck.size == 8) {
            val order = myDeck.shuffled()
            for (i in 0 until 8) Native.setDeck(0, i, order[i])
        }
    }
    private val buttons = ArrayList<Btn>()
    private val replayDir get() = java.io.File(context.filesDir, "replays")

    // small animations
    private var elixShown = 0f
    private val slotKind = IntArray(5) { -1 }
    private val slotAt = LongArray(5)
    private var overAt = 0L
    private val grey = ColorMatrixColorFilter(ColorMatrix().apply { setSaturation(0.1f) })

    private val art = arrayOfNulls<Drawable>(ids.size)
    private val artTried = BooleanArray(ids.size)

    // round pictures of the cards for units on the arena (made lazily from the same card art)
    private val tokens = arrayOfNulls<Bitmap>(ids.size)
    private val tokenTried = BooleanArray(ids.size)
    private val tokenPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)

    private fun tokenFor(kind: Int): Bitmap? {
        if (kind < 0 || kind >= tokens.size) return null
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
            val id = resources.getIdentifier("card_" + ids[kind], "drawable", context.packageName)
            if (id != 0) art[kind] = context.getDrawable(id)
        }
        return art[kind]
    }

    // ------------------------------------------------------------------ layout

    override fun onSizeChanged(w: Int, h: Int, ow: Int, oh: Int) {
        val gap = dp(6f)
        val cw = (w - gap * 5) / 4.6f
        val ch = cw * 1.25f
        val elixH = dp(32f)
        elixRect.set(gap, h - gap - elixH, w - gap, h - gap)
        val cardTop = elixRect.top - gap - ch
        val nw = cw * 0.6f
        val nh = nw * 1.25f
        nextRect.set(gap, cardTop + (ch - nh) / 2f + dp(6f), gap + nw, cardTop + (ch - nh) / 2f + nh + dp(6f))
        for (i in 0 until 4) {
            val l = gap + nw + gap + i * (cw + gap)
            cardRects[i].set(l, cardTop, l + cw, cardTop + ch)
        }
        panelTop = cardTop - gap - dp(14f) // room for the "next" label
        tile = max(1f, min(w / 18f, panelTop / 32f))
        arenaL = (w - 18 * tile) / 2f
        arenaT = 0f
        arenaBmp = arena.build(tile)
        battle.tile = tile
        battle.arenaL = arenaL
        battle.arenaT = arenaT
        panelBmp = ink.woodBitmap(w, max(1, (h - panelTop).toInt()), 11L, dp(34f))
        buildMenuBackdrop(w, h)
    }

    private fun buildMenuBackdrop(w: Int, h: Int) {
        val bmp = Bitmap.createBitmap(max(1, w), max(1, h), Bitmap.Config.ARGB_8888)
        val cv = Canvas(bmp)
        val cell = dp(44f)
        val rnd = java.util.Random(3)
        var r = 0
        while (r * cell < h) {
            var col = 0
            while (col * cell < w) {
                ink.grassCell(cv, col * cell, r * cell, cell, col, r, rnd)
                col++
            }
            r++
        }
        ink.fill.shader = null
        ink.fill.color = 0x88140D08.toInt()
        cv.drawRect(0f, 0f, w.toFloat(), h.toFloat(), ink.fill)
        ink.vignette(cv, w.toFloat(), h.toFloat(), 0xD0)
        menuBmp = bmp
    }

    // ------------------------------------------------------------------ main loop

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        last = System.nanoTime()
        postInvalidateOnAnimation()
    }

    override fun onDraw(c: Canvas) {
        val now = System.nanoTime()
        nowMs = now / 1_000_000L
        val dtMs = min(100f, (now - last) / 1_000_000f)
        buttons.clear()
        if (screen != Screen.GAME) {
            last = now
            acc = 0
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
        c.drawColor(Pal.WOOD_D)
        drawArena(c, alpha)
        drawPanel(c)
        drawTime(c)
        if (isReplay) drawReplayDecks(c) else drawHand(c)
        drawElixir(c, dtMs)
        drawOverlay(c)
        if (!isReplay && vsBot && Native.outcome() != 0) drawEnemyDeckReveal(c)
        postInvalidateOnAnimation()
    }

    // ------------------------------------------------------------------ time

    // timer in the top-right corner (that corner of the arena is out of play anyway)
    private fun drawTime(c: Canvas) {
        val sec = Native.secondsLeft()
        val ot = Native.overtime() == 1
        val t = String.format("%d:%02d", sec / 60, sec % 60)
        val h = tile * 0.9f
        val w = tile * 2.7f
        val right = arenaL + 18 * tile - tile * 0.15f
        val top = arenaT + (tile - h) / 2f + dp(2f)
        val urgent = sec <= 10 && Native.outcome() == 0
        val k = if (urgent) 1f + 0.06f * sin(nowMs * 0.012f) else 1f
        c.save()
        c.scale(k, k, right - w / 2f, top + h / 2f)
        rect.set(right - w, top, right, top + h)
        if (ot || urgent) ink.plate(c, rect, h * 0.3f, Pal.FOE, Pal.FOE_D) else ink.plate(c, rect, h * 0.3f)
        val col = if (ot || urgent) 0xFFFFFFFF.toInt() else Pal.WOOD_D
        ink.label(c, t, rect.centerX(), rect.centerY(), h * 0.6f, col, if (ot || urgent) Pal.INK else 0)
        c.restore()
    }

    // ------------------------------------------------------------------ arena

    private fun drawArena(c: Canvas, alpha: Float) {
        arenaBmp?.let { c.drawBitmap(it, arenaL, arenaT, null) }
        arena.drawRipples(c, arenaL, arenaT, tile, nowMs)

        // own half highlight while a unit card is picked
        if (selected >= 0) {
            val kind = Native.handKind(selected)
            val pulse = (0x20 + 0x16 * (0.5f + 0.5f * sin(nowMs * 0.005f))).toInt()
            ink.fill.shader = null
            ink.fill.color = (pulse shl 24) or 0xFFFFFF
            if (Native.defAnywhere(kind) == 1) {
                // miner: any cell (the river, towers and buildings are refused by the ghost)
                c.drawRect(arenaL, arenaT, arenaL + 18 * tile, arenaT + 32 * tile, ink.fill)
            } else if (Native.defIsSpell(kind) == 0) {
                // deploy zone: own half, plus the pocket of a destroyed enemy princess tower (per half, merged rows)
                for (half in 0 until 2) {
                    val l = arenaL + half * 9 * tile
                    val r = arenaL + (half * 9 + 9) * tile
                    var from = -1
                    for (row in 0..32) {
                        val ok = row < 32 && Native.deployCell(half * 9, 31 - row) == 1
                        if (ok && from < 0) from = row
                        if (!ok && from >= 0) {
                            c.drawRect(l, arenaT + from * tile, r, arenaT + row * tile, ink.fill)
                            from = -1
                        }
                    }
                }
            }
        }

        battle.update(alpha, nowMs)
        battle.draw(c)
        drawPending(c)

        // ghost: the unit is shown on the cell it would land on, not under the finger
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
            rect.set(arenaL + x0 * tile, arenaT + topRow * tile, arenaL + (x0 + fw) * tile, arenaT + (topRow + fh) * tile)
            ink.rrect(c, rect, tile * 0.3f, if (fits) 0x44FFFFFF else 0x66FF3030)
            ink.outline(c, rect, tile * 0.3f, dp(2f), if (fits) 0xCCFFFFFF.toInt() else 0xFFFF6B5E.toInt())
            val cx = rect.centerX()
            val cy = rect.centerY()
            val rad = tile * 0.5f * max(fw, fh)
            val token = tokenFor(kind)
            ink.disc(c, cx, cy, rad, Pal.alpha(Pal.ALLY, 0.55f))
            if (token != null) {
                tokenPaint.alpha = 170
                rect.set(cx - rad * 0.88f, cy - rad * 0.88f, cx + rad * 0.88f, cy + rad * 0.88f)
                c.drawBitmap(token, null, rect, tokenPaint)
                tokenPaint.alpha = 255
            } else {
                ink.label(c, glyph(kind), cx, cy, rad * 1.3f, 0xFFFFFFFF.toInt())
            }
        }
    }

    // cards you have placed that have not landed yet: see-through token with a progress ring, only you see it
    private fun drawPending(c: Canvas) {
        for (i in 0 until Native.pendingCount()) {
            val kind = Native.pending(i, 2)
            val x = battleX(Native.pending(i, 0))
            val y = battleY(Native.pending(i, 1))
            val rad = tile * 0.5f * max(Native.defFootprint(kind, 0), Native.defFootprint(kind, 1))
            val total = max(1, Native.pending(i, 4))
            val done = (1f - Native.pending(i, 3).toFloat() / total).coerceIn(0f, 1f)
            ink.disc(c, x, y, rad, Pal.alpha(Pal.ALLY, 0.35f))
            val token = tokenFor(kind)
            if (token != null) {
                tokenPaint.alpha = 100
                rect.set(x - rad * 0.88f, y - rad * 0.88f, x + rad * 0.88f, y + rad * 0.88f)
                c.drawBitmap(token, null, rect, tokenPaint)
                tokenPaint.alpha = 255
            } else {
                ink.label(c, glyph(kind), x, y, rad * 1.3f, 0xFFFFFFFF.toInt(), Pal.INK, Paint.Align.CENTER, 0.6f)
            }
            rect.set(x - rad, y - rad, x + rad, y + rad)
            ink.line.strokeWidth = dp(4.5f)
            ink.line.color = Pal.INK
            c.drawArc(rect, -90f, 360f * done, false, ink.line)
            ink.line.strokeWidth = dp(2.5f)
            ink.line.color = Pal.BRASS_L
            c.drawArc(rect, -90f, 360f * done, false, ink.line)
        }
    }

    private fun battleX(v: Int) = arenaL + v / 1600f * tile
    private fun battleY(v: Int) = arenaT + (32f - v / 1600f) * tile

    private fun glyph(kind: Int): String = Native.defGlyph(kind).toChar().toString()

    // ------------------------------------------------------------------ panel with the cards

    private fun drawPanel(c: Canvas) {
        val pb = panelBmp ?: return
        // soft shadow of the arena edge on the panel, then the wood, then a brass trim
        c.drawBitmap(pb, 0f, panelTop, null)
        ink.fill.shader = ink.vgrad(panelTop, panelTop + dp(10f), 0x66000000, 0x00000000)
        c.drawRect(0f, panelTop, width.toFloat(), panelTop + dp(10f), ink.fill)
        ink.fill.shader = null
        ink.fill.color = Pal.INK
        c.drawRect(0f, panelTop - dp(4f), width.toFloat(), panelTop + dp(3f), ink.fill)
        ink.fill.color = Pal.BRASS_D
        c.drawRect(0f, panelTop - dp(3f), width.toFloat(), panelTop + dp(1f), ink.fill)
        ink.fill.color = Pal.BRASS_L
        c.drawRect(0f, panelTop - dp(3f), width.toFloat(), panelTop - dp(1.5f), ink.fill)
    }

    // ------------------------------------------------------------------ cards

    private fun drawHand(c: Canvas) {
        ink.label(c, "ДАЛЕЕ", nextRect.centerX(), nextRect.top - dp(9f), dp(10f), Pal.PARCH)
        val elixir = max(0, Native.elixir(0) - reserved())
        drawCard(c, nextRect, Native.handKind(4), 4, true, false, true)
        for (i in 0 until 4) {
            val kind = Native.handKind(i)
            rect.set(cardRects[i])
            if (i == selected) rect.offset(0f, -dp(12f))
            drawCard(c, rect, kind, i, false, i == selected, Native.defCost(kind) <= elixir)
        }
    }

    // ---- replay: your deck small at the bottom, the enemy's at the top, nothing to pick

    private val miniRects = Array(8) { RectF() }

    private fun sortedDeck(side: Int): IntArray {
        val a = IntArray(8) { Native.deckKind(side, it) }
        a.sort()
        return a
    }

    private fun drawMini(c: Canvas, r: RectF, kind: Int) {
        val rad = dp(5f)
        ink.rrect(c, r, rad, Pal.INK)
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
            ink.slab(c, r, rad, Pal.STONE, Pal.STONE_D, dp(1.5f))
            ink.label(c, glyph(kind), r.centerX(), r.centerY(), r.width() * 0.5f, 0xFFFFFFFF.toInt())
        }
        val br = r.width() * 0.2f
        val dx = r.left + br * 1.0f
        val dy = r.top + br * 1.6f
        ink.drop(c, dx, dy, br, Pal.ELIXIR_L, Pal.ELIXIR, Pal.ELIXIR_D)
        ink.label(c, Native.defCost(kind).toString(), dx, dy + br * 0.1f, br * 1.2f, 0xFFFFFFFF.toInt())
        ink.outline(c, r, rad, dp(1.6f))
    }

    /** 8 small cards in a row inside [left, right] with their top at `top` */
    private fun deckRow(c: Canvas, side: Int, left: Float, right: Float, top: Float, maxW: Float) {
        val gap = dp(3f)
        val cw = min(maxW, (right - left - gap * 7) / 8f)
        val ch = cw * 1.25f
        val total = cw * 8 + gap * 7
        val l0 = left + (right - left - total) / 2f
        val deck = sortedDeck(side)
        for (i in 0 until 8) {
            miniRects[i].set(l0 + i * (cw + gap), top, l0 + i * (cw + gap) + cw, top + ch)
            drawMini(c, miniRects[i], deck[i])
        }
    }

    private fun drawReplayDecks(c: Canvas) {
        val gap = dp(6f)
        // yours: in the panel, where the hand normally is
        deckRow(c, 0, gap, width - gap, cardRects[0].top - dp(2f), dp(60f))
        // the enemy's: a strip at the top of the screen, left of the timer
        val timerW = tile * 2.7f + tile * 0.4f
        val avail = width - gap * 2 - timerW
        val cw = min(dp(34f), (avail - dp(3f) * 7) / 8f)
        deckRow(c, 1, gap, gap + avail, dp(4f), cw)
    }

    // after a game against the bot: its deck is shown under the result
    private fun drawEnemyDeckReveal(c: Canvas) {
        val w = width.toFloat()
        val cw = min(dp(40f), (w - dp(30f) - dp(3f) * 7) / 8f)
        val top = height * 0.28f + dp(70f)
        ink.label(c, "КОЛОДА ВРАГА", w / 2f, top - dp(10f), dp(11f), Pal.PARCH)
        deckRow(c, 1, dp(15f), w - dp(15f), top, cw)
    }

    private fun drawCard(c: Canvas, r: RectF, kind: Int, slot: Int, small: Boolean, picked: Boolean, affordable: Boolean) {
        if (slotKind[slot] != kind) {
            // a new card came into this place: it pops in
            if (slotKind[slot] != -1) slotAt[slot] = nowMs
            slotKind[slot] = kind
        }
        val age = (nowMs - slotAt[slot]).toFloat()
        val sc = if (age < 240f) 0.7f + 0.3f * backOut(age / 240f) else 1f
        c.save()
        if (sc != 1f) c.scale(sc, sc, r.centerX(), r.centerY())
        val rad = dp(9f)
        rect.set(r.left, r.top + dp(3f), r.right, r.bottom + dp(3f))
        ink.rrect(c, rect, rad, 0x66000000)
        ink.rrect(c, r, rad, Pal.INK)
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
            if (!affordable) d.colorFilter = grey
            d.draw(c)
            d.colorFilter = null
        } else {
            ink.slab(c, r, rad, Pal.STONE, Pal.STONE_D, dp(2f))
            ink.label(c, glyph(kind), r.centerX(), r.centerY() - if (small) 0f else dp(5f), r.width() * 0.5f, 0xFFFFFFFF.toInt())
            if (!small) ink.label(c, Cards.title(kind), r.centerX(), r.bottom - dp(9f), dp(9f), 0xFFFFFFFF.toInt())
        }
        if (!affordable) ink.rrect(c, r, rad, 0x66120C07)
        // elixir cost in a drop
        val br = r.width() * if (small) 0.19f else 0.16f
        val dx = r.left + br * 1.05f
        val dy = r.top + br * 1.75f
        ink.drop(c, dx, dy, br, if (affordable) Pal.ELIXIR_L else 0xFFB9A8B3.toInt(), Pal.ELIXIR, if (affordable) Pal.ELIXIR_D else 0xFF6B5A66.toInt())
        ink.label(c, Native.defCost(kind).toString(), dx, dy + br * 0.1f, br * 1.2f, 0xFFFFFFFF.toInt())
        if (picked) {
            val glow = 0.6f + 0.4f * sin(nowMs * 0.012f)
            ink.outline(c, r, rad, dp(5f), Pal.alpha(Pal.BRASS_L, 0.5f * glow))
            ink.outline(c, r, rad, dp(3f), Pal.BRASS)
        } else {
            ink.outline(c, r, rad, dp(2.5f))
        }
        c.restore()
    }

    // ------------------------------------------------------------------ elixir

    /** elixir already spent on your cards that have not landed yet */
    private fun reserved(): Int {
        var r = 0
        for (i in 0 until Native.pendingCount()) r += Native.defCost(Native.pending(i, 2))
        return r
    }

    private fun drawElixir(c: Canvas, dtMs: Float) {
        // the cost of a card is taken as soon as it is put down (the see-through one waiting to land), not when it lands
        val e = max(0, Native.elixir(0) - reserved())
        val target = if (e >= 10) 10f else e + Native.elixirProgress() / 1000f
        elixShown += (target - elixShown) * min(1f, dtMs * 0.016f)
        if (kotlin.math.abs(target - elixShown) < 0.004f) elixShown = target

        val h = elixRect.height()
        val barH = h * 0.62f
        val bx = elixRect.left + h * 0.95f
        rect.set(bx, elixRect.centerY() - barH / 2f, elixRect.right, elixRect.centerY() + barH / 2f)
        val bar = RectF(rect)
        ink.pillBar(c, bar, elixShown / 10f, Pal.ELIXIR_L, Pal.ELIXIR_D, 0xFF2A1A22.toInt(), dp(2.5f))
        // marks between the ten units
        ink.line.strokeWidth = dp(1.2f)
        ink.line.color = 0x66000000
        for (k in 1 until 10) {
            val x = bar.left + bar.width() * k / 10f
            c.drawLine(x, bar.top + dp(3f), x, bar.bottom - dp(3f), ink.line)
        }
        // the elixir drop with the number sits on the left end of the bar
        val dr = h * 0.5f
        ink.drop(c, elixRect.left + h * 0.55f, elixRect.centerY() + dr * 0.15f, dr)
        ink.label(c, e.toString(), elixRect.left + h * 0.55f, elixRect.centerY() + dr * 0.25f, h * 0.55f, 0xFFFFFFFF.toInt())
        if (Native.doubleElixir() == 1) {
            val pulse = 1f + 0.08f * sin(nowMs * 0.01f)
            ink.label(c, "x2", elixRect.right - dp(20f), elixRect.centerY(), dp(14f) * pulse, Pal.BRASS_L)
        }
    }

    // ------------------------------------------------------------------ overlay

    private fun drawOverlay(c: Canvas) {
        val o = Native.outcome()
        if (o == 0 && (againSent || replaySaved) && !isReplay && Native.netState() == 1) {
            againSent = false // a new match has started
            replaySaved = false
            selected = -1
            overAt = 0L
        }
        val waitingHost = !vsBot && !isReplay && Native.netState() == 0
        val w = width.toFloat()
        val h = height.toFloat()
        if (waitingHost || o != 0) {
            ink.fill.shader = null
            ink.fill.color = 0xB0140D08.toInt()
            c.drawRect(0f, 0f, w, h, ink.fill)
        }
        if (waitingHost) {
            infoPlate(c, "Ждём хоста" + dots(), null)
            btn(c, "Отмена", colBtn(0, 1, 0.52f), 3) { toMenu() }
        } else if (o != 0) {
            if (!replaySaved && !isReplay) saveReplay()
            replaySaved = true
            if (overAt == 0L) overAt = nowMs
            drawResult(c, o)
            if (againSent && !vsBot) {
                infoPlate(c, "Ждём ответа" + dots(), null)
                btn(c, "Отмена", colBtn(0, 1, 0.56f), 3) { toMenu() }
            } else if (isReplay) {
                btn(c, "В меню", colBtn(0, 1, 0.52f), 2) { toMenu() }
            } else {
                btn(c, "В меню", rowBtn(0), 2) { toMenu() }
                val again = if (vsBot) "Заново" else "Заново ${Native.againCount()}/2"
                btn(c, again, rowBtn(1), 1) {
                    if (vsBot) {
                        resetBot()
                        newMatch()
                    } else {
                        Native.again()
                        againSent = true
                    }
                }
            }
        } else if (System.currentTimeMillis() < msgUntil) {
            hint(c, msg, arenaT + 16f * tile)
        }
        if (isReplay && o == 0) {
            rect.set(w - dp(86f), h - dp(88f), w - dp(10f), h - dp(40f))
            btn(c, "Меню", RectF(rect), 2, dp(15f)) { toMenu() }
        }
        if (!isReplay && !vsBot && Native.netDesync() == 1) ink.label(c, "РАССИНХРОН", w / 2f, arenaT + dp(64f), dp(13f), 0xFFFF8F82.toInt())
    }

    private fun dots(): String = ".".repeat(1 + ((nowMs / 400L) % 3L).toInt())

    private fun drawResult(c: Canvas, o: Int) {
        val w = width / 2f
        val t = ((nowMs - overAt) / 420f).coerceIn(0f, 1f)
        val k = 0.5f + 0.5f * backOut(t)
        val cy = height * 0.28f
        c.save()
        c.scale(k, k, w, cy)
        val ribW = min(width * 0.7f, dp(280f))
        when (o) {
            1 -> {
                ink.ribbon(c, w, cy, ribW, dp(66f), Pal.ALLY, Pal.ALLY_D, Pal.ALLY_L)
                ink.crown(c, w, cy - dp(58f), dp(26f))
                ink.label(c, "ПОБЕДА", w, cy, dp(36f), Pal.BRASS_L)
            }
            2 -> {
                ink.ribbon(c, w, cy, ribW, dp(66f), Pal.FOE, Pal.FOE_D, Pal.FOE_L)
                ink.label(c, "ПОРАЖЕНИЕ", w, cy, dp(30f), 0xFFFFFFFF.toInt())
            }
            else -> {
                ink.ribbon(c, w, cy, ribW, dp(66f), Pal.STONE, Pal.STONE_D, Pal.STONE_L)
                ink.swords(c, w, cy - dp(52f), dp(26f))
                ink.label(c, "НИЧЬЯ", w, cy, dp(36f), 0xFFFFFFFF.toInt())
            }
        }
        c.restore()
    }

    // ------------------------------------------------------------------ menus

    /** button number i of n in a column in the lower middle of the screen */
    private fun colBtn(i: Int, n: Int, top: Float = 0.46f): RectF {
        val bw = width * 0.74f
        val bh = dp(66f)
        val x = (width - bw) / 2f
        val y = height * top + i * (bh + dp(14f))
        return RectF(x, y, x + bw, y + bh)
    }

    /** the two buttons side by side under the result */
    private fun rowBtn(i: Int): RectF {
        val bw = width * 0.4f
        val bh = dp(62f)
        val x = width * (0.08f + i * 0.44f)
        val y = height * 0.5f
        return RectF(x, y, x + bw, y + bh)
    }

    /** style: 0 gold, 1 green, 2 wood, 3 red, 4 blue */
    private fun btn(c: Canvas, text: String, r: RectF, style: Int, size: Float = dp(21f), act: () -> Unit) {
        val pressed = pressing && r.contains(pressX, pressY)
        val face: Int
        val light: Int
        val edge: Int
        when (style) {
            0 -> { face = Pal.BRASS; light = Pal.BRASS_L; edge = Pal.BRASS_D }
            1 -> { face = Pal.GREEN; light = Pal.GREEN_L; edge = Pal.GREEN_D }
            3 -> { face = Pal.FOE; light = Pal.FOE_L; edge = Pal.FOE_D }
            4 -> { face = Pal.ALLY; light = Pal.ALLY_L; edge = Pal.ALLY_D }
            else -> { face = Pal.WOOD_L; light = Pal.shift(Pal.WOOD_L, 28); edge = Pal.WOOD_D }
        }
        val f = ink.button(c, r, face, light, edge, pressed)
        ink.label(c, text, f.centerX(), f.centerY(), min(size, f.height() * 0.5f), 0xFFFFFFFF.toInt())
        buttons.add(Btn(RectF(r), act))
    }

    private fun backBtn(c: Canvas, to: Screen) {
        btn(c, "<", RectF(dp(10f), dp(10f), dp(66f), dp(62f)), 2, dp(22f)) {
            Net.close()
            screen = to
        }
    }

    /** title band across the screen */
    private fun header(c: Canvas, text: String, cy: Float) {
        ink.ribbon(c, width / 2f, cy, min(width * 0.62f, dp(250f)), dp(56f), Pal.ALLY, Pal.ALLY_D, Pal.ALLY_L, false)
        ink.label(c, text, width / 2f, cy, dp(26f), 0xFFFFFFFF.toInt())
    }

    private fun infoPlate(c: Canvas, text: String, sub: String?) {
        rect.set(width * 0.1f, height * 0.26f, width * 0.9f, height * 0.26f + dp(if (sub == null) 70f else 100f))
        ink.plate(c, rect, dp(14f))
        ink.label(c, text, rect.centerX(), rect.top + dp(35f), dp(24f), Pal.WOOD_D, 0)
        if (sub != null) ink.label(c, sub, rect.centerX(), rect.top + dp(72f), dp(15f), Pal.WOOD, 0)
    }

    private fun backdrop(c: Canvas) {
        val m = menuBmp
        if (m != null) c.drawBitmap(m, 0f, 0f, null) else c.drawColor(Pal.WOOD_D)
        // a few motes of light drifting up
        for (i in 0 until 14) {
            val sp = 0.00003f * (1f + noise(i * 5))
            val y = height - ((nowMs * sp + noise(i * 7)) % 1f) * height
            val x = noise(i * 3) * width + sin(nowMs * 0.0007f + i) * dp(14f)
            ink.disc(c, x, y, dp(1.5f + 2f * noise(i * 11)), 0x55FFE9A8)
        }
    }

    private fun drawMenus(c: Canvas) {
        val w = width / 2f
        backdrop(c)
        when (screen) {
            Screen.MENU -> {
                // the title is one banner: "FOL" in gold and "ROYALE" in white on the same line, centred together
                val bw = min(width * 0.86f, dp(340f))
                val bcy = height * 0.24f
                ink.ribbon(c, w, bcy, bw, dp(76f), Pal.ALLY, Pal.ALLY_D, Pal.ALLY_L, false)
                val ts = min(dp(40f), bw / 8.2f)
                ink.text.textSize = ts
                ink.text.style = Paint.Style.FILL
                val wFol = ink.text.measureText("FOL")
                val wRoy = ink.text.measureText("ROYALE")
                val gap = ts * 0.32f
                val x0 = w - (wFol + gap + wRoy) / 2f
                ink.label(c, "FOL", x0, bcy, ts, Pal.BRASS_L, Pal.INK, Paint.Align.LEFT)
                ink.label(c, "ROYALE", x0 + wFol + gap, bcy, ts, 0xFFFFFFFF.toInt(), Pal.INK, Paint.Align.LEFT)
                btn(c, "Против бота", colBtn(0, 4, 0.4f), 0) { resetBot(); vsBot = true; isReplay = false; newMatch() }
                btn(c, "Против игрока", colBtn(1, 4, 0.4f), 1) { screen = Screen.VS }
                btn(c, "Колода", colBtn(2, 4, 0.4f), 4) {
                    if (!deckLoaded) loadDeck()
                    screen = Screen.DECK
                }
                btn(c, "Реплеи", colBtn(3, 4, 0.4f), 2) {
                    replayFiles = replayDir.listFiles()?.sortedByDescending { it.name }?.take(8) ?: emptyList()
                    screen = Screen.REPLAYS
                }
                if (System.currentTimeMillis() < msgUntil) toast(c, msg)
            }
            Screen.VS -> {
                backBtn(c, Screen.MENU)
                header(c, "Против игрока", height * 0.22f)
                btn(c, "Хост", colBtn(0, 2, 0.4f), 1) { startHost() }
                btn(c, "Клиент", colBtn(1, 2, 0.4f), 4) { askIp(false) }
                if (System.currentTimeMillis() < msgUntil) toast(c, msg)
            }
            Screen.HOST_WAIT -> {
                infoPlate(c, "Ждём игрока" + dots(), "Ваш IP: ${Net.localIp()}   порт ${Net.PORT}")
                btn(c, "Отмена", colBtn(0, 1, 0.56f), 3) { Net.close(); screen = Screen.VS }
            }
            Screen.CONNECT -> {
                infoPlate(c, "Подключение" + dots(), null)
                btn(c, "Отмена", colBtn(0, 1, 0.5f), 3) { Net.close(); screen = Screen.VS }
            }
            Screen.REPLAYS -> {
                backBtn(c, Screen.MENU)
                header(c, "Реплеи", dp(92f))
                if (replayFiles.isEmpty()) {
                    ink.label(c, "Пока пусто", w, height * 0.45f, dp(18f), Pal.PARCH)
                }
                for ((i, f) in replayFiles.withIndex()) {
                    val top = dp(140f) + i * dp(58f)
                    val r = RectF(width * 0.08f, top, width * 0.92f, top + dp(50f))
                    val pressed = pressing && r.contains(pressX, pressY)
                    if (pressed) r.offset(0f, dp(2f))
                    ink.plate(c, r, dp(12f))
                    ink.label(c, replayTitle(f), r.left + dp(18f), r.centerY(), dp(17f), Pal.WOOD_D, 0, Paint.Align.LEFT)
                    // play triangle
                    ink.path.reset()
                    val px = r.right - dp(32f)
                    ink.path.moveTo(px - dp(7f), r.centerY() - dp(10f))
                    ink.path.lineTo(px + dp(9f), r.centerY())
                    ink.path.lineTo(px - dp(7f), r.centerY() + dp(10f))
                    ink.path.close()
                    ink.fill.shader = null
                    ink.fill.color = Pal.GREEN
                    c.drawPath(ink.path, ink.fill)
                    ink.line.strokeWidth = dp(2f)
                    ink.line.color = Pal.INK
                    c.drawPath(ink.path, ink.line)
                    buttons.add(Btn(RectF(r), { playReplay(f) }))
                }
            }
            Screen.DECK -> drawDeckScreen(c)
            Screen.GAME -> {}
        }
    }

    // ------------------------------------------------------------------ deck builder

    private fun drawDeckScreen(c: Canvas) {
        if (!deckLoaded) loadDeck()
        backBtn(c, Screen.MENU)
        header(c, "Колода", dp(92f))
        val w = width.toFloat()
        val gap = dp(3f)
        val side = dp(8f)
        val cw = (w - side * 2 - gap * 7) / 8f
        val ch = cw * 1.25f
        // the 8 places of your deck
        val slotTop = dp(132f)
        for (i in 0 until 8) {
            val r = RectF(side + i * (cw + gap), slotTop, side + i * (cw + gap) + cw, slotTop + ch)
            if (i < myDeck.size) {
                val k = myDeck[i]
                drawMini(c, r, k)
                buttons.add(Btn(RectF(r)) {
                    myDeck.remove(k)
                    saveDeck()
                })
            } else {
                ink.rrect(c, r, dp(5f), 0x44000000)
                ink.outline(c, r, dp(5f), dp(1.5f), 0x66FFFFFF)
            }
        }
        var sum = 0
        for (k in myDeck) sum += Native.defCost(k)
        val avg = if (myDeck.isEmpty()) "-" else String.format(java.util.Locale.US, "%.1f", sum / myDeck.size.toFloat())
        val status = if (myDeck.size == 8) "Колода готова   эликсир в среднем $avg" else "${myDeck.size}/8   без полной колоды будет случайная"
        ink.label(c, status, w / 2f, slotTop + ch + dp(14f), dp(12f), if (myDeck.size == 8) Pal.BRASS_L else Pal.PARCH)
        // every card: tap to put it in / take it out
        var idx = 0
        val gridTop = slotTop + ch + dp(30f)
        for (k in 0 until ids.size) {
            if (!playable(k)) continue
            val col = idx % 8
            val row = idx / 8
            idx++
            val r = RectF(side + col * (cw + gap), gridTop + row * (ch + gap), side + col * (cw + gap) + cw, gridTop + row * (ch + gap) + ch)
            drawMini(c, r, k)
            val chosen = k in myDeck
            if (chosen) {
                ink.rrect(c, r, dp(5f), 0x99120C07.toInt())
                ink.outline(c, r, dp(5f), dp(2.5f), Pal.BRASS)
            }
            buttons.add(Btn(RectF(r)) {
                if (chosen) {
                    myDeck.remove(k)
                    saveDeck()
                } else if (myDeck.size >= 8) {
                    msg = "В колоде уже 8 карт"
                    msgUntil = System.currentTimeMillis() + 1200
                } else {
                    myDeck.add(k)
                    saveDeck()
                }
            })
        }
        val rows = (idx + 7) / 8
        val bottom = gridTop + rows * (ch + gap)
        val by = min(height - dp(76f), bottom + dp(12f))
        btn(c, "Очистить", RectF(w * 0.28f, by, w * 0.72f, by + dp(52f)), 3, dp(17f)) {
            myDeck.clear()
            saveDeck()
        }
        if (System.currentTimeMillis() < msgUntil) toast(c, msg)
    }

    private fun toast(c: Canvas, s: String) = hint(c, s, height * 0.4f)

    /** a hint in the middle of the screen, no plate behind it: white text with a dark outline that rises a little and fades out */
    private fun hint(c: Canvas, s: String, cy: Float) {
        val left = (msgUntil - System.currentTimeMillis()).toFloat()
        val total = 1200f
        val fade = (left / 350f).coerceIn(0f, 1f)
        val rise = (1f - (left / total).coerceIn(0f, 1f)) * dp(22f)
        val size = min(dp(24f), width * 0.9f / max(8, s.length) * 1.9f)
        ink.label(c, s, width / 2f, cy - rise, size, 0xFFFFFFFF.toInt(), Pal.INK, Paint.Align.CENTER, fade)
    }

    /** "2026-11-30_02-45-10" -> "30.11.2026   02:45" */
    private fun replayTitle(f: java.io.File): String {
        val p = f.nameWithoutExtension.split("_")
        if (p.size == 2) {
            val d = p[0].split("-")
            val t = p[1].split("-")
            if (d.size == 3 && t.size == 3) return "${d[2]}.${d[1]}.${d[0]}   ${t[0]}:${t[1]}"
        }
        return f.nameWithoutExtension
    }

    // ------------------------------------------------------------------ flow

    private fun newMatch() {
        startDecks = if (vsBot && !isReplay) ByteArray(16) { Native.deckKind(it / 8, it % 8).toByte() } else null
        selected = -1
        dragging = false
        againSent = false
        replaySaved = false
        overAt = 0L
        elixShown = 0f
        slotKind.fill(-1)
        battle.clear()
        screen = Screen.GAME
    }

    private fun toMenu() {
        Net.close()
        battle.clear()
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
        var bytes = ByteArray(n) { Native.replayByte(it).toByte() }
        // a match against the bot starts from decks that are not in the log: keep them in front of it
        startDecks?.let { bytes = byteArrayOf('F'.code.toByte(), 'D'.code.toByte(), 1) + it + bytes }
        try {
            replayDir.mkdirs()
            val name = java.text.SimpleDateFormat("yyyy-MM-dd_HH-mm-ss", java.util.Locale.US).format(java.util.Date())
            java.io.File(replayDir, "$name.rep").writeBytes(bytes)
        } catch (e: Exception) {
        }
    }

    private fun playReplay(f: java.io.File) {
        val raw = try { f.readBytes() } catch (e: Exception) { return }
        var bytes = raw
        var decks: ByteArray? = null
        if (raw.size > 19 && raw[0] == 'F'.code.toByte() && raw[1] == 'D'.code.toByte() && raw[2] == 1.toByte()) {
            decks = raw.copyOfRange(3, 19)
            bytes = raw.copyOfRange(19, raw.size)
        }
        Native.replayClear()
        for (b in bytes) Native.replayPut(b.toInt() and 0xFF)
        if (Native.replayPlay() == 1) {
            decks?.let { d -> for (i in 0 until 16) Native.setDeck(i / 8, i % 8, d[i].toInt() and 0xFF) }
            vsBot = false
            isReplay = true
            newMatch()
        }
    }

    // ------------------------------------------------------------------ input

    private fun inArena(x: Float, y: Float) =
        x >= arenaL && x < arenaL + 18 * tile && y >= arenaT && y < arenaT + 32 * tile

    private fun cardAt(x: Float, y: Float): Int {
        if (isReplay) return -1
        for (i in 0 until 4) {
            val r = RectF(cardRects[i])
            if (i == selected) r.offset(0f, -dp(12f))
            if (r.contains(x, y)) return i
        }
        return -1
    }

    private fun tryPlace(x: Float, y: Float) {
        if (selected < 0 || !inArena(x, y)) return
        val col = ((x - arenaL) / tile).toInt()
        val row = ((y - arenaT) / tile).toInt()
        if (Native.defCost(Native.handKind(selected)) > Native.elixir(0) - reserved()) {
            msg = "Не хватает эликсира"
            msgUntil = System.currentTimeMillis() + 1200
            return
        }
        val res = Native.place(Native.handKind(selected), col, 31 - row)
        if (res == 0) {
            selected = -1
        } else {
            msg = when (res) {
                3 -> "Не хватает эликсира"
                2 -> "Только на своей половине"
                4 -> "Этой карты нет в руке"
                5 -> "Матч ещё не начался"
                else -> "Сюда поставить нельзя"
            }
            msgUntil = System.currentTimeMillis() + 1200
        }
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        val x = e.x
        val y = e.y
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                pressing = true
                pressX = x
                pressY = y
            }
            MotionEvent.ACTION_MOVE -> {
                pressX = x
                pressY = y
            }
            MotionEvent.ACTION_CANCEL -> pressing = false
        }
        if (e.actionMasked == MotionEvent.ACTION_UP) {
            pressing = false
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
