package com.example.clash

import android.view.View
import java.io.ByteArrayOutputStream
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * Plain TCP between two phones. Only moves bytes: what they mean is in zig/net.zig.
 * Received bytes are posted to the UI thread (Native.netFeed must run on the thread of Native.step),
 * bytes to send are collected by pump() on the UI thread. Callbacks run on the UI thread, and not at all
 * after close() (gen changes).
 */
object Net {
    const val PORT = 7777
    private var sock: Socket? = null
    private var server: ServerSocket? = null
    private val out = LinkedBlockingQueue<Int>()
    @Volatile private var gen = 0

    fun localIp(): String = try {
        NetworkInterface.getNetworkInterfaces().toList().flatMap { it.inetAddresses.toList() }
            .firstOrNull { it is Inet4Address && !it.isLoopbackAddress }?.hostAddress ?: "?"
    } catch (e: Exception) {
        "?"
    }

    /** waits for one client; onConnected -> call Native.host() */
    fun host(ui: View, onConnected: () -> Unit, onFail: () -> Unit, onLost: () -> Unit) {
        close()
        val g = gen
        Thread {
            try {
                val ss = ServerSocket()
                ss.reuseAddress = true
                ss.bind(InetSocketAddress(PORT))
                server = ss
                val s = ss.accept()
                ss.close()
                if (g != gen) { s.close(); return@Thread }
                ui.post { if (g == gen) onConnected() }
                run(s, ui, g, onLost)
            } catch (e: Exception) {
                ui.post { if (g == gen) onFail() }
            }
        }.start()
    }

    /** onConnected -> call Native.netJoin(); onFail = nobody there */
    fun join(ip: String, ui: View, onConnected: () -> Unit, onFail: () -> Unit, onLost: () -> Unit) {
        close()
        val g = gen
        Thread {
            try {
                val s = Socket()
                s.connect(InetSocketAddress(ip, PORT), 3000)
                if (g != gen) { s.close(); return@Thread }
                ui.post { if (g == gen) onConnected() }
                run(s, ui, g, onLost)
            } catch (e: Exception) {
                ui.post { if (g == gen) onFail() }
            }
        }.start()
    }

    private fun run(s: Socket, ui: View, g: Int, onLost: () -> Unit) {
        s.tcpNoDelay = true
        sock = s
        Thread {
            try {
                val os = s.getOutputStream()
                while (g == gen) {
                    val first = out.poll(200, TimeUnit.MILLISECONDS) ?: continue
                    val buf = ByteArrayOutputStream()
                    buf.write(first)
                    while (true) buf.write(out.poll() ?: break)
                    os.write(buf.toByteArray())
                    os.flush()
                }
            } catch (e: Exception) {
            }
        }.start()
        try {
            val inp = s.getInputStream()
            while (g == gen) {
                val b = inp.read()
                if (b < 0) break
                ui.post { if (g == gen) Native.netFeed(b) }
            }
        } catch (e: Exception) {
        }
        ui.post { if (g == gen) onLost() }
    }

    /** UI thread, every frame: bytes the core wants to send */
    fun pump() {
        while (true) {
            val b = Native.netTx()
            if (b < 0) break
            out.offer(b)
        }
    }

    fun close() {
        gen++
        try { sock?.close() } catch (e: Exception) {}
        try { server?.close() } catch (e: Exception) {}
        sock = null
        server = null
        out.clear()
    }
}
