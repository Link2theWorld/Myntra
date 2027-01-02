package com.follow.clash.service

import com.follow.clash.service.models.VpnOptions
import com.follow.clash.service.models.runsLike
import java.util.concurrent.ExecutionException
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import kotlin.concurrent.thread

enum class StartResult {
    RUNNING,

    /** The new options could not be had, and the run goes on with the ones it has. */
    KEPT,

    /** The Core serves no TUN, and the one that stays up holds traffic back. */
    HELD,

    TAKEN_OVER,
    FAILED,
}

internal interface TunHandle {
    fun share(): Int

    fun close()
}

internal interface TunnelHost {
    /** Replaces the TUN in use without a gap; null once the system refuses this app. */
    fun establish(options: VpnOptions): TunHandle?

    fun serve(fd: Int, options: VpnOptions): Boolean

    fun stopServing()

    fun log(message: String)
}

/** Has a TUN open from the first start until [stop]: without one, traffic leaves directly. */
internal class TunnelKeeper(
    private val host: TunnelHost,
    private val establishTimeoutMillis: Long = 5_000,
) {
    private class Tunnel(val handle: TunHandle, val options: VpnOptions) {
        var served = false
    }

    private val lock = Any()
    private var current: Tunnel? = null
    private var round = 0

    fun start(options: VpnOptions): StartResult {
        val (asked, previous) = synchronized(lock) { round to current }
        if (previous?.served == true && previous.options.runsLike(options)) {
            return StartResult.RUNNING
        }
        val result = swap(options, asked)
        if (result != StartResult.HELD) {
            return result
        }
        return when {
            previous == null -> StartResult.FAILED
            !previous.served -> StartResult.HELD
            else -> swap(previous.options, asked).let {
                if (it == StartResult.RUNNING) StartResult.KEPT else it
            }
        }
    }

    fun stop() {
        synchronized(lock) {
            round++
            val tunnel = current ?: return
            current = null
            try {
                host.stopServing()
            } finally {
                tunnel.handle.close()
            }
        }
    }

    private fun swap(options: VpnOptions, asked: Int): StartResult {
        val opened = open(options, asked)
        return synchronized(lock) {
            val handle = opened.getOrElse { error ->
                host.log("Unable to establish the VPN: $error")
                return when (current?.served) {
                    null -> StartResult.FAILED
                    true -> StartResult.KEPT
                    false -> StartResult.HELD
                }
            } ?: return StartResult.TAKEN_OVER
            if (asked != round) {
                handle.close()
                return StartResult.FAILED
            }
            if (adopt(handle, options)) StartResult.RUNNING else StartResult.HELD
        }
    }

    private fun adopt(handle: TunHandle, options: VpnOptions): Boolean {
        val previous = current
        val next = Tunnel(handle, options)
        current = next
        next.served = serve(next) || serve(next)
        previous?.handle?.close()
        return next.served
    }

    private fun serve(tunnel: Tunnel): Boolean = try {
        host.serve(tunnel.handle.share(), tunnel.options).also { served ->
            if (!served) host.log("Core rejected the tun file descriptor")
        }
    } catch (error: Exception) {
        host.log("Unable to hand the tun to the Core: $error")
        false
    }

    private fun open(options: VpnOptions, asked: Int): Result<TunHandle?> {
        val task = FutureTask { host.establish(options) }
        thread(name = "tun-establish") { task.run() }
        return try {
            Result.success(task.get(establishTimeoutMillis, TimeUnit.MILLISECONDS))
        } catch (error: TimeoutException) {
            adoptLate(task, options, asked)
            Result.failure(error)
        } catch (error: ExecutionException) {
            Result.failure(error.cause ?: error)
        }
    }

    // By the time a late TUN is here it has the system's routes, so closing it
    // would leave the run without any.
    private fun adoptLate(task: FutureTask<TunHandle?>, options: VpnOptions, asked: Int) {
        thread(name = "tun-establish-late") {
            val handle = runCatching(task::get).getOrNull() ?: return@thread
            synchronized(lock) {
                if (asked == round && current != null) adopt(handle, options) else handle.close()
            }
        }
    }
}
