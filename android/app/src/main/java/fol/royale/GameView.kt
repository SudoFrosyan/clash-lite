package fol.royale

import android.app.AlertDialog
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.graphics.Path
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
 * every card has its picture, there is no stand-in.
 *
 * Look: warm wood, stone and brass, every shape outlined in dark ink (see Ui.kt). What happens on the arena
 * (blows, shots, towers) is drawn by Battle.kt, the ground by Arena.kt.
 */
class GameView(ctx: Context) : View(ctx) {
    private val density = resources.displayMetrics.density
    private fun dp(v: Float) = v * density
    // the game font: android/app/src/main/assets/fonts/royale.ttf
    private val ink = Ink(density, android.graphics.Typeface.createFromAsset(context.assets, "fonts/royale.ttf"))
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
    private enum class Screen { MENU, VS, HOST_WAIT, CONNECT, REPLAYS, DECK, MIRROR, DRAFT, ONLINE, ONLINE_DRAFT, GAME }
    private var screen = Screen.MENU
    private var vsBot = true
    /** a match through the lobby server (Lobby.kt) */
    private var online = false
    private var pendingPeer: Lobby.Peer? = null
    private var onlineNick = ""
    private var serverEnd = -1
    private var serverEndAt = 0L
    private var isReplay = false
    private var againSent = false
    private var replaySaved = false
    private var lastIp = ""
    private var replayFiles: List<java.io.File> = emptyList()
    private class Btn(val r: RectF, val act: () -> Unit)

    // your own deck for matches against the bot (8 cards, kept between launches); fewer than 8 = a random deck
    // slot 0 = evolution place, 1 = hero place, 2 = universal (evolution or hero), 3..7 plain; -1 = empty
    private val deck = IntArray(8) { -1 }
    private var deckSel = -1
    private var deckScroll = 0f
    private var deckMaxScroll = 0f
    private val deckRegion = RectF()
    private var downX = 0f
    private var downY = 0f
    private var scrollFrom = 0f
    private var moved = false
    private var draft: Draft? = null
    private var draftAt = 0L
    private var bgBmp: Bitmap? = null
    private var deckLoaded = false
    private var startDecks: ByteArray? = null // both decks (team 0, team 1) at the start of a match, kept in its replay

    init {
        Lobby.onStart = {
            online = true
            vsBot = false
            isReplay = false
            serverEnd = -1
            pendingPeer = null
            newMatch()
        }
        Lobby.onEnd = { code ->
            val now = System.nanoTime() / 1_000_000L
            if (screen == Screen.GAME && online) {
                serverEnd = code
                serverEndAt = now + (if (code == 3) 0L else 3000L)
            } else if (screen == Screen.ONLINE_DRAFT) {
                msg = if (code == 3) "Соперник вышел" else "Драфт прерван"
                msgUntil = System.currentTimeMillis() + 2500
                screen = Screen.ONLINE
            }
        }
        Lobby.onLost = { onlineLost() }
    }

    // card ids by kind
    private val ids: List<String> = Cards.ids.toList()

    private fun playable(k: Int) = k in 0 until ids.size && Native.defCost(k) > 0
    private val dia = Path()
    private val diaPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private fun varOf(k: Int) = Cards.variant(k)
    private fun baseOf(k: Int) = Cards.base(k)
    /** the kind of place a card needs: 0 any, 1 evolution, 2 hero or champion (they share the hero places) */
    private fun slotVar(k: Int) = if (Cards.isChampion(k)) 2 else varOf(k)
    /** evolution may sit in places 0 and 2, hero or champion in 1 and 2, a plain card anywhere: so a deck has 2 evolutions
     *  and 1 hero / champion, or 1 evolution and 2 heroes / champions, never more than 3 of them and never 3 of one kind */
    private fun slotAllows(slot: Int, v: Int) = when (v) {
        0 -> true
        1 -> slot == 0 || slot == 2
        else -> slot == 1 || slot == 2
    }
    private fun deckCount() = deck.count { it >= 0 }

    private fun loadDeck() {
        deckLoaded = true
        val saved = context.getSharedPreferences("fol_royale", android.content.Context.MODE_PRIVATE).getString("deck", "") ?: ""
        deck.fill(-1)
        for ((i, id) in saved.split(",").withIndex()) {
            if (i >= 8) break
            val k = ids.indexOf(id)
            if (k >= 0 && playable(k) && slotAllows(i, slotVar(k)) && deck.none { it >= 0 && baseOf(it) == baseOf(k) }) deck[i] = k
        }
    }

    private fun saveDeck() {
        context.getSharedPreferences("fol_royale", android.content.Context.MODE_PRIVATE).edit()
            .putString("deck", deck.joinToString(",") { if (it < 0) "-" else ids[it] }).apply()
    }

    /** a new game against the bot: random decks from the core, then yours over your own */
    private fun resetBot() {
        Native.reset()
        if (!deckLoaded) loadDeck()
        if (deckCount() == 8) {
            val order = deck.toList().shuffled()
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

    private fun tokenFor(kind: Int): Bitmap {
        if (!tokenTried[kind]) {
            tokenTried[kind] = true
            tokens[kind] = makeToken((artFor(kind) as BitmapDrawable).bitmap)
        }
        return tokens[kind]!!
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

    private fun artFor(kind: Int): Drawable {
        if (!artTried[kind]) {
            artTried[kind] = true
            art[kind] = context.getDrawable(resources.getIdentifier("card_" + ids[kind], "drawable", context.packageName))
        }
        return art[kind]!!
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
        arenaT = max(0f, (panelTop - 32 * tile) / 2f)
        arenaBmp = arena.build(tile)
        // the lawn goes on over the whole screen: what the arena does not cover is grass too
        val bg = Bitmap.createBitmap(max(1, w), max(1, h), Bitmap.Config.ARGB_8888)
        val bc = Canvas(bg)
        val rnd = java.util.Random(3)
        val c0 = kotlin.math.ceil(arenaL / tile).toInt() + 1
        val r0 = kotlin.math.ceil(arenaT / tile).toInt() + 1
        val c1 = kotlin.math.ceil((w - arenaL) / tile).toInt() + 1
        val r1 = kotlin.math.ceil((h - arenaT) / tile).toInt() + 1
        for (r in -r0 until r1) for (col in -c0 until c1) ink.grassCell(bc, arenaL + col * tile, arenaT + r * tile, tile, col and 1, r and 1, rnd)
        bgBmp = bg
        battle.tile = tile
        battle.arenaL = arenaL
        battle.arenaT = arenaT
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
        if (!vsBot && !isReplay) {
            if (online) Lobby.pump() else Net.pump()
            if (startDecks == null && Native.netState() == 1 && Native.outcome() == 0) captureDecks()
        }
        acc = min(acc + (now - last), 5 * tickNs)
        last = now
        val over = Native.outcome() != 0
        while (acc >= tickNs) {
            Native.step()
            acc -= tickNs
        }
        val alpha = if (over || Native.outcome() != 0) 1f else acc.toFloat() / tickNs
        bgBmp?.let { c.drawBitmap(it, 0f, 0f, null) } ?: c.drawColor(Pal.WOOD_D)
        drawArena(c, alpha)
        drawPanel(c)
        drawTime(c)
        if (isReplay) drawReplayDecks(c) else drawHand(c)
        drawElixir(c, dtMs)
        drawAbility(c)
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
        val col = if (ot || urgent) 0xFFFFFFFF.toInt() else Pal.PARCH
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
            ink.rrect(c, rect, tile * 0.3f, if (fits) 0x44FFFFFF else 0x66B85D52)
            ink.outline(c, rect, tile * 0.3f, dp(2f), if (fits) 0xCCFFFFFF.toInt() else 0xFFE3A89E.toInt())
            val cx = rect.centerX()
            val cy = rect.centerY()
            val rad = previewRad(fw, fh)
            val token = tokenFor(kind)
            ink.disc(c, cx, cy, rad, Pal.alpha(Pal.ALLY, 0.55f))
            tokenPaint.alpha = 170
            rect.set(cx - rad * 0.88f, cy - rad * 0.88f, cx + rad * 0.88f, cy + rad * 0.88f)
            c.drawBitmap(token, null, rect, tokenPaint)
            tokenPaint.alpha = 255
        }
    }

    // cards you have placed that have not landed yet: see-through token with a progress ring, only you see it
    private fun drawPending(c: Canvas) {
        for (i in 0 until Native.pendingCount()) {
            val kind = Native.pending(i, 2)
            val x = battleX(Native.pending(i, 0))
            val y = battleY(Native.pending(i, 1))
            val rad = previewRad(Native.defFootprint(kind, 0), Native.defFootprint(kind, 1))
            val total = max(1, Native.pending(i, 4))
            val done = (1f - Native.pending(i, 3).toFloat() / total).coerceIn(0f, 1f)
            ink.disc(c, x, y, rad, Pal.alpha(Pal.ALLY, 0.35f))
            val token = tokenFor(kind)
            tokenPaint.alpha = 100
            rect.set(x - rad * 0.88f, y - rad * 0.88f, x + rad * 0.88f, y + rad * 0.88f)
            c.drawBitmap(token, null, rect, tokenPaint)
            tokenPaint.alpha = 255
            rect.set(x - rad, y - rad, x + rad, y + rad)
            ink.line.strokeWidth = dp(4.5f)
            ink.line.color = Pal.INK
            c.drawArc(rect, -90f, 360f * done, false, ink.line)
            ink.line.strokeWidth = dp(2.5f)
            ink.line.color = Pal.BRASS_L
            c.drawArc(rect, -90f, 360f * done, false, ink.line)
        }
    }

    /** the radius a unit is drawn with in the hand's preview and while it is on its way: a unit of one cell is a bit
     *  bigger than its cell (as on the arena), a bigger one is its footprint */
    private fun previewRad(fw: Int, fh: Int): Float {
        val m = max(fw, fh)
        return if (m <= 1) tile * 0.6f else tile * 0.5f * m
    }

    private fun battleX(v: Int) = arenaL + v / 1600f * tile
    private fun battleY(v: Int) = arenaT + (32f - v / 1600f) * tile

    // ------------------------------------------------------------------ panel with the cards

    private fun drawPanel(c: Canvas) {
        // the hand lies on the lawn itself: only a soft dark band under the cards, no panel
        ink.fill.shader = null
        ink.fill.color = 0x55000000
        c.drawRect(0f, panelTop, width.toFloat(), height.toFloat(), ink.fill)
    }

    // ------------------------------------------------------------------ cards

    private fun drawHand(c: Canvas) {
        ink.label(c, "ДАЛЕЕ", nextRect.centerX(), nextRect.top - dp(9f), dp(10f), Pal.MUTED, 0)
        val elixir = max(0, Native.elixir(0) - reserved())
        drawCard(c, nextRect, Native.handKind(4), 4, true, false, true)
        for (i in 0 until 4) {
            val kind = Native.handKind(i)
            rect.set(cardRects[i])
            if (i == selected) rect.offset(0f, -dp(12f))
            drawCard(c, rect, kind, i, false, i == selected, Native.defCost(kind) <= elixir)
        }
    }

    // ------------------------------------------------------------------ ability buttons (champions, heroes)

    private fun abilityName(kind: Int): String = when (Cards.ids.getOrNull(kind)) {
        "archer_queen" -> "Плащ"
        "skeleton_king" -> "Души"
        "golden_knight" -> "Рывок"
        "monk" -> "Защита"
        "mighty_miner" -> "Побег"
        "boss_bandit" -> "Отход"
        "little_prince" -> "Спасение"
        "goblinstein" -> "Молния"
        "goblins_hero" -> "Знамя"
        else -> "Умение"
    }

    /** the round buttons in the lower left corner of the arena, side by side (a champion, a hero: at most two); each is
     *  shown while its troop is alive on the arena */
    private fun drawAbility(c: Canvas) {
        if (isReplay || Native.netMode() == 3 || Native.outcome() != 0) return
        for (n in 0 until 2) {
            val kind = Native.abilityKind(n)
            if (kind < 0) return
            drawAbilityButton(c, kind, n)
        }
    }

    private fun drawAbilityButton(c: Canvas, kind: Int, n: Int) {
        val r = tile * 1.25f
        val cx = arenaL + r + tile * 0.25f + n * (2 * r + tile * 0.3f)
        val cy = arenaT + 32 * tile - r - tile * 0.25f
        val ready = Native.abilityInfo(kind, 6) == 1
        val cost = Native.abilityInfo(kind, 0)
        val cd = Native.abilityInfo(kind, 1)
        val total = max(1, Native.abilityInfo(kind, 2))
        val wait = Native.abilityInfo(kind, 3)
        val active = Native.abilityInfo(kind, 4)
        val spent = Native.abilityInfo(kind, 7) == 1
        val box = RectF(cx - r, cy - r, cx + r, cy + r)
        val pressed = pressing && box.contains(pressX, pressY)
        val pulse = if (ready) 1f + 0.04f * sin(nowMs * 0.008f) else 1f
        val rr = r * pulse * (if (pressed) 0.94f else 1f)
        ink.disc(c, cx, cy, rr, Pal.INK)
        ink.disc(c, cx, cy, rr - dp(3f), if (ready) Pal.BRASS else if (active > 0) Pal.ALLY else Pal.WOOD_L)
        // the ring: cooldown filling up, or the 20 ticks of a press that is on its way
        val sweep = when {
            wait > 0 -> 360f * (20 - wait).coerceIn(0, 20) / 20f
            cd > 0 -> 360f * (total - cd) / total
            else -> 360f
        }
        ink.line.strokeWidth = dp(4f)
        ink.line.color = if (wait > 0) Pal.ALLY_L else Pal.BRASS_L
        val arc = RectF(cx - rr + dp(7f), cy - rr + dp(7f), cx + rr - dp(7f), cy + rr - dp(7f))
        if (!spent && (!ready || sweep < 360f)) c.drawArc(arc, -90f, sweep, false, ink.line)
        ink.label(c, abilityName(kind), cx, cy - rr * 0.1f, rr * 0.42f, if (ready) Pal.INK else Pal.PARCH, 0)
        // elixir price (drop) below the name, souls of the skeleton king next to it; a spent ability shows a dash
        val souls = Native.abilityInfo(kind, 5)
        val sub = when {
            spent -> "-"
            Cards.ids[kind] == "skeleton_king" -> "$souls  /  $cost"
            else -> "$cost"
        }
        ink.label(c, sub, cx, cy + rr * 0.42f, rr * 0.34f, if (ready) Pal.INK else Pal.MUTED, 0)
        buttons.add(Btn(RectF(box)) { pressAbility(kind) })
    }

    private fun pressAbility(kind: Int) {
        if (Native.abilityPress(kind) == 1) return
        msg = when {
            Native.abilityInfo(kind, 7) == 1 -> "Способность уже использована"
            Native.abilityInfo(kind, 3) > 0 -> "Способность уже в пути"
            Native.abilityInfo(kind, 1) > 0 || Native.abilityInfo(kind, 4) > 0 -> "Способность ещё не готова"
            Native.elixir(0) < Native.abilityInfo(kind, 0) -> "Не хватает эликсира"
            else -> "Сейчас нельзя"
        }
        msgUntil = System.currentTimeMillis() + 1200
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
        val iw = max(1, d.intrinsicWidth).toFloat()
        val ih = max(1, d.intrinsicHeight).toFloat()
        val k = min(r.width() / iw, r.height() / ih)
        val w = iw * k
        val h = ih * k
        val l = r.centerX() - w / 2f
        val t = r.centerY() - h / 2f
        d.setBounds(l.toInt(), t.toInt(), (l + w).toInt(), (t + h).toInt())
        d.draw(c)
        val br = r.width() * 0.2f
        val dx = r.left + br * 1.0f
        val dy = r.top + br * 1.6f
        ink.drop(c, dx, dy, br, Pal.ELIXIR_L, Pal.ELIXIR, Pal.ELIXIR_D)
        ink.label(c, Native.defCost(kind).toString(), dx, dy + br * 0.1f, br * 1.2f, 0xFFFFFFFF.toInt())
        ink.outline(c, r, rad, dp(1.6f))
        variantMark(c, r, kind, rad)
    }

    private val tagRect = RectF()
    private val evoCol = 0xFFA47BD0.toInt()
    private val heroCol = 0xFFE3B94F.toInt()

    /** an evolution has a violet frame and a corner tag, a hero a golden one */
    private fun variantMark(c: Canvas, r: RectF, kind: Int, rad: Float) {
        val v = varOf(kind)
        if (v == 0) return
        val col = if (v == 1) evoCol else heroCol
        ink.outline(c, r, rad, dp(2.4f), col)
        val tw = r.width() * 0.34f
        val th = r.width() * 0.2f
        tagRect.set(r.right - tw - dp(2f), r.bottom - th - dp(2f), r.right - dp(2f), r.bottom - dp(2f))
        ink.rrect(c, tagRect, th * 0.3f, col)
        ink.label(c, if (v == 1) "ЭВО" else "ГЕРОЙ", tagRect.centerX(), tagRect.centerY(), th * 0.62f, Pal.INK)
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
        // an evolution card shows its plain card until its cycle is complete
        val left = if (varOf(kind) == 1) Native.evoLeft(kind, Native.netTeam()) else 0
        val d = artFor(if (left > 1) baseOf(kind) else kind)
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
        if (!affordable) ink.rrect(c, r, rad, 0x66120C07)
        // elixir cost in a drop
        val br = r.width() * if (small) 0.19f else 0.16f
        val dx = r.left + br * 1.05f
        val dy = r.top + br * 1.75f
        ink.drop(c, dx, dy, br, if (affordable) Pal.ELIXIR_L else 0xFFB9A8B3.toInt(), Pal.ELIXIR, if (affordable) Pal.ELIXIR_D else 0xFF6B5A66.toInt())
        ink.label(c, Native.defCost(kind).toString(), dx, dy + br * 0.1f, br * 1.2f, 0xFFFFFFFF.toInt())
        if (picked) {
            ink.outline(c, r, rad, dp(3f), Pal.BRASS)
        } else {
            ink.outline(c, r, rad, dp(1.2f), Pal.LINE)
        }
        if (left > 1) cycleMark(c, r, kind, left) else variantMark(c, r, kind, rad)
        c.restore()
    }

    /** diamonds along the bottom of an evolution card: filled = plays already made */
    private fun cycleMark(c: Canvas, r: RectF, kind: Int, left: Int) {
        val total = max(1, left - 1 + Native.evoDone(kind, Native.netTeam()))
        val sz = r.width() * 0.09f
        val gap = sz * 0.5f
        val w = total * sz * 2f + (total - 1) * gap
        var x = r.centerX() - w / 2f + sz
        val y = r.bottom - sz * 1.6f
        val done = total - (left - 1)
        for (i in 0 until total) {
            dia.reset()
            dia.moveTo(x, y - sz); dia.lineTo(x + sz, y); dia.lineTo(x, y + sz); dia.lineTo(x - sz, y); dia.close()
            diaPaint.style = Paint.Style.FILL
            diaPaint.color = if (i < done) evoCol else 0x99120C07.toInt()
            c.drawPath(dia, diaPaint)
            diaPaint.style = Paint.Style.STROKE
            diaPaint.strokeWidth = dp(1.2f)
            diaPaint.color = evoCol
            c.drawPath(dia, diaPaint)
            x += sz * 2f + gap
        }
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
        ink.pillBar(c, bar, elixShown / 10f, Pal.ELIXIR_L, Pal.ELIXIR_D, 0xFF1C2320.toInt(), dp(2.5f))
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
            startDecks = null
            selected = -1
            overAt = 0L
        }
        val waitingHost = !vsBot && !isReplay && !online && Native.netState() == 0
        if (online && serverEnd >= 0 && o == 0 && nowMs >= serverEndAt) {
            msg = if (serverEnd == 3) "Соперник вышел" else "Матч закрыт сервером"
            msgUntil = System.currentTimeMillis() + 2500
            toLobby()
            return
        }
        val w = width.toFloat()
        val h = height.toFloat()
        if (waitingHost || o != 0) {
            ink.fill.shader = null
            ink.fill.color = 0xB0140D08.toInt()
            c.drawRect(0f, 0f, w, h, ink.fill)
        }
        if (waitingHost) {
            infoPlate(c, (if (Native.netMode() == 1) "Начинаем" else "Ждём хоста") + dots(), null)
            btn(c, "Отмена", colBtn(0, 1, 0.52f), 3) { toMenu() }
        } else if (o != 0) {
            if (!replaySaved && !isReplay) saveReplay()
            replaySaved = true
            if (overAt == 0L) overAt = nowMs
            drawResult(c, o)
            if (againSent && !vsBot) {
                infoPlate(c, "Ждём ответа" + dots(), null)
                btn(c, "Отмена", colBtn(0, 1, 0.56f), 3) { toMenu() }
            } else if (online) {
                btn(c, "В лобби", colBtn(0, 1, 0.52f), 2) { toLobby() }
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
        if (!isReplay && !vsBot && Native.netDesync() == 1) ink.label(c, "РАССИНХРОН", w / 2f, arenaT + dp(64f), dp(13f), 0xFFE3A89E.toInt())
    }

    private fun dots(): String = ".".repeat(1 + ((nowMs / 400L) % 3L).toInt())

    /** the result: one word in its colour, a short rule under it, no banner */
    private fun drawResult(c: Canvas, o: Int) {
        val w = width / 2f
        val t = ((nowMs - overAt) / 420f).coerceIn(0f, 1f)
        val k = 0.6f + 0.4f * backOut(t)
        val cy = height * 0.26f
        val word: String
        val col: Int
        when (o) {
            1 -> { word = "ПОБЕДА"; col = Pal.BRASS_L }
            2 -> { word = "ПОРАЖЕНИЕ"; col = Pal.FOE_L }
            else -> { word = "НИЧЬЯ"; col = Pal.PARCH }
        }
        c.save()
        c.scale(k, k, w, cy)
        ink.label(c, word, w, cy, dp(34f), col, 0)
        ink.fill.shader = null
        ink.fill.color = col
        c.drawRect(w - dp(60f), cy + dp(28f), w + dp(60f), cy + dp(30f), ink.fill)
        c.restore()
    }

    // ------------------------------------------------------------------ menus

    /** button number i of n in a column in the lower middle of the screen */
    private fun colBtn(i: Int, n: Int, top: Float = 0.46f): RectF {
        val bw = width * 0.7f
        val bh = dp(56f)
        val x = (width - bw) / 2f
        val y = height * top + i * (bh + dp(12f))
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

    /** style: 0 gold (the main action), 1 green, 2 neutral surface, 3 red, 4 blue */
    private fun btn(c: Canvas, text: String, r: RectF, style: Int, size: Float = dp(21f), act: () -> Unit) {
        val pressed = pressing && r.contains(pressX, pressY)
        val face: Int
        val light: Int
        val edge: Int
        val txt: Int
        when (style) {
            0 -> { face = Pal.BRASS; light = Pal.BRASS_L; edge = Pal.BRASS_D; txt = Pal.INK }
            1 -> { face = Pal.GREEN; light = Pal.GREEN_L; edge = Pal.GREEN_D; txt = 0xFFFFFFFF.toInt() }
            3 -> { face = Pal.FOE; light = Pal.FOE_L; edge = Pal.FOE_D; txt = 0xFFFFFFFF.toInt() }
            4 -> { face = Pal.ALLY; light = Pal.ALLY_L; edge = Pal.ALLY_D; txt = 0xFFFFFFFF.toInt() }
            else -> { face = Pal.WOOD_L; light = Pal.shift(Pal.WOOD_L, 6); edge = Pal.LINE; txt = Pal.PARCH }
        }
        val f = ink.button(c, r, face, light, edge, pressed)
        ink.label(c, text, f.centerX(), f.centerY(), min(size, f.height() * 0.42f), txt, 0)
        buttons.add(Btn(RectF(r), act))
    }

    private fun backBtn(c: Canvas, to: Screen) {
        btn(c, "<", RectF(dp(10f), dp(10f), dp(66f), dp(62f)), 2, dp(22f)) {
            Net.close()
            screen = to
        }
    }

    /** title of a screen: light text with a short gold rule under it */
    private fun header(c: Canvas, text: String, cy: Float) {
        ink.label(c, text, width / 2f, cy, dp(22f), Pal.PARCH, 0)
        ink.fill.shader = null
        ink.fill.color = Pal.BRASS
        c.drawRect(width / 2f - dp(20f), cy + dp(22f), width / 2f + dp(20f), cy + dp(24f), ink.fill)
    }

    private fun infoPlate(c: Canvas, text: String, sub: String?) {
        rect.set(width * 0.1f, height * 0.26f, width * 0.9f, height * 0.26f + dp(if (sub == null) 70f else 100f))
        ink.plate(c, rect, dp(14f))
        ink.label(c, text, rect.centerX(), rect.top + dp(35f), dp(20f), Pal.PARCH, 0)
        if (sub != null) ink.label(c, sub, rect.centerX(), rect.top + dp(72f), dp(14f), Pal.MUTED, 0)
    }

    /** the background of every screen outside a match: plain dark, nothing to look at */
    private fun backdrop(c: Canvas) {
        c.drawColor(Pal.WOOD_D)
    }

    private fun drawMenus(c: Canvas) {
        val w = width / 2f
        backdrop(c)
        when (screen) {
            Screen.MENU -> {
                // no logo plate, no stacked candy buttons: a title at the left and a plain list
                val ts = min(dp(38f), width * 0.11f)
                val left = dp(24f)
                ink.label(c, "FOL", left, height * 0.15f, ts, Pal.BRASS_L, 0, Paint.Align.LEFT)
                ink.label(c, "ROYALE", left, height * 0.15f + ts * 1.05f, ts, Pal.PARCH, 0, Paint.Align.LEFT)
                var row = 0
                menuRow(c, row++, "Бой", "против бота, ваша колода") { resetBot(); vsBot = true; isReplay = false; newMatch() }
                menuRow(c, row++, "Дружеский бой", "напрямую по Wi-Fi, ваша колода") { screen = Screen.VS }
                menuRow(c, row++, "Онлайн", "сервер: игроки, бой и зеркальный бой") { openOnline() }
                menuRow(c, row++, "Зеркальный бой", "против бота, одна колода на двоих") { screen = Screen.MIRROR }
                menuRow(c, row++, "Колода", "эволюции, герои, 8 карт") {
                    if (!deckLoaded) loadDeck()
                    screen = Screen.DECK
                }
                menuRow(c, row++, "Реплеи", "записи боёв") {
                    replayFiles = replayDir.listFiles()?.sortedByDescending { it.name }?.take(8) ?: emptyList()
                    screen = Screen.REPLAYS
                }
                if (System.currentTimeMillis() < msgUntil) toast(c, msg)
            }
            Screen.MIRROR -> {
                backBtn(c, Screen.MENU)
                header(c, "Зеркальный бой", dp(92f))
                ink.label(c, "Одна колода на двоих, одно и то же перемешивание.", w, dp(140f), dp(13f), Pal.MUTED)
                ink.label(c, "Вы набираете 4 карты, соперник 4: каждый раунд две карты на выбор.", w, dp(160f), dp(13f), Pal.MUTED)
                menuRow(c, 0, "Обычный", "8 карт, без эволюций и героев", 0.3f) { startDraft(false) }
                menuRow(c, 1, "С эволюцией и героем", "три места: эво, герой, универсальное", 0.3f) { startDraft(true) }
            }
            Screen.DRAFT -> drawDraft(c)
            Screen.ONLINE -> drawOnline(c)
            Screen.ONLINE_DRAFT -> drawOnlineDraft(c)
            Screen.VS -> {
                backBtn(c, Screen.MENU)
                header(c, "Дружеский бой", height * 0.22f)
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
                    ink.label(c, replayTitle(f), r.left + dp(18f), r.centerY(), dp(16f), Pal.PARCH, 0, Paint.Align.LEFT)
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
        val gap = dp(6f)
        val side = dp(12f)
        // never more than 4 cards across
        val cw = (w - side * 2 - gap * 3) / 4f
        val ch = cw * 1.25f
        // the 8 places: 4 + 4, the first three are the special ones
        val sw = cw * 0.8f
        val sh = sw * 1.25f
        val slotTop = dp(124f)
        val captions = arrayOf("ЭВО", "ГЕРОЙ / ЧЕМП", "ЛЮБОЙ")
        for (i in 0 until 8) {
            val col = i % 4
            val row = i / 4
            val l = side + col * (cw + gap) + (cw - sw) / 2f
            val t = slotTop + row * (sh + dp(18f))
            val r = RectF(l, t, l + sw, t + sh)
            val k = deck[i]
            if (k >= 0) {
                drawMini(c, r, k)
            } else {
                ink.rrect(c, r, dp(5f), 0x44000000)
                val tint = when (i) { 0 -> evoCol; 1 -> heroCol; 2 -> Pal.BRASS; else -> 0x66FFFFFF }
                ink.outline(c, r, dp(5f), dp(1.5f), tint)
            }
            if (i == deckSel) ink.outline(c, r, dp(5f), dp(3f), 0xFFFFFFFF.toInt())
            if (i < 3) ink.label(c, captions[i], r.centerX(), r.bottom + dp(9f), dp(9.5f), if (i == 0) evoCol else if (i == 1) heroCol else Pal.BRASS_L)
            buttons.add(Btn(RectF(r)) { deckSel = if (deckSel == i) -1 else i })
        }
        var y = slotTop + 2 * (sh + dp(18f)) + dp(2f)
        var sum = 0
        for (k in deck) if (k >= 0) sum += Native.defCost(k)
        val n = deckCount()
        val avg = if (n == 0) "-" else String.format(java.util.Locale.US, "%.1f", sum / n.toFloat())
        ink.label(c, if (n == 8) "Колода готова, эликсир в среднем $avg" else "$n/8, без полной колоды будет случайная", w / 2f, y + dp(8f), dp(12f), if (n == 8) Pal.BRASS_L else Pal.PARCH)
        y += dp(24f)
        // the form of the chosen card: plain / evolution / hero
        val sel = deckSel
        if (sel >= 0 && deck[sel] >= 0) {
            val b = baseOf(deck[sel])
            val cur = varOf(deck[sel])
            val opts = ArrayList<Pair<String, Int>>()
            opts.add("Обычная" to 0)
            if (Cards.form(b, 1) >= 0 && slotAllows(sel, 1)) opts.add("ЭВО" to 1)
            if (Cards.form(b, 2) >= 0 && slotAllows(sel, 2)) opts.add("ГЕРОЙ" to 2)
            val bw = (w - side * 2 - gap * 3) / 4f
            for ((j, o) in opts.withIndex()) {
                val r = RectF(side + j * (bw + gap), y, side + j * (bw + gap) + bw, y + dp(42f))
                btn(c, o.first, r, if (o.second == cur) 0 else 2, dp(14f)) {
                    val nk = if (o.second == 0) b else Cards.form(b, o.second)
                    if (nk >= 0) { deck[sel] = nk; saveDeck() }
                }
            }
            val rr = RectF(side + 3 * (bw + gap), y, side + 3 * (bw + gap) + bw, y + dp(42f))
            btn(c, "Убрать", rr, 3, dp(14f)) { deck[sel] = -1; deckSel = -1; saveDeck() }
        } else {
            ink.label(c, if (sel >= 0) "Выберите карту ниже" else "Нажмите место, чтобы выбрать форму карты", w / 2f, y + dp(20f), dp(12f), Pal.MUTED)
        }
        y += dp(52f)
        // every card, 4 in a row, scrolls
        val bottom = height - dp(76f)
        deckRegion.set(0f, y, w, bottom)
        val cards = ArrayList<Int>()
        for (k in 0 until ids.size) if (playable(k) && varOf(k) == 0) cards.add(k)
        val rows = (cards.size + 3) / 4
        val content = rows * (ch + gap)
        deckMaxScroll = max(0f, content - (bottom - y))
        deckScroll = deckScroll.coerceIn(0f, deckMaxScroll)
        c.save()
        c.clipRect(deckRegion)
        for ((idx, k) in cards.withIndex()) {
            val col = idx % 4
            val row = idx / 4
            val t = y + row * (ch + gap) - deckScroll
            if (t > bottom || t + ch < y) continue
            val r = RectF(side + col * (cw + gap), t, side + col * (cw + gap) + cw, t + ch)
            drawMini(c, r, k)
            // little tags: this card has an evolution / a hero, or is a champion
            if (Cards.isChampion(k)) {
                val tr = RectF(r.right - dp(20f), r.top + dp(4f), r.right - dp(4f), r.top + dp(20f))
                ink.rrect(c, tr, dp(4f), heroCol)
                ink.label(c, "Ч", tr.centerX(), tr.centerY(), dp(11f), Pal.INK)
            }
            var tx = r.right - dp(4f)
            for (v in 2 downTo 1) {
                if (Cards.form(k, v) < 0) continue
                val tr = RectF(tx - dp(16f), r.top + dp(4f), tx, r.top + dp(20f))
                ink.rrect(c, tr, dp(4f), if (v == 1) evoCol else heroCol)
                ink.label(c, if (v == 1) "Э" else "Г", tr.centerX(), tr.centerY(), dp(11f), Pal.INK)
                tx -= dp(19f)
            }
            if (deck.any { it >= 0 && baseOf(it) == k }) {
                ink.rrect(c, r, dp(5f), 0x99120C07.toInt())
                ink.outline(c, r, dp(5f), dp(2.5f), Pal.BRASS)
            }
            val hit = RectF(r)
            if (hit.intersect(deckRegion)) buttons.add(Btn(hit) { toggleCard(k) })
        }
        c.restore()
        btn(c, "Очистить", RectF(w * 0.28f, height - dp(66f), w * 0.72f, height - dp(14f)), 3, dp(17f)) {
            deck.fill(-1)
            deckSel = -1
            saveDeck()
        }
        if (System.currentTimeMillis() < msgUntil) toast(c, msg)
    }

    /** a tap on a card of the list: in / out of the deck (into the chosen empty place, else the first plain one) */
    private fun toggleCard(k: Int) {
        val have = deck.indexOfFirst { it >= 0 && baseOf(it) == k }
        if (have >= 0) {
            deck[have] = -1
            if (deckSel == have) deckSel = -1
            saveDeck()
            return
        }
        val champ = Cards.isChampion(k)
        var target = -1
        if (deckSel >= 0 && deck[deckSel] < 0 && slotAllows(deckSel, slotVar(k))) target = deckSel
        if (target < 0) {
            // a champion only goes into the hero places (1, 2); a plain card first into the plain ones
            target = if (champ) (1..2).firstOrNull { deck[it] < 0 } ?: -1
                else (3..7).firstOrNull { deck[it] < 0 } ?: (0..2).firstOrNull { deck[it] < 0 } ?: -1
        }
        if (target < 0) {
            msg = if (champ) "Места героя и чемпиона заняты" else "В колоде уже 8 карт"
            msgUntil = System.currentTimeMillis() + 1200
            return
        }
        deck[target] = k
        deckSel = target
        saveDeck()
    }

    // ------------------------------------------------------------------ mirror draft (against the bot)

    private fun startDraft(special: Boolean) {
        val normal = ArrayList<Int>()
        val evo = ArrayList<Int>()
        val hero = ArrayList<Int>()
        for (k in 0 until ids.size) {
            if (!playable(k) || varOf(k) != 0 || Cards.isChampion(k)) continue
            normal.add(k)
            if (Cards.form(k, 1) >= 0) evo.add(Cards.form(k, 1))
            if (Cards.form(k, 2) >= 0) hero.add(Cards.form(k, 2))
        }
        draft = Draft(special, java.util.Random(java.security.SecureRandom().nextLong()), normal, evo, hero) { baseOf(it) }
        draftAt = System.currentTimeMillis()
        screen = Screen.DRAFT
    }

    private fun finishDraft(d: Draft) {
        // one deck, one shuffle: both sides get the very same order, so the same hand and the same rotation
        val order = d.deck.toList().shuffled(java.util.Random(java.security.SecureRandom().nextLong()))
        Native.reset()
        for (i in 0 until 8) {
            Native.setDeck(0, i, order[i])
            Native.setDeck(1, i, order[i])
        }
        draft = null
        vsBot = true
        isReplay = false
        newMatch()
    }

    private fun drawDraft(c: Canvas) {
        val d = draft ?: run { screen = Screen.MENU; return }
        backBtn(c, Screen.MIRROR)
        if (d.done) {
            finishDraft(d)
            return
        }
        val mine = d.picker() == 0
        drawDraftBoard(
            c, "Зеркальный бой  ${d.round + 1}/8",
            if (mine) "${d.title()}: выберите карту" else "Выбирает соперник" + dots(),
            mine, d.offered, d.deck
        ) { d.pick(it); draftAt = System.currentTimeMillis() }
        if (!mine && System.currentTimeMillis() - draftAt > 900) {
            d.botPick()
            draftAt = System.currentTimeMillis()
        }
        postInvalidateOnAnimation()
    }

    /** the two cards on offer and the shared deck so far; the same board for the draft against the bot and the online one */
    private fun drawDraftBoard(c: Canvas, head: String, line: String, mine: Boolean, offered: IntArray, deck: IntArray, pick: (Int) -> Unit) {
        val w = width.toFloat()
        header(c, head, dp(92f))
        ink.label(c, line, w / 2f, dp(136f), dp(15f), if (mine) Pal.PARCH else Pal.MUTED)
        val gap = dp(14f)
        val cw = min((w - dp(24f) - gap) / 2f, dp(150f))
        val ch = cw * 1.25f
        val top = dp(168f)
        for (i in 0 until 2) {
            val k = offered[i]
            if (k < 0) continue
            val l = w / 2f + (if (i == 0) -cw - gap / 2f else gap / 2f)
            val r = RectF(l, top, l + cw, top + ch)
            drawMini(c, r, k)
            ink.label(c, Cards.title(k).replace(" Evolution", "").replace(" Hero", ""), r.centerX(), r.bottom + dp(14f), dp(13f), Pal.PARCH)
            if (mine) buttons.add(Btn(RectF(r)) { pick(i) })
        }
        // the shared deck so far
        ink.label(c, "Общая колода", w / 2f, top + ch + dp(48f), dp(13f), Pal.MUTED)
        val g2 = dp(6f)
        val mw = (w - dp(24f) - g2 * 3) / 4f * 0.8f
        val mh = mw * 1.25f
        for (i in 0 until 8) {
            val col = i % 4
            val row = i / 4
            val l = dp(12f) + col * ((w - dp(24f)) / 4f) + ((w - dp(24f)) / 4f - mw) / 2f
            val t = top + ch + dp(62f) + row * (mh + g2)
            val r = RectF(l, t, l + mw, t + mh)
            if (deck[i] >= 0) {
                drawMini(c, r, deck[i])
            } else {
                ink.rrect(c, r, dp(5f), 0x44000000)
                ink.outline(c, r, dp(5f), dp(1.5f), 0x66FFFFFF)
            }
        }
    }

    // ------------------------------------------------------------------ online (lobby server, see Lobby.kt)

    private fun openOnline() {
        val prefs = context.getSharedPreferences("fol_royale", Context.MODE_PRIVATE)
        val lay = android.widget.LinearLayout(context)
        lay.orientation = android.widget.LinearLayout.VERTICAL
        val pad = dp(20f).toInt()
        lay.setPadding(pad, pad / 2, pad, 0)
        val addr = android.widget.EditText(context)
        addr.hint = "адрес сервера, например 192.168.0.10"
        addr.setText(prefs.getString("server", "") ?: "")
        addr.setSingleLine()
        val nick = android.widget.EditText(context)
        nick.hint = "ваш ник"
        nick.setText(prefs.getString("nick", "") ?: "")
        nick.setSingleLine()
        lay.addView(addr)
        lay.addView(nick)
        AlertDialog.Builder(context)
            .setTitle("Онлайн")
            .setView(lay)
            .setPositiveButton("OK") { _, _ ->
                val a = addr.text.toString().trim()
                val n = nick.text.toString().trim()
                prefs.edit().putString("server", a).putString("nick", n).apply()
                if (a.isNotEmpty()) connectOnline(a, n)
            }
            .setNegativeButton("Отмена", null)
            .show()
    }

    private fun connectOnline(addr: String, nick: String) {
        if (!deckLoaded) loadDeck()
        Lobby.myDeck = if (deckCount() == 8) deck.copyOf() else null
        var host = addr
        var port = Lobby.PORT
        val i = addr.lastIndexOf(':')
        if (i > 0 && addr.indexOf(':') == i) {
            val p = addr.substring(i + 1).toIntOrNull()
            if (p != null && p in 1..65535) {
                host = addr.substring(0, i)
                port = p
            }
        }
        onlineNick = if (nick.isEmpty()) "Игрок" else nick
        pendingPeer = null
        deckScroll = 0f
        online = true
        screen = Screen.ONLINE
        Lobby.connect(host, port, onlineNick, this, {}, {
            online = false
            msg = "Сервер недоступен"
            msgUntil = System.currentTimeMillis() + 3000
            screen = Screen.MENU
        })
    }

    private fun leaveOnline() {
        Lobby.leave()
        Lobby.close()
        online = false
        pendingPeer = null
        screen = Screen.MENU
    }

    private fun onlineLost() {
        online = false
        pendingPeer = null
        battle.clear()
        msg = "Связь с сервером потеряна"
        msgUntil = System.currentTimeMillis() + 3000
        screen = Screen.MENU
    }

    private fun toLobby() {
        battle.clear()
        online = true
        pendingPeer = null
        deckScroll = 0f
        screen = Screen.ONLINE
    }

    private fun drawOnline(c: Canvas) {
        // the lobby may have started a draft for us
        if (Lobby.st == Lobby.St.DRAFT) {
            screen = Screen.ONLINE_DRAFT
            return
        }
        btn(c, "<", RectF(dp(10f), dp(10f), dp(66f), dp(62f)), 2, dp(22f)) {
            if (pendingPeer != null) pendingPeer = null else leaveOnline()
        }
        when (Lobby.st) {
            Lobby.St.CONNECTING, Lobby.St.OFF -> {
                infoPlate(c, "Подключение" + dots(), null)
                btn(c, "Отмена", colBtn(0, 1, 0.5f), 3) { leaveOnline() }
            }
            Lobby.St.ASKING -> {
                infoPlate(c, "Ждём ответа" + dots(), null)
                btn(c, "Отмена", colBtn(0, 1, 0.5f), 3) { Lobby.cancel() }
            }
            else -> drawPeers(c)
        }
        Lobby.ask?.let { drawAsk(c, it) }
        val inf = Lobby.takeInfo()
        if (inf.isNotEmpty()) {
            msg = inf
            msgUntil = System.currentTimeMillis() + 1800
        }
        if (System.currentTimeMillis() < msgUntil) toast(c, msg)
    }

    private fun drawPeers(c: Canvas) {
        val w = width.toFloat()
        header(c, "Онлайн", dp(92f))
        ink.label(c, "Вы: $onlineNick   ·   в сети: ${Lobby.peers.size + 1}", w / 2f, dp(128f), dp(13f), Pal.MUTED)
        val peer = pendingPeer
        if (peer != null) {
            ink.label(c, "Бой с ${peer.nick}", w / 2f, dp(160f), dp(18f), Pal.PARCH)
            menuRow(c, 0, "Дружеский бой", "каждый со своей колодой", 0.3f) { Lobby.challenge(peer.id, 0); pendingPeer = null }
            menuRow(c, 1, "Зеркальный бой", "одна колода на двоих, карты по очереди", 0.3f) { Lobby.challenge(peer.id, 1); pendingPeer = null }
            menuRow(c, 2, "Зеркальный, эво и герой", "три особых места в колоде", 0.3f) { Lobby.challenge(peer.id, 2); pendingPeer = null }
            return
        }
        val top = dp(148f)
        val bottom = height - dp(76f)
        deckRegion.set(0f, top, w, bottom)
        if (Lobby.peers.isEmpty()) {
            ink.label(c, "Пока никого нет", w / 2f, height * 0.4f, dp(18f), Pal.PARCH)
            ink.label(c, "Когда кто-то зайдёт, он появится здесь", w / 2f, height * 0.4f + dp(26f), dp(12f), Pal.MUTED)
        }
        val rh = dp(58f)
        deckMaxScroll = max(0f, Lobby.peers.size * rh - (bottom - top))
        deckScroll = deckScroll.coerceIn(0f, deckMaxScroll)
        c.save()
        c.clipRect(deckRegion)
        for ((i, p) in Lobby.peers.withIndex()) {
            val t = top + i * rh - deckScroll
            if (t > bottom || t + rh < top) continue
            val r = RectF(dp(12f), t, w - dp(12f), t + rh - dp(6f))
            ink.plate(c, r, dp(12f))
            ink.label(c, p.nick, r.left + dp(16f), r.centerY(), dp(17f), if (p.busy) Pal.MUTED else Pal.PARCH, 0, Paint.Align.LEFT)
            ink.label(c, if (p.busy) "занят" else "свободен", r.right - dp(16f), r.centerY(), dp(12f), if (p.busy) Pal.MUTED else Pal.GREEN_L, 0, Paint.Align.RIGHT)
            if (!p.busy) {
                val hit = RectF(r)
                if (hit.intersect(deckRegion)) buttons.add(Btn(hit) { pendingPeer = p })
            }
        }
        c.restore()
        btn(c, "Обновить", RectF(w * 0.28f, height - dp(66f), w * 0.72f, height - dp(14f)), 2, dp(17f)) { Lobby.refresh() }
    }

    /** somebody challenges you: a window with NO / YES over everything */
    private fun drawAsk(c: Canvas, a: Lobby.Ask) {
        val w = width.toFloat()
        val h = height.toFloat()
        buttons.add(Btn(RectF(0f, 0f, w, h)) {}) // nothing under the window can be tapped
        ink.fill.shader = null
        ink.fill.color = 0xB0140D08.toInt()
        c.drawRect(0f, 0f, w, h, ink.fill)
        rect.set(w * 0.08f, h * 0.28f, w * 0.92f, h * 0.28f + dp(176f))
        ink.plate(c, rect, dp(14f))
        ink.label(c, a.nick, rect.centerX(), rect.top + dp(34f), dp(21f), Pal.PARCH, 0)
        val what = when (a.mode) {
            0 -> "зовёт в бой"
            1 -> "зовёт в зеркальный бой"
            else -> "зовёт в зеркальный бой с эво и героем"
        }
        ink.label(c, what, rect.centerX(), rect.top + dp(66f), dp(13f), Pal.MUTED, 0)
        val bw = (rect.width() - dp(36f)) / 2f
        val by = rect.bottom - dp(70f)
        btn(c, "Нет", RectF(rect.left + dp(12f), by, rect.left + dp(12f) + bw, by + dp(56f)), 3) { Lobby.answer(false) }
        btn(c, "Да", RectF(rect.right - dp(12f) - bw, by, rect.right - dp(12f), by + dp(56f)), 1) { Lobby.answer(true) }
    }

    private fun drawOnlineDraft(c: Canvas) {
        if (Lobby.st != Lobby.St.DRAFT) {
            // the match has begun (onStart switches the screen) or the draft is over
            if (screen == Screen.ONLINE_DRAFT) screen = Screen.ONLINE
            return
        }
        btn(c, "<", RectF(dp(10f), dp(10f), dp(66f), dp(62f)), 2, dp(22f)) {
            Lobby.leave()
            screen = Screen.ONLINE
        }
        val left = max(0, 20 - ((System.currentTimeMillis() - Lobby.draftAt) / 1000L).toInt())
        val mine = Lobby.draftMine
        val slot = when (Lobby.draftSlot) {
            1 -> "Место героя"
            0 -> "Место эволюции"
            2 -> "Универсальное место"
            else -> "Карта"
        }
        drawDraftBoard(
            c, "Зеркальный бой  ${Lobby.draftRound + 1}/8",
            if (mine) "$slot: выберите карту  ($left)" else "Выбирает соперник" + dots(),
            mine, intArrayOf(Lobby.offerA, Lobby.offerB), Lobby.draftDeck
        ) { Lobby.pick(it) }
        if (System.currentTimeMillis() < msgUntil) toast(c, msg)
    }

    /** the deck of this phone for a friendly fight over Wi-Fi: 8 cards = yours, otherwise a random one is dealt */
    private fun stageDeck() {
        if (!deckLoaded) loadDeck()
        Native.netDeckClear()
        if (deckCount() == 8) for (i in 0 until 8) Native.netDeckPut(i, deck[i])
    }

    /** both decks in the order of the teams (team 0 = the host / the bottom player of the common frame), for the replay */
    private fun deckBytes(): ByteArray {
        val me = Native.netTeam()
        return ByteArray(16) {
            val team = it / 8
            Native.deckKind(if (team == me) 0 else 1, it % 8).toByte()
        }
    }

    private fun captureDecks() {
        startDecks = deckBytes()
    }

    private fun toast(c: Canvas, s: String) = hint(c, s, height * 0.4f)

    /** a row of the main list: title, a muted line under it, a hairline between rows */
    private fun menuRow(c: Canvas, i: Int, title: String, sub: String, top: Float = 0.3f, act: () -> Unit) {
        val rh = dp(72f)
        val l = dp(24f)
        val t = height * top + i * rh
        val r = RectF(0f, t, width.toFloat(), t + rh)
        val pressed = pressing && r.contains(pressX, pressY)
        if (pressed) {
            ink.fill.shader = null
            ink.fill.color = 0x22FFFFFF
            c.drawRect(r, ink.fill)
        }
        ink.label(c, title, l, t + rh * 0.36f, dp(21f), Pal.PARCH, 0, Paint.Align.LEFT)
        ink.label(c, sub, l, t + rh * 0.69f, dp(12.5f), Pal.MUTED, 0, Paint.Align.LEFT)
        ink.label(c, ">", width - l, t + rh * 0.5f, dp(20f), Pal.BRASS, 0, Paint.Align.RIGHT)
        ink.fill.shader = null
        ink.fill.color = Pal.LINE
        c.drawRect(l, t + rh - dp(1f), width - l, t + rh, ink.fill)
        buttons.add(Btn(r, act))
    }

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
        if (vsBot || isReplay) online = false
        startDecks = if (vsBot && !isReplay) deckBytes() else null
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
        if (online) Lobby.leave()
        Lobby.close()
        online = false
        battle.clear()
        screen = Screen.MENU
    }

    private fun lost() {
        if (screen == Screen.GAME && !vsBot && !online) {
            msg = "Соединение потеряно"
            msgUntil = System.currentTimeMillis() + 3000
            toMenu()
        }
    }

    private fun startHost() {
        screen = Screen.HOST_WAIT
        Net.host(this, {
            vsBot = false; isReplay = false; online = false
            stageDeck()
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
                    vsBot = false; isReplay = false; online = false
                    stageDeck()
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
            online = false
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
                downX = x
                downY = y
                moved = false
                scrollFrom = deckScroll
            }
            MotionEvent.ACTION_MOVE -> {
                pressX = x
                pressY = y
                if ((screen == Screen.DECK || screen == Screen.ONLINE) && deckRegion.contains(downX, downY)) {
                    if (kotlin.math.abs(y - downY) > dp(8f)) moved = true
                    if (moved) deckScroll = (scrollFrom - (y - downY)).coerceIn(0f, deckMaxScroll)
                }
            }
            MotionEvent.ACTION_CANCEL -> pressing = false
        }
        if (e.actionMasked == MotionEvent.ACTION_UP) {
            pressing = false
            val hit = if (moved) null else buttons.lastOrNull { it.r.contains(x, y) }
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
