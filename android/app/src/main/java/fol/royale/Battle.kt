package fol.royale

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Everything that happens on the arena, as a picture: towers, units, shots, blows, blasts.
 * The simulation (zig) only says where things are and when a unit is about to hit; this file turns that into
 * wind-ups, lunges, swings, flying arrows and so on. It never changes the game.
 */
class Battle(private val ink: Ink, private val tokenFor: (Int) -> Bitmap) {
    companion object {
        const val W_NONE = 0
        const val W_BLADE = 1
        const val W_DAGGER = 2
        const val W_CLUB = 3
        const val W_AXE = 4
        const val W_FIST = 5
        const val W_SPIN = 6
        const val W_CLAW = 7
        const val W_DAXE = 8    // double-bladed axe: night witch, valkyrie
        const val W_HAMMER = 9  // hog rider
        const val W_CLAP = 10   // mega knight: two spiked balls that clap together
    }

    var arenaL = 0f
    var arenaT = 0f
    var tile = 1f
        set(v) {
            field = v
            fx.tile = v
            shotArt.tile = v
        }

    val fx = Fx(ink)
    private val shotArt = ShotArt(ink)

    private fun dp(v: Float) = ink.dp(v)
    private fun wx(v: Float) = arenaL + v / 1600f * tile
    private fun wy(v: Float) = arenaT + (32f - v / 1600f) * tile
    private fun wx(v: Int) = wx(v.toFloat())
    private fun wy(v: Int) = wy(v.toFloat())

    // ------------------------------------------------------------------ what each card does

    private val cardN = Cards.ids.size
    private val weapon = IntArray(cardN)
    private val ranged = BooleanArray(cardN)
    private val shotStyle = IntArray(cardN)
    // the ring colour of each body: the unit's own colour
    private val edgeInk = IntArray(cardN)

    init {
        for (i in 0 until cardN) {
            // an evolution / hero looks and shoots like its plain card
            val id = Cards.ids[Cards.base(i).coerceAtLeast(0)]
            weapon[i] = when (id) {
                "knight", "prince", "barbarians", "elite_barbarians", "mini_pekka", "pekka" -> W_BLADE
                "goblins", "goblin_gang", "skeletons", "skeleton_army", "guards", "bandit" -> W_DAGGER
                "dark_prince" -> W_CLUB
                "hog_rider" -> W_HAMMER
                "mega_knight" -> W_CLAP
                "night_witch" -> W_DAXE
                "lumberjack", "miner" -> W_AXE
                "giant", "golem", "ice_golem", "giant_skeleton", "rune_giant", "goblin_giant", "electro_giant",
                "elixir_golem", "goblin_machine" -> W_FIST
                "berserker" -> W_DAXE
                "ronin", "royal_ghost", "fisherman" -> W_AXE
                "battle_healer" -> W_CLUB
                "ram_rider" -> W_HAMMER
                "phoenix" -> W_CLAW
                "valkyrie" -> W_SPIN
                "bats" -> W_CLAW
                else -> W_NONE
            }
            ranged[i] = when (id) {
                "musketeer", "baby_dragon", "ice_wizard", "cannon", "archers", "bomber", "minion_horde", "minions",
                "royal_giant", "spear_goblins", "dart_goblin", "flying_machine", "furnace", "mega_minion",
                "three_musketeers", "wizard", "bowler", "cannon_cart", "executioner", "witch", "lava_hound",
                "princess", "sparky", "electro_wizard", "inferno_dragon", "skeleton_dragons", "firecracker", "zappies",
                "goblin_demolisher", "hunter", "electro_dragon", "magic_archer", "mother_witch", "mortar", "tesla",
                "bomb_tower", "inferno_tower", "x_bow", "spirit_empress" -> true
                else -> false
            }
            shotStyle[i] = ShotArt.styleOf(id)
            edgeInk[i] = Pal.unitColor(id)
        }
    }

    private fun isRanged(card: Int) = card in 0 until cardN && ranged[card]
    private fun weaponOf(card: Int) = if (card in 0 until cardN) weapon[card] else W_NONE
    private fun idOf(card: Int) = if (card in 0 until cardN) Cards.ids[Cards.base(card).coerceAtLeast(0)] else ""
    private fun edgeOf(card: Int) = if (card in 0 until cardN) edgeInk[card] else Pal.INK

    /**
     * how big a unit is drawn, as a radius. A 1x1 unit is a token a bit bigger than its cell (the body of a hog or a
     * ram is the same round token: their length is their real footprint in the core). Skeletons and bats keep the size
     * from the core, the 2-wide bodies are 2.2 tiles across. Buildings keep their size.
     */
    private fun visualRad(card: Int, sizeWorld: Int, building: Boolean): Float {
        // buildings: half the footprint, straight from the core
        if (building) return max(sizeWorld / 1600f * tile, tile * 0.28f)
        // the token is drawn apart from the real collision radius (core `size`, from the wiki): a 1x1 unit is a token a
        // little bigger than its cell, the big ones are two cells wide
        return when (idOf(card)) {
            "skeleton_army" -> tile * 0.28f
            "skeletons", "bats" -> tile * 0.31f
            "giant", "royal_giant", "balloon", "bowler", "giant_skeleton", "golem", "pekka", "mega_knight", "sparky",
            "rune_giant", "goblin_giant", "electro_giant" -> tile * 1.1f
            else -> tile * 0.6f
        }
    }

    // ------------------------------------------------------------------ what is on the field this frame

    private class UV {
        var id = 0
        var card = -1
        var team = 0
        var x = 0f
        var y = 0f
        var hp = 0
        var maxHp = 1
        var sh = 0
        var maxSh = 0
        var state = 0
        var rad = 0f
        var fly = false
        var building = false
        var slowed = false
        var digging = false
        var moving = false
        var beam = 0
        var btx = 0f
        var bty = 0f
        var cd = 0
        var lock = 0
        var splash = 0f
        var rage = false
        val hidden get() = state == 4 && team != 0
    }

    /** what we remember about one unit between frames */
    private class US {
        var born = 0L
        var seen = 0
        var lastCd = -1
        var lastState = 0
        var lastHp = 0
        var hitAt = -100000L
        var hurtAt = -100000L
        var side = 1
        var aimX = 0f
        var aimY = -1f
        var tdist = 0f
        var trad = 0f
        var phase = 0f
        var walk = 0f      // how far it has walked on screen: the hop follows this, so slow units hop slowly
        var fresh = true
        // last known look, for the effect when it disappears
        var lx = 0f
        var ly = 0f
        var lrad = 0f
        var lcard = -1
        var lbuilding = false
        var lsplash = 0f
        var lhidden = false
    }

    private class TV {
        var x = 0f
        var y = 0f
        var half = 0f
        var hp = 0
        var maxHp = 1
        var team = 0
        var king = false
        var active = true
        var frozen = false
        var slowed = false
        var lastHp = -1
        var hurtAt = -100000L
    }

    private val pool = Array(128) { UV() }
    private var n = 0
    private val ground = IntArray(128)
    private val air = IntArray(128)
    private var groundN = 0
    private var airN = 0
    private val states = HashMap<Int, US>()
    private val towers = Array(8) { TV() }
    private var towerN = 0
    private var frame = 0
    private var now = 0L
    private var warm = false
    private val rnd = java.util.Random()

    /** the executioner's axe: flies through the target, hangs there for a moment, then comes back to him */
    private class AxeFlight(val born: Long, val owner: Int, val ox: Float, val oy: Float, val dx: Float, val dy: Float, val dist: Float)

    private val axes = ArrayList<AxeFlight>()

    private val rect = RectF()
    private val rect2 = RectF()
    private val path = Path()
    private val tokenPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)

    // spells on their way, to see where they came down
    private val landX = IntArray(16)
    private val landY = IntArray(16)
    private val landK = IntArray(16)
    private var landN = 0
    private val prevX = IntArray(16)
    private val prevY = IntArray(16)
    private val prevK = IntArray(16)
    private var prevN = 0

    /** new match / back to the menu: forget everything */
    fun clear() {
        states.clear()
        fx.clear()
        for (t in towers) {
            t.lastHp = -1
            t.hurtAt = -100000L
        }
        landN = 0
        prevN = 0
        axes.clear()
        warm = false
    }

    // ------------------------------------------------------------------ reading the simulation

    fun update(alpha: Float, nowMs: Long) {
        now = nowMs
        fx.now = nowMs
        shotArt.now = nowMs
        frame++
        readTowers()
        readUnits(alpha)
        observeUnits()
        observeSpells()
        warm = true
    }

    private fun readTowers() {
        towerN = min(Native.towerCount(), towers.size)
        for (i in 0 until towerN) {
            val t = towers[i]
            t.x = wx(Native.tower(i, 0))
            t.y = wy(Native.tower(i, 1))
            t.half = Native.tower(i, 2) / 1600f * tile
            t.hp = Native.tower(i, 3)
            t.maxHp = max(1, Native.tower(i, 4))
            t.team = Native.tower(i, 5)
            t.king = Native.tower(i, 6) == 1
            t.active = Native.tower(i, 7) == 1
            t.frozen = Native.tower(i, 8) == 1
            t.slowed = Native.tower(i, 9) == 1
            if (t.lastHp < 0) t.lastHp = t.hp
            if (t.hp < t.lastHp && warm) {
                t.hurtAt = now
                fx.hurt(t.x + (rnd.nextFloat() - 0.5f) * t.half, t.y + (rnd.nextFloat() - 0.5f) * t.half, t.half * 0.5f)
                if (t.hp == 0) fx.collapse(t.x, t.y, t.half)
            }
            t.lastHp = t.hp
        }
    }

    private fun readUnits(alpha: Float) {
        n = min(Native.unitCount(), pool.size)
        groundN = 0
        airN = 0
        for (i in 0 until n) {
            val u = pool[i]
            u.id = Native.unit(i, 21)
            u.team = Native.unit(i, 4)
            val cx = Native.unit(i, 0)
            val cy = Native.unit(i, 1)
            val px = Native.unit(i, 2)
            val py = Native.unit(i, 3)
            u.x = wx(px + (cx - px) * alpha)
            u.y = wy(py + (cy - py) * alpha)
            u.moving = cx != px || cy != py
            u.hp = Native.unit(i, 5)
            u.maxHp = max(1, Native.unit(i, 6))
            u.sh = Native.unit(i, 7)
            u.maxSh = Native.unit(i, 8)
            u.state = Native.unit(i, 10)
            u.rad = visualRad(Native.unit(i, 18), Native.unit(i, 11), Native.unit(i, 14) == 1)
            u.fly = Native.unit(i, 12) == 1
            u.building = Native.unit(i, 14) == 1
            u.slowed = Native.unit(i, 15) == 1
            u.beam = Native.unit(i, 16)
            if (u.beam != 0) {
                u.btx = wx(Native.unit(i, 17))
                u.bty = wy(Native.unit(i, 19))
            }
            u.digging = Native.unit(i, 20) == 1
            u.card = Native.unit(i, 18)
            u.cd = Native.unit(i, 22)
            u.lock = Native.unit(i, 24)
            u.splash = Native.unit(i, 25) / 1600f * tile
            u.rage = Native.unit(i, 26) == 1
            if (u.fly) air[airN++] = i else ground[groundN++] = i
        }
        sortByY(ground, groundN)
        sortByY(air, airN)
    }

    /** lower on the screen = closer to you = drawn later */
    private fun sortByY(a: IntArray, count: Int) {
        for (i in 1 until count) {
            val v = a[i]
            val key = pool[v].y
            var j = i - 1
            while (j >= 0 && pool[a[j]].y > key) {
                a[j + 1] = a[j]
                j--
            }
            a[j + 1] = v
        }
    }

    private fun byId(id: Int): UV? {
        for (k in 0 until n) if (pool[k].id == id) return pool[k]
        return null
    }

    private fun observeUnits() {
        for (i in 0 until n) {
            val u = pool[i]
            var s = states[u.id]
            if (s == null) {
                s = US()
                s.born = now
                s.phase = (u.id % 17) * 0.9f
                s.lastHp = u.hp
                s.side = if (u.id % 2 == 0) 1 else -1
                states[u.id] = s
                if (warm && !u.hidden && !u.digging) fx.landing(u.x, u.y, u.rad)
            }
            s.seen = frame
            if (!s.fresh && u.state == 0) {
                val d = hypot(u.x - s.lx, u.y - s.ly)
                if (d < tile * 1.5f) s.walk += d
            }
            s.fresh = false
            s.lx = u.x
            s.ly = u.y
            s.lrad = u.rad
            s.lcard = u.card
            s.lbuilding = u.building
            s.lsplash = u.splash
            s.lhidden = u.hidden
            // a building slowly losing hp with time (its life timer, 3% of hp per second) is not being hit: only a real
            // drop (more than 5% of its hp at once) flashes it. A building never shakes or moves (see drawUnit)
            val realHit = !u.building || s.lastHp - u.hp > u.maxHp * 0.05f
            if (u.hp < s.lastHp && !u.hidden && !u.digging && realHit) {
                s.hurtAt = now
                fx.hurt(u.x, u.y, u.rad)
            }
            s.lastHp = u.hp
            if (u.state == 1) {
                if (s.lastState == 1 && s.lastCd >= 0 && u.cd > s.lastCd) onHit(u, s)
                s.lastCd = u.cd
            } else {
                s.lastCd = -1
            }
            s.lastState = u.state
        }
        // units that were here last frame and are not any more
        val it = states.entries.iterator()
        while (it.hasNext()) {
            val s = it.next().value
            if (s.seen != frame) {
                if (warm && !s.lhidden) gone(s)
                it.remove()
            }
        }
    }

    /** where it is aiming: the unit it hits, or else the nearest enemy tower */
    private fun aim(u: UV, s: US) {
        var tx = 0f
        var ty = 0f
        var tr = 0f
        var found = false
        if (u.lock != 0) {
            val o = byId(u.lock)
            if (o != null) {
                tx = o.x
                ty = o.y
                tr = o.rad
                found = true
            }
        }
        if (!found) {
            var best = Float.MAX_VALUE
            for (k in 0 until towerN) {
                val t = towers[k]
                if (t.hp <= 0 || t.team == u.team) continue
                val dx = t.x - u.x
                val dy = t.y - u.y
                val d2 = dx * dx + dy * dy
                if (d2 < best) {
                    best = d2
                    tx = t.x
                    ty = t.y
                    tr = t.half
                    found = true
                }
            }
        }
        if (!found) return
        val dx = tx - u.x
        val dy = ty - u.y
        val d = sqrt(dx * dx + dy * dy)
        if (d > 0.5f) {
            s.aimX = dx / d
            s.aimY = dy / d
        }
        s.tdist = d
        s.trad = tr
    }

    /** the unit has just hit (melee) or fired (ranged) */
    private fun onHit(u: UV, s: US) {
        if (u.hidden || u.beam != 0) return
        s.hitAt = now
        s.side = -s.side
        aim(u, s)
        val card = u.card
        val ax = s.aimX
        val ay = s.aimY
        val ang = atan2(ay, ax)
        if (isRanged(card)) {
            val fire = when (shotStyle.getOrElse(card) { 0 }) {
                ShotArt.FIRE, ShotArt.DRAGON, ShotArt.EMBER -> 0xFFE0A35A.toInt()
                ShotArt.ICE -> 0xFFCFE8F2.toInt()
                else -> 0xFFEFE0B5.toInt()
            }
            if (idOf(card) == "executioner") {
                axes.add(AxeFlight(now, u.id, u.x, u.y, ax, ay, max(s.tdist, tile)))
                return
            }
            fx.star(u.x + ax * u.rad * 1.05f, u.y + ay * u.rad * 1.05f, u.rad * 0.6f, fire, 130)
            if (idOf(card) == "electro_wizard") {
                val tx = u.x + ax * s.tdist
                val ty = u.y + ay * s.tdist
                fx.bolt(u.x + ax * u.rad, u.y + ay * u.rad, tx, ty, 0xFFA9D3E8.toInt(), 190)
                fx.star(tx, ty, u.rad * 0.8f, 0xFFFFFFFF.toInt(), 170)
            }
            return
        }
        // the blow lands where the bodies touch
        val reach = max(u.rad, s.tdist - s.trad * 0.6f)
        val cx = u.x + ax * reach
        val cy = u.y + ay * reach
        if (u.lock != 0) states[u.lock]?.hurtAt = now
        val spark = 0xFFEDE3BA.toInt()
        when (weaponOf(card)) {
            W_FIST, W_CLUB, W_HAMMER, W_CLAP -> {
                fx.ring(cx, cy, max(u.rad * 1.7f, tile * 0.9f), 0xCCFFFFFF.toInt(), 300)
                fx.puffs(cx, cy, u.rad * 0.8f, 3)
                fx.star(cx, cy, u.rad * 1.0f, spark, 190)
                fx.burst(cx, cy, u.rad * 1.2f, 5, spark, 260)
            }
            W_SPIN -> {
                fx.ring(u.x, u.y, max(u.splash, u.rad * 2f), 0x99FFFFFF.toInt(), 300)
                fx.star(cx, cy, u.rad * 0.9f, spark, 170)
            }
            W_CLAW -> fx.scratch(cx, cy, ang + 0.7f, u.rad * 1.6f, 0xFFFFFFFF.toInt())
            W_DAGGER -> {
                fx.star(cx, cy, u.rad * 0.7f, spark, 140)
                fx.burst(cx, cy, u.rad * 0.9f, 3, spark, 200)
            }
            W_NONE -> fx.star(cx, cy, u.rad * 0.7f, spark, 150)
            else -> {
                fx.star(cx, cy, u.rad * 0.9f, spark, 170)
                fx.burst(cx, cy, u.rad * 1.1f, 4, spark, 240)
            }
        }
        if (u.splash > 0f && weaponOf(card) != W_SPIN) fx.ring(cx, cy, u.splash, 0x66FFFFFF.toInt(), 280)
    }

    /** a unit has left the field (killed, or a spirit that went off) */
    private fun gone(s: US) {
        when (idOf(s.lcard)) {
            "fire_spirit" -> fx.blast(s.lx, s.ly, max(s.lsplash, s.lrad * 2f), 0xFFC9652F.toInt(), 0xFFEBC48A.toInt())
            "ice_spirit" -> fx.blast(s.lx, s.ly, max(s.lsplash, s.lrad * 2f), 0xFF7FB2CC.toInt(), 0xFFE6F2F7.toInt())
            else -> fx.poof(s.lx, s.ly, s.lrad, s.lbuilding)
        }
    }

    private fun observeSpells() {
        val cnt = min(Native.projectileCount(), 16)
        landN = cnt
        for (i in 0 until cnt) {
            landX[i] = Native.projectile(i, 6)
            landY[i] = Native.projectile(i, 7)
            landK[i] = Native.projectile(i, 3)
        }
        if (warm) {
            for (a in 0 until prevN) {
                var still = false
                for (b in 0 until landN) {
                    if (landX[b] == prevX[a] && landY[b] == prevY[a] && landK[b] == prevK[a]) still = true
                }
                if (!still) {
                    val radius = if (idOf(prevK[a]) == "zap") tile * 2.5f else tile * 2f
                    fx.zap(wx(prevX[a]), wy(prevY[a]), radius)
                }
            }
        }
        for (i in 0 until landN) {
            prevX[i] = landX[i]
            prevY[i] = landY[i]
            prevK[i] = landK[i]
        }
        prevN = landN
    }

    // ------------------------------------------------------------------ drawing

    fun draw(c: Canvas) {
        drawRage(c)
        drawZones(c)
        for (i in 0 until towerN) drawTower(c, towers[i], i)
        drawShadows(c)
        for (k in 0 until groundN) drawUnit(c, pool[ground[k]])
        drawBombs(c)
        for (k in 0 until airN) drawUnit(c, pool[air[k]])
        drawBeams(c)
        drawShots(c)
        drawAxes(c)
        drawSpells(c)
        fx.draw(c)
    }

    private fun drawShadows(c: Canvas) {
        ink.fill.shader = null
        ink.fill.color = 0x46000000
        for (k in 0 until n) {
            val u = pool[k]
            if (u.digging || u.hidden) continue
            val high = u.fly || u.state == 3
            val w = u.rad * (if (high) 0.7f else 0.95f)
            val cy = u.y + u.rad * (if (high) 0.55f else 0.35f)
            rect.set(u.x - w, cy - w * 0.42f, u.x + w, cy + w * 0.42f)
            c.drawOval(rect, ink.fill)
        }
    }

    // ------------------------------------------------------------------ towers

    private fun merlon(c: Canvas, x: Float, y: Float, s: Float) {
        rect.set(x - s / 2f, y - s / 2f, x + s / 2f, y + s / 2f)
        ink.slab(c, rect, s * 0.25f, Pal.STONE_L, Pal.STONE, dp(1.5f))
    }

    private fun drawTower(c: Canvas, t: TV, idx: Int) {
        val x = t.x
        val y = t.y
        val h = t.half
        if (t.hp <= 0) {
            drawRubble(c, t, idx)
            return
        }
        val corner = h * 0.3f
        rect.set(x - h + dp(3f), y - h + dp(5f), x + h + dp(3f), y + h + dp(5f))
        ink.rrect(c, rect, corner, 0x55000000)

        rect.set(x - h, y - h, x + h, y + h)
        ink.slab(c, rect, corner, Pal.STONE_L, Pal.STONE_D, dp(2.5f))
        // bricks
        ink.line.strokeWidth = max(1f, h * 0.045f)
        ink.line.color = 0x30000000
        for (r in 1 until 5) {
            val yy = y - h + r * (h * 0.5f)
            c.drawLine(x - h + corner * 0.5f, yy, x + h - corner * 0.5f, yy, ink.line)
            val off = if (r % 2 == 0) 0f else h * 0.4f
            c.drawLine(x - h * 0.5f + off, yy - h * 0.5f, x - h * 0.5f + off, yy, ink.line)
            c.drawLine(x + h * 0.3f + off, yy - h * 0.5f, x + h * 0.3f + off, yy, ink.line)
        }
        // battlements
        val m = h * 0.27f
        for (k in -1..1) {
            val off = k * h * 0.62f
            merlon(c, x + off, y - h, m)
            merlon(c, x + off, y + h, m)
            merlon(c, x - h, y + off, m)
            merlon(c, x + h, y + off, m)
        }
        // the roof, in the colour of the team
        val rr = h * (if (t.king) 0.8f else 0.68f)
        rect.set(x - rr, y - rr, x + rr, y + rr)
        ink.slab(c, rect, rr * 0.22f, Pal.teamL(t.team), Pal.team(t.team), dp(2.5f))
        if (t.king) {
            ink.crown(c, x, y, h * 0.42f)
        } else {
            ink.disc(c, x, y, h * 0.14f, Pal.BRASS)
            ink.ring(c, x, y, h * 0.14f, dp(1.5f), Pal.INK)
        }

        val frac = t.hp.toFloat() / t.maxHp
        if (frac < 0.5f) {
            ink.line.strokeWidth = dp(1.6f)
            ink.line.color = 0xAA1B130E.toInt()
            path.reset()
            path.moveTo(x - h * 0.55f, y - h * 0.95f)
            path.lineTo(x - h * 0.4f, y - h * 0.5f)
            path.lineTo(x - h * 0.6f, y - h * 0.15f)
            path.lineTo(x - h * 0.35f, y + h * 0.25f)
            c.drawPath(path, ink.line)
            path.reset()
            path.moveTo(x + h * 0.7f, y + h * 0.9f)
            path.lineTo(x + h * 0.45f, y + h * 0.5f)
            path.lineTo(x + h * 0.6f, y + h * 0.2f)
            c.drawPath(path, ink.line)
        }
        if (frac < 0.3f) {
            for (k in 0 until 3) {
                val p = ((now % 1800L) / 1800f + k / 3f) % 1f
                ink.disc(c, x + (k - 1) * h * 0.35f + sin(p * 6f) * h * 0.08f, y - h * 0.2f - p * h * 1.3f, h * 0.17f * (0.6f + p), Pal.alpha(0xFF4A4642.toInt(), 0.55f * (1f - p)))
            }
        }
        if (t.frozen) {
            rect.set(x - h, y - h, x + h, y + h)
            ink.rrect(c, rect, corner, 0x887FAFC4.toInt())
            ink.outline(c, rect, corner, dp(3f), 0xFF8DBCD0.toInt())
        } else if (t.slowed) {
            rect.set(x - h, y - h, x + h, y + h)
            ink.outline(c, rect, corner, dp(3f), 0xFF8DBCD0.toInt())
        }
        val hurtAge = (now - t.hurtAt).toFloat()
        if (hurtAge < 130f) {
            rect.set(x - h, y - h, x + h, y + h)
            ink.rrect(c, rect, corner, Pal.alpha(0xFFFFFFFF.toInt(), 0.55f * (1f - hurtAge / 130f)))
        }
        if (t.king && !t.active) {
            val bob = sin(now * 0.004f) * dp(2f)
            ink.label(c, "Z", x + h * 0.55f, y - h * 1.15f + bob, dp(13f), 0xFFFFFFFF.toInt())
            ink.label(c, "z", x + h * 0.9f, y - h * 1.5f - bob, dp(10f), 0xFFFFFFFF.toInt())
        }
        // hp plate
        val pw = max(h * 1.9f, dp(36f))
        val ph = dp(14f)
        // above the tower; the towers at the very top of the screen get it below
        val above = y - h - ph - dp(6f) >= arenaT + dp(2f)
        val py = if (above) y - h - ph - dp(6f) else y + h + dp(6f)
        rect.set(x - pw / 2f, py, x + pw / 2f, py + ph)
        ink.pillBar(c, rect, frac, Pal.teamL(t.team), Pal.team(t.team))
        ink.label(c, t.hp.toString(), rect.centerX(), rect.centerY(), dp(10f), 0xFFFFFFFF.toInt())
    }

    private fun drawRubble(c: Canvas, t: TV, idx: Int) {
        val x = t.x
        val y = t.y
        val h = t.half
        ink.disc(c, x, y, h * 1.05f, 0x55000000)
        for (k in 0 until 9) {
            val a = noise(idx * 97 + k) * 6.28f
            val d = noise(idx * 31 + k * 5) * h * 0.75f
            val sz = h * (0.14f + 0.18f * noise(idx * 13 + k * 3))
            val px = x + cos(a) * d
            val py = y + sin(a) * d
            rect.set(px - sz, py - sz * 0.8f, px + sz, py + sz * 0.8f)
            ink.slab(c, rect, sz * 0.3f, Pal.STONE_L, Pal.STONE_D, dp(1.5f))
        }
        val glow = 0.7f + 0.3f * sin(now * 0.008f + idx)
        ink.disc(c, x, y, h * 0.14f * glow, 0xAAD9793A.toInt())
    }

    // ------------------------------------------------------------------ units

    private fun drawUnit(c: Canvas, u: UV) {
        if (u.hidden) return
        val s = states[u.id] ?: return
        val rad = u.rad
        val card = u.card
        val age = (now - s.born).toFloat()
        val sinceHit = (now - s.hitAt).toFloat()
        val hurtAge = (now - s.hurtAt).toFloat()

        if (u.digging) {
            // miner underground: a mound of earth, nothing to hit
            rect.set(u.x - rad * 0.85f, u.y - rad * 0.45f, u.x + rad * 0.85f, u.y + rad * 0.45f)
            ink.fill.shader = null
            ink.fill.color = Pal.INK
            c.drawOval(rect, ink.fill)
            rect.inset(dp(1.5f), dp(1.5f))
            ink.fill.color = 0xFF6E5A48.toInt()
            c.drawOval(rect, ink.fill)
            rect.set(u.x - rad * 0.5f, u.y - rad * 0.3f, u.x + rad * 0.5f, u.y + rad * 0.2f)
            ink.fill.color = 0xFF8A7560.toInt()
            c.drawOval(rect, ink.fill)
            return
        }

        // ---- motion: lunge and recoil, shake when hit, hop while walking, float when flying
        var ox = 0f
        var oy = 0f
        var lift = 0f
        val attacking = u.state == 1
        val rangedUnit = isRanged(card)
        val wind = if (u.cd * 50f < 200f) 1f - u.cd * 50f / 200f else 0f
        val strike = if (sinceHit < 200f) sinceHit / 200f else 1f
        // a building stands still: no lunge when it fires, no shake when it is hit, no hop (it looked like walking)
        if (attacking && !u.building) {
            val pulse = if (strike < 1f) hitPulse(strike) else 0f
            val push = when {
                u.beam != 0 -> 0f // a beam is a continuous burn, not a series of blows: no recoil (it shook the dragon)
                rangedUnit -> -0.26f * pulse
                else -> 0.55f * pulse - 0.22f * easeIn(wind)
            }
            ox += s.aimX * rad * push
            oy += s.aimY * rad * push
        }
        if (hurtAge < 170f && !u.building) {
            val a = rad * 0.11f * (1f - hurtAge / 170f)
            ox += if ((hurtAge / 42f).toInt() % 2 == 0) a else -a
        }
        if (u.fly) {
            lift += rad * 0.5f + sin(now * 0.005f + s.phase) * rad * 0.1f
        } else if (u.state == 0 && u.moving && !u.building && idOf(card) != "cannon_cart") {
            // one hop per stride: the faster it walks, the faster it hops (a slow walker does not twitch)
            lift += abs(sin(s.walk / (tile * 0.9f) * 3.1416f + s.phase * 0.1f)) * rad * 0.17f
        }
        if (u.state == 3) lift += rad * 0.9f
        val cx = u.x + ox
        val cy = u.y + oy - lift
        var scale = 1f
        if (age < 260f) scale = 0.55f + 0.45f * backOut(age / 260f)

        c.save()
        if (scale != 1f) c.scale(scale, scale, cx, cy)
        if (u.state == 5) c.scale(1.12f, 0.78f, cx, cy + rad) // crouching before the jump / dash
        val a = when (u.state) {
            4 -> 0.45f
            3 -> 0.75f
            else -> 1f
        }

        if (u.rage) ink.ring(c, cx, cy, rad * (1.3f + 0.08f * sin(now * 0.01f)), dp(2.8f), 0xFFB58ACF.toInt())
        if (u.slowed) ink.ring(c, cx, cy, rad * 1.22f, dp(2.2f), 0xFF8DBCD0.toInt())

        val tok = tokenFor(card)
        if (u.building) {
            rect.set(cx - rad, cy - rad, cx + rad, cy + rad)
            ink.slab(c, rect, rad * 0.28f, Pal.teamL(u.team), Pal.team(u.team), dp(2.5f))
            rect2.set(cx - rad * 0.68f, cy - rad * 0.68f, cx + rad * 0.68f, cy + rad * 0.68f)
            tokenPaint.alpha = 255
            c.drawBitmap(tok, null, rect2, tokenPaint)
            ink.ring(c, cx, cy, rad * 0.68f, dp(1.3f), Pal.INK)
        } else {
            // the body: team colour inside, the unit's own colour as its ring
            drawBody(c, cx, cy, rad, u.team, edgeOf(card), a)
            rect2.set(cx - rad * 0.78f, cy - rad * 0.78f, cx + rad * 0.78f, cy + rad * 0.78f)
            tokenPaint.alpha = (255 * a).toInt()
            c.drawBitmap(tok, null, rect2, tokenPaint)
            tokenPaint.alpha = 255
        }

        if (attacking && !rangedUnit && !u.building) drawWeapon(c, u, s, cx, cy, sinceHit, strike, wind)

        if (hurtAge < 130f) {
            val fl = Pal.alpha(0xFFFFFFFF.toInt(), 0.6f * (1f - hurtAge / 130f))
            if (u.building) {
                rect.set(cx - rad, cy - rad, cx + rad, cy + rad)
                ink.rrect(c, rect, rad * 0.28f, fl)
            } else {
                ink.disc(c, cx, cy, rad, fl)
            }
        }
        if (u.state == 2) {
            for (k in 0 until 3) {
                val ang = now * 0.008f + k * 2.0944f
                ink.disc(c, cx + cos(ang) * rad * 0.7f, cy - rad * 1.05f + sin(ang) * rad * 0.22f, dp(3f), Pal.INK)
                ink.disc(c, cx + cos(ang) * rad * 0.7f, cy - rad * 1.05f + sin(ang) * rad * 0.22f, dp(2f), 0xFFE6CF7A.toInt())
            }
        }
        c.restore()

        // hp: only for hurt units
        if (u.hp < u.maxHp || u.sh > 0 || hurtAge < 1500f) {
            val bw = max(rad * 2.1f, dp(22f))
            val bh = dp(5.5f)
            val top = cy - rad - dp(11f)
            rect.set(cx - bw / 2f, top, cx + bw / 2f, top + bh)
            ink.pillBar(c, rect, u.hp.toFloat() / u.maxHp, Pal.teamL(u.team), Pal.team(u.team), 0xFF1C2320.toInt(), dp(1.6f))
            if (u.maxSh > 0 && u.sh > 0) {
                rect.set(cx - bw / 2f, top - dp(5f), cx + bw / 2f, top - dp(5f) + dp(4f))
                ink.pillBar(c, rect, u.sh.toFloat() / u.maxSh, 0xFFDDE8EF.toInt(), 0xFF7FA3BC.toInt(), 0xFF1C2320.toInt(), dp(1.4f))
            }
        }
    }

    // ------------------------------------------------------------------ weapons

    /** the body of a unit: team colour inside, a thin dark line around, and the ring in the unit's own colour */
    private fun drawBody(c: Canvas, cx: Float, cy: Float, rad: Float, team: Int, edge: Int, a: Float) {
        ink.disc(c, cx, cy, rad + dp(1.3f), Pal.alpha(Pal.INK, a))
        ink.disc(c, cx, cy, rad, Pal.alpha(Pal.team(team), a))
        val ew = max(dp(2.4f), rad * 0.12f)
        ink.ring(c, cx, cy, rad - ew / 2f, ew, Pal.alpha(edge, a))
    }

    private fun deg(rad: Float) = rad * 57.29578f

    private fun drawWeapon(c: Canvas, u: UV, s: US, cx: Float, cy: Float, sinceHit: Float, strike: Float, wind: Float) {
        val kind = weaponOf(u.card)
        if (kind == W_NONE || kind == W_CLAW) return
        val wr = max(u.rad, tile * 0.34f)
        val aimAng = atan2(s.aimY, s.aimX)
        val side = s.side.toFloat()
        val tint = if (u.team == 0) 0xFFDCE7EE.toInt() else 0xFFEBD3CE.toInt()
        when (kind) {
            W_DAGGER, W_FIST -> {
                // thrust: pulled back while winding up, shot forward on the hit, the other hand next time
                val ext = if (strike < 1f) hitPulse(strike) else -0.35f * easeIn(wind)
                val dist = u.rad * ((if (kind == W_FIST) 0.7f else 0.45f) + 0.8f * ext)
                val side2 = u.rad * (if (kind == W_FIST) 0.55f else 0.4f) * (1f - max(0f, ext) * 0.5f)
                val px = cx + s.aimX * dist - s.aimY * side * side2
                val py = cy + s.aimY * dist + s.aimX * side * side2
                if (kind == W_FIST) {
                    val fr = wr * 0.4f
                    val skin = when (idOf(u.card)) {
                        "golem" -> 0xFF8A8F96.toInt()
                        "ice_golem" -> 0xFFCFE8F2.toInt()
                        "giant_skeleton" -> 0xFFEDE6D2.toInt()
                        else -> 0xFFE9B98D.toInt()
                    }
                    ink.disc(c, px, py, fr + dp(1.5f), Pal.INK)
                    ink.disc(c, px, py, fr, skin)
                    ink.disc(c, px - fr * 0.3f, py - fr * 0.3f, fr * 0.3f, 0x66FFFFFF)
                } else {
                    c.save()
                    c.translate(px, py)
                    c.rotate(deg(aimAng))
                    blade(c, wr * 1.0f, true)
                    c.restore()
                }
            }
            W_SPIN -> {
                // she turns on the spot with the axe: a full circle (a bit longer than other swings)
                val spin = (sinceHit / 380f).coerceIn(0f, 1f)
                val start = aimAng + side * 1.25f
                val th = start - side * (if (spin < 1f) lerp(0f, 6.2832f, spin * spin * (3f - 2f * spin)) else 0f)
                if (spin < 1f) trail(c, cx, cy, u.rad * 1.4f, start, th, wr * 0.55f, tint, 1f - spin)
                swingAt(c, cx, cy, u.rad, th, wr * 1.6f, W_DAXE)
            }
            W_CLAP -> {
                // two spiked balls: they spread while winding up, snap together in front on the hit, then go back to the sides
                val open = 1.75f
                val rest = 1.35f
                val off = when {
                    strike >= 1f -> lerp(rest, open, easeIn(wind))
                    strike < 0.5f -> lerp(open, 0.12f, easeOut(strike * 2f))
                    else -> lerp(0.12f, rest, easeOut((strike - 0.5f) * 2f))
                }
                val dist = u.rad * (if (strike < 0.5f) 1.45f else 1.2f)
                for (sd in intArrayOf(-1, 1)) {
                    val a = aimAng + sd * off
                    val bx = cx + cos(a) * dist
                    val by = cy + sin(a) * dist
                    ink.line.strokeWidth = max(dp(1.6f), u.rad * 0.12f)
                    ink.line.color = Pal.INK
                    c.drawLine(cx + cos(a) * u.rad * 0.6f, cy + sin(a) * u.rad * 0.6f, bx, by, ink.line)
                    spikedBall(c, bx, by, max(u.rad * 0.42f, tile * 0.16f))
                }
            }
            else -> {
                val rest = aimAng + side * 1.25f
                val cocked = aimAng + side * 1.95f
                val from = aimAng - side * 1.95f
                val th = if (strike < 1f) lerp(from, rest, easeOut(strike)) else lerp(rest, cocked, easeIn(wind))
                val heavy = kind == W_CLUB || kind == W_HAMMER
                if (strike < 1f) trail(c, cx, cy, u.rad * 1.35f + wr * 0.2f, from, th, wr * (if (heavy) 0.75f else 0.5f), tint, 1f - strike)
                swingAt(c, cx, cy, u.rad, th, wr * (if (heavy) 1.35f else 1.25f), kind)
            }
        }
    }

    /** the swish that follows a swing: an arc around the body that fades out */
    private fun trail(c: Canvas, cx: Float, cy: Float, radius: Float, from: Float, to: Float, w: Float, color: Int, k: Float) {
        rect.set(cx - radius, cy - radius, cx + radius, cy + radius)
        val st = deg(from)
        val sw = deg(to - from)
        ink.line.strokeWidth = w
        ink.line.color = Pal.alpha(color, 0.5f * k)
        c.drawArc(rect, st, sw, false, ink.line)
        ink.line.strokeWidth = w * 0.3f
        ink.line.color = Pal.alpha(0xFFFFFFFF.toInt(), 0.9f * k)
        c.drawArc(rect, st, sw, false, ink.line)
    }

    private fun swingAt(c: Canvas, cx: Float, cy: Float, bodyRad: Float, th: Float, len: Float, kind: Int) {
        val px = cx + cos(th) * bodyRad * 0.7f
        val py = cy + sin(th) * bodyRad * 0.7f
        c.save()
        c.translate(px, py)
        c.rotate(deg(th))
        when (kind) {
            W_AXE -> axe(c, len)
            W_CLUB -> club(c, len)
            W_HAMMER -> hammer(c, len)
            W_DAXE -> doubleAxe(c, len)
            else -> blade(c, len, false)
        }
        c.restore()
    }

    /** along +x: handle, guard, blade (or a short dagger) */
    private fun blade(c: Canvas, len: Float, dagger: Boolean) {
        val l = if (dagger) len * 0.8f else len
        val bw = l * (if (dagger) 0.09f else 0.1f)
        val w = max(dp(1.4f), l * 0.07f)
        ink.line.strokeWidth = w * 2.2f + dp(1.5f)
        ink.line.color = Pal.INK
        c.drawLine(-l * 0.12f, 0f, l * 0.22f, 0f, ink.line)
        ink.line.strokeWidth = w * 2.2f
        ink.line.color = 0xFF7D5433.toInt()
        c.drawLine(-l * 0.12f, 0f, l * 0.22f, 0f, ink.line)
        rect.set(l * 0.2f, -l * 0.2f, l * 0.3f, l * 0.2f)
        ink.slab(c, rect, l * 0.04f, Pal.BRASS_L, Pal.BRASS_D, dp(1.3f))
        path.reset()
        path.moveTo(l * 0.3f, -bw)
        path.lineTo(l * 0.86f, -bw)
        path.lineTo(l, 0f)
        path.lineTo(l * 0.86f, bw)
        path.lineTo(l * 0.3f, bw)
        path.close()
        ink.fill.shader = null
        ink.fill.color = Pal.STEEL
        c.drawPath(path, ink.fill)
        ink.line.strokeWidth = w
        ink.line.color = Pal.INK
        c.drawPath(path, ink.line)
        ink.line.strokeWidth = max(1f, w * 0.45f)
        ink.line.color = Pal.STEEL_D
        c.drawLine(l * 0.34f, 0f, l * 0.82f, 0f, ink.line)
    }

    private fun axe(c: Canvas, len: Float) {
        val w = max(dp(1.4f), len * 0.07f)
        ink.line.strokeWidth = w * 2.4f + dp(1.5f)
        ink.line.color = Pal.INK
        c.drawLine(-len * 0.1f, 0f, len * 0.88f, 0f, ink.line)
        ink.line.strokeWidth = w * 2.4f
        ink.line.color = 0xFF9A6A3A.toInt()
        c.drawLine(-len * 0.1f, 0f, len * 0.88f, 0f, ink.line)
        path.reset()
        path.moveTo(len * 0.55f, 0f)
        path.lineTo(len * 0.62f, -len * 0.42f)
        path.quadTo(len * 1.05f, -len * 0.3f, len * 1.05f, 0f)
        path.quadTo(len * 1.05f, len * 0.3f, len * 0.62f, len * 0.42f)
        path.close()
        ink.fill.shader = null
        ink.fill.color = Pal.STEEL
        c.drawPath(path, ink.fill)
        ink.line.strokeWidth = w
        ink.line.color = Pal.INK
        c.drawPath(path, ink.line)
    }

    private fun axeHead(c: Canvas, len: Float, w: Float) {
        path.reset()
        path.moveTo(len * 0.55f, 0f)
        path.lineTo(len * 0.62f, -len * 0.42f)
        path.quadTo(len * 1.05f, -len * 0.3f, len * 1.05f, 0f)
        path.quadTo(len * 1.05f, len * 0.3f, len * 0.62f, len * 0.42f)
        path.close()
        ink.fill.shader = null
        ink.fill.color = Pal.STEEL
        c.drawPath(path, ink.fill)
        ink.line.strokeWidth = w
        ink.line.color = Pal.INK
        c.drawPath(path, ink.line)
    }

    /** the axe of the night witch and the valkyrie: the same twin-blade axe as the executioner's */
    private fun doubleAxe(c: Canvas, len: Float) = twinAxe(c, len)

    /** a war hammer: long haft, a broad square head (hog rider) */
    private fun hammer(c: Canvas, len: Float) {
        val w = max(dp(1.4f), len * 0.07f)
        ink.line.strokeWidth = w * 2.4f + dp(1.5f)
        ink.line.color = Pal.INK
        c.drawLine(-len * 0.15f, 0f, len * 0.75f, 0f, ink.line)
        ink.line.strokeWidth = w * 2.4f
        ink.line.color = 0xFF8B5E3C.toInt()
        c.drawLine(-len * 0.15f, 0f, len * 0.75f, 0f, ink.line)
        rect.set(len * 0.62f, -len * 0.34f, len * 1.08f, len * 0.34f)
        ink.slab(c, rect, len * 0.06f, 0xFF9AA0AA.toInt(), 0xFF5F6670.toInt(), dp(1.6f))
        ink.line.strokeWidth = max(1f, w * 0.5f)
        ink.line.color = 0x55FFFFFF
        c.drawLine(len * 0.68f, -len * 0.26f, len * 0.68f, len * 0.26f, ink.line)
    }

    private fun spikedBall(c: Canvas, x: Float, y: Float, r: Float) {
        for (k in 0 until 8) {
            val a = k * 0.7854f
            path.reset()
            path.moveTo(x + cos(a - 0.28f) * r * 0.85f, y + sin(a - 0.28f) * r * 0.85f)
            path.lineTo(x + cos(a) * r * 1.5f, y + sin(a) * r * 1.5f)
            path.lineTo(x + cos(a + 0.28f) * r * 0.85f, y + sin(a + 0.28f) * r * 0.85f)
            path.close()
            ink.fill.shader = null
            ink.fill.color = Pal.STEEL
            c.drawPath(path, ink.fill)
            ink.line.strokeWidth = max(1f, dp(1f))
            ink.line.color = Pal.INK
            c.drawPath(path, ink.line)
        }
        ink.disc(c, x, y, r + dp(1.2f), Pal.INK)
        ink.disc(c, x, y, r, 0xFF50545E.toInt())
        ink.disc(c, x - r * 0.3f, y - r * 0.3f, r * 0.3f, 0x66FFFFFF)
    }

    private fun club(c: Canvas, len: Float) {
        val w = max(dp(1.4f), len * 0.07f)
        ink.line.strokeWidth = w * 2.6f + dp(1.5f)
        ink.line.color = Pal.INK
        c.drawLine(-len * 0.1f, 0f, len * 0.65f, 0f, ink.line)
        ink.line.strokeWidth = w * 2.6f
        ink.line.color = 0xFF8B5E3C.toInt()
        c.drawLine(-len * 0.1f, 0f, len * 0.65f, 0f, ink.line)
        ink.disc(c, len * 0.82f, 0f, len * 0.3f + dp(1.5f), Pal.INK)
        ink.disc(c, len * 0.82f, 0f, len * 0.3f, 0xFF6B6F78.toInt())
        ink.disc(c, len * 0.76f, -len * 0.08f, len * 0.1f, 0x66FFFFFF)
        for (k in 0 until 4) {
            val a = k * 1.5708f + 0.785f
            ink.disc(c, len * 0.82f + cos(a) * len * 0.3f, sin(a) * len * 0.3f, len * 0.06f, Pal.STEEL)
        }
    }

    // ------------------------------------------------------------------ bombs, beams, shots, spells

    // rage left by a dead lumberjack: a purple zone on the ground that swells when the bottle breaks, with motes
    // rising out of it, and fades out in the last second
    private fun drawRage(c: Canvas) {
        for (i in 0 until Native.rageCount()) {
            val x = wx(Native.rage(i, 0))
            val y = wy(Native.rage(i, 1))
            val total = max(1, Native.rage(i, 4))
            val left = Native.rage(i, 3)
            val full = Native.rage(i, 5) / 1600f * tile
            val fade = if (left < 20) left / 20f else 1f
            val born = ((total - left) / 8f).coerceIn(0f, 1f)
            val r = full * (0.55f + 0.45f * born)
            val pulse = 0.5f + 0.5f * sin(now * 0.006f)
            ink.disc(c, x, y, r, Pal.alpha(0xFF8E6BB0.toInt(), (0.16f + 0.08f * pulse) * fade))
            ink.ring(c, x, y, r, dp(2.4f), Pal.alpha(0xFFC3A6DE.toInt(), 0.85f * fade))
            ink.ring(c, x, y, r * (0.55f + 0.1f * pulse), dp(1.4f), Pal.alpha(0xFFC3A6DE.toInt(), 0.35f * fade))
            for (k in 0 until 9) {
                val ph = ((now * 0.0005f) + k * 0.211f) % 1f
                val a = k * 2.399f
                val rr = r * (0.2f + 0.7f * ((k * 37 % 10) / 10f))
                ink.disc(c, x + cos(a) * rr, y + sin(a) * rr * 0.8f - ph * tile * 0.7f, tile * 0.07f * (1f - ph), Pal.alpha(0xFFE2D3EE.toInt(), 0.8f * fade * (1f - ph)))
            }
        }
    }

    // spells that last (arrows, poison, tornado, graveyard, vines ...): a tinted disc with a ring, pulsing while it works
    private fun zoneColor(spell: Int, card: Int): Int = when (spell) {
        1 -> 0xFFD8C08A.toInt() // arrows
        2 -> 0xFF6FBF4A.toInt() // poison
        3 -> 0xFF9A7448.toInt() // earthquake
        4 -> 0xFFA9C4D6.toInt() // tornado
        5 -> 0xFF8BA64F.toInt() // goblin curse
        6 -> 0xFF4E9A3E.toInt() // vines
        7 -> 0xFF6A3FA0.toInt() // void
        8 -> 0xFFB9C2B0.toInt() // graveyard
        9 -> 0xFF5F8FD0.toInt() // royal delivery
        10 -> 0xFFF2DD6A.toInt() // lightning
        11 -> 0xFF7FD6E0.toInt() // clone
        else -> when (idOf(card)) {
            "freeze" -> 0xFF8DD3F0.toInt()
            "the_log" -> 0xFFA0724A.toInt()
            "zap" -> 0xFF9FE0FF.toInt()
            else -> 0xFFE3E3E3.toInt()
        }
    }

    private fun drawZones(c: Canvas) {
        for (i in 0 until Native.zoneCount()) {
            val x = wx(Native.zone(i, 0))
            val y = wy(Native.zone(i, 1))
            val left = Native.zone(i, 3)
            val total = max(1, Native.zone(i, 4))
            val full = Native.zone(i, 5) / 1600f * tile
            val wait = Native.zone(i, 8)
            val spell = Native.zone(i, 7)
            val col = zoneColor(spell, Native.zone(i, 6))
            val fade = if (left < 10) left / 10f else 1f
            val pulse = 0.5f + 0.5f * sin(now * 0.008f)
            val wake = if (wait > 0) 0.5f else 1f // before it works: only a faint mark
            val r = if (spell == 14) full * (1.2f - 0.4f * left / total) else full
            ink.disc(c, x, y, r, Pal.alpha(col, (0.14f + 0.08f * pulse) * fade * wake))
            ink.ring(c, x, y, r, dp(2.2f), Pal.alpha(col, 0.85f * fade * wake))
            if (spell == 14) continue
            ink.ring(c, x, y, r * (0.45f + 0.15f * pulse), dp(1.3f), Pal.alpha(col, 0.4f * fade * wake))
            if (spell == 4) {
                // the tornado turns
                for (k in 0 until 8) {
                    val a = now * 0.012f + k * 0.785f
                    val rr = r * (0.2f + 0.8f * (k / 8f))
                    ink.disc(c, x + cos(a) * rr, y + sin(a) * rr * 0.8f, tile * 0.09f, Pal.alpha(0xFFFFFFFF.toInt(), 0.6f * fade))
                }
            }
        }
    }

    // balloon bombs: a dark bomb with a burning fuse and a ring that fills up to the blast radius
    private fun drawBombs(c: Canvas) {
        for (i in 0 until Native.blastCount()) {
            val x = wx(Native.blast(i, 0))
            val y = wy(Native.blast(i, 1))
            val total = max(1, Native.blast(i, 4))
            val left = Native.blast(i, 3)
            val done = (1f - left.toFloat() / total).coerceIn(0f, 1f)
            val radius = Native.blast(i, 5) / 1600f * tile
            val pulse = 0.5f + 0.5f * sin(now * (if (left < 20) 0.03f else 0.01f))
            ink.disc(c, x, y, radius, Pal.alpha(0xFFC7643A.toInt(), 0.1f + 0.08f * pulse))
            ink.ring(c, x, y, radius, dp(1.8f), 0x99C7643A.toInt())
            ink.ring(c, x, y, radius * done, dp(3f), 0xFFE0A35A.toInt())
            val br = tile * 0.4f
            ink.disc(c, x, y, br + dp(1.5f), Pal.INK)
            ink.disc(c, x, y, br, 0xFF2B2B33.toInt())
            ink.disc(c, x - br * 0.3f, y - br * 0.3f, br * 0.28f, 0xFF7C7F8A.toInt())
            val spark = if ((left / (if (left < 20) 2 else 5)) % 2 == 0) 0xFFE6CF7A.toInt() else 0xFFC9652F.toInt()
            ink.disc(c, x + br * 0.6f, y - br * 1.05f, br * 0.3f, spark)
        }
    }

    // inferno dragon: a beam to the unit / tower it burns, thicker and hotter with every stage
    private fun drawBeams(c: Canvas) {
        for (i in 0 until n) {
            val u = pool[i]
            if (u.beam == 0 || u.hidden) continue
            val sx = u.x
            val sy = u.y - (if (u.fly) u.rad * 0.5f else 0f)
            val flick = 0.85f + 0.15f * sin(now * 0.04f + i)
            val outer = when (u.beam) {
                1 -> 0xFFD08A3C.toInt()
                2 -> 0xFFC7643A.toInt()
                else -> 0xFFB85D52.toInt()
            }
            ink.line.strokeCap = Paint.Cap.ROUND
            ink.line.color = Pal.alpha(outer, 0.35f)
            ink.line.strokeWidth = dp(4f + u.beam * 2.5f) * flick
            c.drawLine(sx, sy, u.btx, u.bty, ink.line)
            ink.line.color = outer
            ink.line.strokeWidth = dp(2f + u.beam * 1.5f) * flick
            c.drawLine(sx, sy, u.btx, u.bty, ink.line)
            ink.line.color = 0xFFE8DC8E.toInt()
            ink.line.strokeWidth = dp(0.8f + u.beam * 0.6f)
            c.drawLine(sx, sy, u.btx, u.bty, ink.line)
            ink.disc(c, u.btx, u.bty, dp(3f + u.beam * 1.5f) * flick, Pal.alpha(outer, 0.8f))
            ink.disc(c, u.btx, u.bty, dp(1.5f + u.beam * 0.8f), 0xFFF0EBC8.toInt())
        }
    }

    private fun nearKing(x: Float, y: Float): Boolean {
        for (k in 0 until towerN) {
            val t = towers[k]
            if (t.king && abs(t.x - x) < t.half * 1.6f && abs(t.y - y) < t.half * 1.6f) return true
        }
        return false
    }

    private fun drawAxes(c: Canvas) {
        // same speed as the simulation's shot (550 tiles per minute * 4/3 per 50 ms tick)
        val v = 733f / 1600f * tile / 50f
        val it = axes.iterator()
        while (it.hasNext()) {
            val a = it.next()
            val over = tile * 1.6f
            val far = a.dist + over
            val outT = far / v
            val waitT = 160f
            val t = (now - a.born).toFloat()
            val owner = byId(a.owner)
            val hx = owner?.x ?: a.ox
            val hy = owner?.y ?: a.oy
            val fx0 = a.ox + a.dx * far
            val fy0 = a.oy + a.dy * far
            val backD = hypot(fx0 - hx, fy0 - hy)
            val backT = backD / (v * 1.15f)
            if (t > outT + waitT + backT || (t > outT + waitT && owner == null)) {
                it.remove()
                continue
            }
            val x: Float
            val y: Float
            if (t < outT) {
                x = a.ox + a.dx * v * t
                y = a.oy + a.dy * v * t
            } else if (t < outT + waitT) {
                x = fx0
                y = fy0
            } else {
                val k = easeIn((t - outT - waitT) / backT).coerceIn(0f, 1f)
                x = lerp(fx0, hx, k)
                y = lerp(fy0, hy, k)
            }
            // it spins while it flies and hangs still for a moment on the far side
            val turn = (min(t, outT) + max(0f, t - outT - waitT)) * 0.9f
            execAxe(c, x, y, turn)
        }
    }

    /** the executioner's axe in flight: the twin-blade axe, spinning about its middle */
    private fun execAxe(c: Canvas, x: Float, y: Float, turn: Float) {
        val l = tile * 0.85f
        c.save()
        c.translate(x, y)
        c.rotate(deg(turn))
        c.translate(-l * 0.25f, 0f)
        twinAxe(c, l)
        c.restore()
    }

    /** along +x: a haft with TWO blades at one end, back to back (executioner, valkyrie, night witch) */
    private fun twinAxe(c: Canvas, l: Float) {
        val w = max(dp(1.4f), l * 0.07f)
        ink.line.strokeWidth = w * 2.4f + dp(1.5f)
        ink.line.color = Pal.INK
        c.drawLine(-l * 0.3f, 0f, l * 0.72f, 0f, ink.line)
        ink.line.strokeWidth = w * 2.4f
        ink.line.color = 0xFF9A6A3A.toInt()
        c.drawLine(-l * 0.3f, 0f, l * 0.72f, 0f, ink.line)
        for (sd in intArrayOf(-1, 1)) {
            path.reset()
            path.moveTo(l * 0.56f, sd * l * 0.05f)
            path.lineTo(l * 0.5f, sd * l * 0.4f)
            path.quadTo(l * 0.74f, sd * l * 0.72f, l * 0.98f, sd * l * 0.4f)
            path.lineTo(l * 0.86f, sd * l * 0.05f)
            path.close()
            ink.fill.shader = null
            ink.fill.color = Pal.STEEL
            c.drawPath(path, ink.fill)
            ink.line.strokeWidth = w
            ink.line.color = Pal.INK
            c.drawPath(path, ink.line)
        }
        rect.set(l * 0.54f, -l * 0.08f, l * 0.88f, l * 0.08f)
        ink.slab(c, rect, l * 0.03f, Pal.STEEL_D, 0xFF5F6670.toInt(), dp(1.3f))
    }

    /** the princess: a handful of burning arrows flying together */
    private fun fireArrows(c: Canvas, x: Float, y: Float, ox: Float, oy: Float, tx: Float, ty: Float) {
        val dx = tx - ox
        val dy = ty - oy
        val d = hypot(dx, dy)
        if (d < 1f) return
        val ux = dx / d
        val uy = dy / d
        val px = -uy
        val py = ux
        for (k in 0 until 5) {
            val off = (k - 2) * tile * 0.17f
            val lag = (abs(k - 2) * 0.2f + (k % 2) * 0.09f) * tile
            val hx = x - ux * lag + px * off
            val hy = y - uy * lag + py * off
            val len = tile * 0.6f
            val flick = 0.8f + 0.3f * sin(now * 0.03f + k * 1.7f)
            ink.line.strokeCap = Paint.Cap.ROUND
            ink.line.strokeWidth = dp(4f) * flick
            ink.line.color = 0x66D9793A
            c.drawLine(hx - ux * len * 1.5f, hy - uy * len * 1.5f, hx, hy, ink.line)
            ink.line.strokeWidth = dp(1.7f)
            ink.line.color = 0xFF5A3A20.toInt()
            c.drawLine(hx - ux * len, hy - uy * len, hx, hy, ink.line)
            ink.disc(c, hx + ux * tile * 0.04f, hy + uy * tile * 0.04f, dp(3.2f) * flick, 0xFFD9793A.toInt())
            ink.disc(c, hx + ux * tile * 0.05f, hy + uy * tile * 0.05f, dp(1.7f) * flick, 0xFFEBCB8C.toInt())
        }
    }

    private fun drawShots(c: Canvas) {
        for (i in 0 until Native.shotCount()) {
            val x = wx(Native.shot(i, 0))
            val y = wy(Native.shot(i, 1))
            val team = Native.shot(i, 2)
            val card = Native.shot(i, 4)
            val ox = wx(Native.shot(i, 5))
            val oy = wy(Native.shot(i, 6))
            val tx = wx(Native.shot(i, 7))
            val ty = wy(Native.shot(i, 8))
            if (Native.shot(i, 9) == 0 && card in 0 until cardN && idOf(card) == "princess") {
                fireArrows(c, x, y, ox, oy, tx, ty)
                continue
            }
            val style = when {
                Native.shot(i, 9) == 0 && card in 0 until cardN && idOf(card) == "executioner" -> ShotArt.NONE
                Native.shot(i, 9) == 1 -> if (nearKing(ox, oy)) ShotArt.KING else ShotArt.TOWER
                Native.shot(i, 3) == 1 -> ShotArt.ICE
                card in 0 until cardN && shotStyle[card] != ShotArt.NONE -> shotStyle[card]
                else -> ShotArt.EMBER
            }
            shotArt.draw(c, style, x, y, ox, oy, tx, ty, team)
        }
    }

    // the lightning spell: a bolt from the king tower to where it lands, with the area marked on the ground
    private fun drawSpells(c: Canvas) {
        for (i in 0 until min(Native.projectileCount(), 16)) {
            val x = wx(Native.projectile(i, 0))
            val y = wy(Native.projectile(i, 1))
            val ox = wx(Native.projectile(i, 4))
            val oy = wy(Native.projectile(i, 5))
            val tx = wx(Native.projectile(i, 6))
            val ty = wy(Native.projectile(i, 7))
            val area = if (idOf(Native.projectile(i, 3)) == "zap") tile * 2.5f else tile * 2f
            val pulse = 0.5f + 0.5f * sin(now * 0.02f)
            ink.disc(c, tx, ty, area, Pal.alpha(0xFFA9D3E8.toInt(), 0.12f + 0.08f * pulse))
            ink.ring(c, tx, ty, area, dp(2f), Pal.alpha(0xFFCFE8F2.toInt(), 0.5f + 0.3f * pulse))
            val dx = x - ox
            val dy = y - oy
            val d = hypot(dx, dy)
            if (d > 1f) {
                val nx = -dy / d
                val ny = dx / d
                val seg = max(3, (d / (tile * 0.5f)).toInt())
                val frame = (now / 50L).toInt()
                path.reset()
                path.moveTo(ox, oy)
                for (k in 1 until seg) {
                    val f = k / seg.toFloat()
                    val j = (noise(frame * 31 + k + i * 7) - 0.5f) * tile * 0.6f
                    path.lineTo(ox + dx * f + nx * j, oy + dy * f + ny * j)
                }
                path.lineTo(x, y)
                ink.line.strokeWidth = dp(6f)
                ink.line.color = 0x66A9D3E8
                c.drawPath(path, ink.line)
                ink.line.strokeWidth = dp(2f)
                ink.line.color = 0xFFFFFFFF.toInt()
                c.drawPath(path, ink.line)
            }
            ink.disc(c, x, y, tile * 0.4f, Pal.alpha(0xFFCFE8F2.toInt(), 0.5f))
            ink.disc(c, x, y, tile * 0.22f, 0xFFF0EBC8.toInt())
            ink.disc(c, x, y, tile * 0.1f, 0xFFFFFFFF.toInt())
        }
    }
}
