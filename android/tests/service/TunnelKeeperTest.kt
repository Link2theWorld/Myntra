package com.follow.clash.service

import com.follow.clash.common.AccessControlMode
import com.follow.clash.service.models.AccessControlProps
import com.follow.clash.service.models.VpnOptions
import com.follow.clash.service.models.runsLike
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

private val base = VpnOptions(
    enable = true,
    port = 7890,
    ipv6 = false,
    dnsHijacking = false,
    accessControlProps = AccessControlProps(
        enable = true,
        mode = AccessControlMode.REJECT_SELECTED,
        acceptList = emptyList(),
        rejectList = listOf("a.b", "c.d"),
    ),
    systemProxy = false,
    bypassDomain = emptyList(),
    stack = "gvisor",
    routeAddress = listOf("0.0.0.0/1", "128.0.0.0/1"),
)
private val changed = base.copy(ipv6 = true)

/** Writes down what happens in order, and checks that a phone in a run is never without a TUN. */
private class FakeTunnels : TunnelHost {
    private inner class Tun(val name: Int) : TunHandle {
        override fun share(): Int = name

        override fun close() {
            steps += "close $name"
            open -= name
            // The system drops the interface it has replaced by itself; the newest is the one in use.
            if (!stopped) check(newest in open) { "no TUN is left: $steps" }
        }
    }

    val steps: MutableList<String> = java.util.Collections.synchronizedList(mutableListOf())
    val open: MutableSet<Int> = java.util.Collections.synchronizedSet(mutableSetOf())
    val serving = mutableListOf<VpnOptions>()
    var newest = 0
    var stopped = false
    var establish: (VpnOptions) -> Boolean = { true }
    var takenOver = false
    var coreTakes: (VpnOptions) -> Boolean = { true }

    override fun establish(options: VpnOptions): TunHandle? {
        if (!establish.invoke(options)) error("cannot be built")
        if (takenOver) return null
        newest++
        open += newest
        steps += "open $newest"
        return Tun(newest)
    }

    override fun serve(fd: Int, options: VpnOptions): Boolean {
        steps += "serve $fd"
        return coreTakes(options).also { if (it) serving += options }
    }

    override fun stopServing() {
        steps += "stop"
        stopped = true
    }

    override fun log(message: String) = Unit
}

class TunnelKeeperTest {
    private val tunnels = FakeTunnels()
    private val keeper = TunnelKeeper(tunnels, establishTimeoutMillis = 200)

    @Test
    fun `new settings open the new TUN and hand it over before the old one closes`() {
        assertEquals(StartResult.RUNNING, keeper.start(base))
        assertEquals(StartResult.RUNNING, keeper.start(changed))

        assertEquals(listOf("open 1", "serve 1", "open 2", "serve 2", "close 1"), tunnels.steps)
    }

    @Test
    fun `settings that come to the same thing touch nothing`() {
        keeper.start(base)
        val access = base.accessControlProps
        val same = base.copy(
            port = 7891,
            bypassDomain = listOf("example.test"),
            routeAddress = base.routeAddress.reversed(),
            accessControlProps = access.copy(
                acceptList = listOf("unused"),
                rejectList = access.rejectList.reversed(),
            ),
        )

        assertTrue(base.runsLike(same))
        assertFalse(base.runsLike(base.copy(systemProxy = true)))
        assertEquals(StartResult.RUNNING, keeper.start(same))
        assertEquals(listOf("open 1", "serve 1"), tunnels.steps)
    }

    @Test
    fun `a TUN that cannot be built leaves the run on the one it has`() {
        keeper.start(base)
        tunnels.establish = { false }

        assertEquals(StartResult.KEPT, keeper.start(changed))

        assertEquals(setOf(1), tunnels.open)
        assertEquals(listOf("open 1", "serve 1"), tunnels.steps)
    }

    @Test
    fun `settings the Core refuses go back to the old ones on a TUN of their own`() {
        keeper.start(base)
        tunnels.coreTakes = { it == base }

        assertEquals(StartResult.KEPT, keeper.start(changed))

        assertEquals(listOf(base, base), tunnels.serving)
        assertEquals(
            listOf("open 1", "serve 1", "open 2", "serve 2", "serve 2", "close 1", "open 3", "serve 3", "close 2"),
            tunnels.steps,
        )
    }

    @Test
    fun `a Core that takes nothing leaves a TUN open to hold traffic back`() {
        keeper.start(base)
        tunnels.coreTakes = { false }

        assertEquals(StartResult.HELD, keeper.start(changed))
        assertEquals(1, tunnels.open.size)

        tunnels.establish = { false }
        assertEquals(StartResult.HELD, keeper.start(changed))
        assertEquals(1, tunnels.open.size)

        tunnels.establish = { true }
        tunnels.coreTakes = { true }
        assertEquals(StartResult.RUNNING, keeper.start(changed))
        assertEquals(1, tunnels.open.size)
    }

    @Test
    fun `another VPN app in charge is told apart from a failure`() {
        keeper.start(base)
        tunnels.takenOver = true

        assertEquals(StartResult.TAKEN_OVER, keeper.start(changed))
    }

    @Test
    fun `a first start that fails holds nothing once stopped`() {
        tunnels.coreTakes = { false }

        assertEquals(StartResult.FAILED, keeper.start(base))
        keeper.stop()

        assertTrue(tunnels.open.isEmpty())
    }

    @Test
    fun `a stop in the middle of a change closes both`() {
        keeper.start(base)
        tunnels.establish = {
            keeper.stop()
            true
        }

        keeper.start(changed)

        assertTrue(tunnels.open.isEmpty())
        assertEquals(listOf(base), tunnels.serving)
    }

    @Test
    fun `a system that hangs is given up on, and its late TUN still serves the run`() {
        keeper.start(base)
        val release = CountDownLatch(1)
        tunnels.establish = { release.await(10, TimeUnit.SECONDS) }

        assertEquals(StartResult.KEPT, keeper.start(changed))
        assertEquals(setOf(1), tunnels.open)

        release.countDown()
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (tunnels.open != setOf(2) && System.nanoTime() < deadline) Thread.sleep(5)
        assertEquals(setOf(2), tunnels.open)
        assertEquals(listOf(base, changed), tunnels.serving)
    }
}
