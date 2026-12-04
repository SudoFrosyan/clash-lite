package fol.royale

import android.view.View
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * Client of the lobby server (zig/server.zig): nick, list of players, challenges, mirror draft, a match.
 * Only moves bytes and keeps the state of the lobby: the match itself is zig/net.zig (mode "through the server"),
 * the server's cards (FC 24) are fed to Native.netFeed as the packet FC 00, and the cards of this phone
 * (Native.netTx, FC 00) go out as FC 14. Everything here runs on the UI thread, the sockets have their own threads.
 *
 * Wire format: see the header of server.zig.
 */
object Lobby {
    const val PORT = 7777

    class Peer(val id: Int, val busy: Boolean, val nick: String)
    class Ask(val id: Int, val mode: Int, val nick: String)

    enum class St { OFF, CONNECTING, LOBBY, ASKING, DRAFT, PLAYING }

    @Volatile private var gen = 0
    private var sock: Socket? = null
    private val out = LinkedBlockingQueue<ByteArray>()

    var st = St.OFF
        private set
    var peers: List<Peer> = emptyList()
        private set
    /** somebody challenges you (a window with NO / YES) */
    var ask: Ask? = null
        private set
    /** a short line for the screen: "declined", "busy" ... (taken once with takeInfo) */
    private var info = ""
    fun takeInfo(): String {
        val s = info
        info = ""
        return s
    }

    // mirror draft
    var draftSpecial = false
        private set
    var draftRound = 0
        private set
    var draftMine = false
        private set
    var draftSlot = 0xFF
        private set
    var offerA = -1
        private set
    var offerB = -1
        private set
    val draftDeck = IntArray(8) { -1 }
    var draftAt = 0L
        private set

    /** your own deck (8 kinds) or null for a random one; set by the screen before connecting and when it changes */
    var myDeck: IntArray? = null

    /** the screen reacts to these (they run on the UI thread) */
    var onStart: (Boolean) -> Unit = {}
    var onEnd: (Int) -> Unit = {}
    var onLost: () -> Unit = {}

    // ---------------------------------------------------------------- connection

    fun connect(host: String, port: Int, nick: String, ui: View, onConnected: () -> Unit, onFail: () -> Unit) {
        close()
        val g = gen
        st = St.CONNECTING
        Thread {
            try {
                val s = Socket()
                s.connect(InetSocketAddress(host, port), 4000)
                s.tcpNoDelay = true
                if (g != gen) {
                    s.close()
                    return@Thread
                }
                sock = s
                ui.post {
                    if (g == gen) {
                        hello(nick)
                        sendDeck()
                        onConnected()
                    }
                }
                writer(s, g)
                reader(s, ui, g)
            } catch (e: Exception) {
                ui.post { if (g == gen) { st = St.OFF; onFail() } }
            }
        }.start()
    }

    private fun writer(s: Socket, g: Int) {
        Thread {
            try {
                val os = s.getOutputStream()
                while (g == gen) {
                    val first = out.poll(200, TimeUnit.MILLISECONDS) ?: continue
                    os.write(first)
                    while (true) os.write(out.poll() ?: break)
                    os.flush()
                }
            } catch (e: Exception) {
            }
        }.start()
    }

    private fun reader(s: Socket, ui: View, g: Int) {
        try {
            val inp = s.getInputStream()
            val chunk = ByteArray(1024)
            while (g == gen) {
                val n = inp.read(chunk)
                if (n < 0) break
                val copy = chunk.copyOf(n)
                ui.post { if (g == gen) for (b in copy) feed(b.toInt() and 0xFF) }
            }
        } catch (e: Exception) {
        }
        ui.post { if (g == gen) { st = St.OFF; onLost() } }
    }

    fun close() {
        gen++
        try { sock?.close() } catch (e: Exception) {}
        sock = null
        out.clear()
        st = St.OFF
        peers = emptyList()
        ask = null
        txN = 0
        rxN = 0
    }

    private fun send(vararg b: Int) {
        out.offer(ByteArray(b.size) { b[it].toByte() })
    }

    // ---------------------------------------------------------------- what this phone says

    private fun hello(nick: String) {
        var n = nick.trim()
        if (n.isEmpty()) n = "Игрок"
        var bytes = n.toByteArray(Charsets.UTF_8)
        while (bytes.size > 24) {
            n = n.dropLast(1)
            bytes = n.toByteArray(Charsets.UTF_8)
        }
        // control characters are not allowed
        val clean = bytes.filter { (it.toInt() and 0xFF) >= 0x20 && it.toInt() != 0x7F }.toByteArray()
        val b = if (clean.isEmpty()) "Player".toByteArray() else clean
        out.offer(byteArrayOf(0xFC.toByte(), 0x10, b.size.toByte()) + b)
    }

    /** DECK (8 kinds) or DECK_RANDOM; the server keeps it until the next one (not changed during a match) */
    fun sendDeck() {
        val d = myDeck
        if (d != null && d.size == 8 && d.all { it >= 0 }) {
            out.offer(byteArrayOf(0xFC.toByte(), 0x17) + ByteArray(8) { d[it].toByte() })
        } else {
            send(0xFC, 0x18)
        }
    }

    fun refresh() = send(0xFC, 0x11)

    /** mode 0 plain fight with your decks, 1 mirror, 2 mirror with an evolution and a hero */
    fun challenge(id: Int, mode: Int) {
        if (st != St.LOBBY) return
        sendDeck()
        send(0xFC, 0x19, id and 0xFF, (id shr 8) and 0xFF, mode)
        st = St.ASKING
    }

    fun cancel() {
        if (st == St.ASKING) {
            send(0xFC, 0x15)
            st = St.LOBBY
        }
    }

    fun answer(yes: Boolean) {
        if (ask == null) return
        sendDeck()
        send(0xFC, 0x13, if (yes) 1 else 0)
        ask = null
    }

    fun pick(i: Int) {
        if (st == St.DRAFT && draftMine) {
            send(0xFC, 0x1A, i)
            draftMine = false // until the server says whose round is next
        }
    }

    /** leave a draft or a match (a match left counts as lost) */
    fun leave() {
        if (st == St.DRAFT || st == St.PLAYING) {
            send(0xFC, 0x16)
            st = St.LOBBY
        }
    }

    // the cards of this phone: net.zig puts FC 00 kind x y tick(4) = 9 bytes into Native.netTx, the server wants FC 14
    private val tx = ByteArray(9)
    private var txN = 0

    /** every frame while a match through the server runs */
    fun pump() {
        while (true) {
            val b = Native.netTx()
            if (b < 0) break
            tx[txN++] = b.toByte()
            if (txN == 9) {
                tx[1] = 0x14
                out.offer(tx.copyOf())
                txN = 0
            }
        }
    }

    // ---------------------------------------------------------------- what the server says

    private val rx = ByteArray(4096)
    private var rxN = 0

    private fun u(i: Int) = rx[i].toInt() and 0xFF

    /** length of the packet at the start of rx; 0 = not complete yet, -1 = not a packet */
    private fun packetLen(): Int {
        if (rxN < 1 || u(0) != 0xFC) return -1
        if (rxN < 2) return 0
        return when (u(1)) {
            0x20 -> listLen()
            0x21 -> if (rxN < 5) 0 else 5 + u(4)
            0x22 -> 3
            0x23 -> 11
            0x24 -> 9
            0x25 -> 4
            0x27 -> 3
            0x29 -> 2
            0x2A -> if (rxN < 6) 0 else 6 + u(5)
            0x2B -> 7
            0x2C -> 10
            0x2D -> 19
            0x2E -> 4
            else -> -1
        }
    }

    private fun listLen(): Int {
        if (rxN < 3) return 0
        var p = 3
        for (i in 0 until u(2)) {
            if (rxN < p + 4) return 0
            p += 4 + u(p + 3)
        }
        return if (rxN >= p) p else 0
    }

    private fun feed(b: Int) {
        if (rxN == rx.size) {
            protocolError()
            return
        }
        rx[rxN++] = b.toByte()
        while (rxN > 0) {
            val need = packetLen()
            if (need < 0) {
                protocolError()
                return
            }
            if (need == 0 || rxN < need) return
            handle()
            // handle() may have closed everything (rxN = 0)
            if (rxN < need) {
                rxN = 0
                return
            }
            System.arraycopy(rx, need, rx, 0, rxN - need)
            rxN -= need
        }
    }

    private fun protocolError() {
        close()
        info = "Ошибка протокола"
        onLost()
    }

    private fun str(from: Int, n: Int) = String(rx, from, n, Charsets.UTF_8)

    private fun handle() {
        when (u(1)) {
            0x20 -> {
                val list = ArrayList<Peer>()
                var p = 3
                for (i in 0 until u(2)) {
                    val id = u(p) or (u(p + 1) shl 8)
                    val n = u(p + 3)
                    list.add(Peer(id, u(p + 2) != 0, str(p + 4, n)))
                    p += 4 + n
                }
                peers = list
                if (st == St.CONNECTING) st = St.LOBBY
            }
            0x21 -> ask = Ask(u(2) or (u(3) shl 8), 0, str(5, u(4)))
            0x2A -> ask = Ask(u(3) or (u(4) shl 8), u(2), str(6, u(5)))
            0x29 -> ask = null
            0x22 -> {
                info = when (u(2)) {
                    0 -> "Отказ"
                    1 -> "Игрок недоступен"
                    2 -> "Нет ответа"
                    3 -> "Сервер занят"
                    else -> "Не получилось"
                }
                if (st == St.ASKING) st = St.LOBBY
            }
            0x2E -> {
                draftSpecial = u(3) == 1
                draftRound = 0
                draftMine = false
                offerA = -1
                offerB = -1
                draftSlot = 0xFF
                draftDeck.fill(-1)
                draftAt = System.currentTimeMillis()
                ask = null
                st = St.DRAFT
            }
            0x2B -> {
                draftRound = u(2)
                draftMine = u(3) == 1
                draftSlot = u(4)
                offerA = if (u(5) == 0xFF) -1 else u(5)
                offerB = if (u(6) == 0xFF) -1 else u(6)
                draftAt = System.currentTimeMillis()
            }
            0x2C -> for (i in 0 until 8) draftDeck[i] = if (u(2 + i) == 0xFF) -1 else u(2 + i)
            0x23 -> {
                // friendly fight: your own deck (or a random one, dealt from the seed) and the seed
                val team = u(2)
                var seed = 0L
                for (k in 0 until 8) seed = seed or (u(3 + k).toLong() shl (8 * k))
                stageDeck(myDeck)
                Native.netServer(team, seed, 0)
                begin(false)
            }
            0x2D -> {
                // mirror: the same 8 cards and the same seed for both
                val team = u(2)
                var seed = 0L
                for (k in 0 until 8) seed = seed or (u(3 + k).toLong() shl (8 * k))
                stageDeck(IntArray(8) { u(11 + it) })
                Native.netServer(team, seed, 1)
                begin(true)
            }
            0x24 -> {
                if (st == St.PLAYING) {
                    Native.netFeed(0xFC)
                    Native.netFeed(0x00)
                    for (k in 2 until 9) Native.netFeed(u(k))
                }
            }
            // reason 10 = the ability button of a champion was refused, the others are cards
            0x25 -> if (st == St.PLAYING) { if (u(2) == 10) Native.netRejectAbility(u(3)) else Native.netReject(u(3)) }
            0x27 -> {
                val code = u(2)
                if (st == St.PLAYING || st == St.DRAFT) st = St.LOBBY
                onEnd(code)
            }
        }
    }

    private fun begin(mirror: Boolean) {
        txN = 0
        st = St.PLAYING
        onStart(mirror)
    }

    private fun stageDeck(d: IntArray?) {
        Native.netDeckClear()
        if (d != null && d.size == 8) {
            for (i in 0 until 8) if (d[i] >= 0) Native.netDeckPut(i, d[i])
        }
    }
}
