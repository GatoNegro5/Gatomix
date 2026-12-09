package com.gatonegro5.gatomix

import android.app.ActivityManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.IBinder
import android.os.Process

/**
 * 3.2.58: guardian del cierre explicito (deslizar GatoMix en Recientes).
 *
 * Antes el proceso seguia vivo por el servicio de medios: la cancion seguia
 * sonando y, si el motor se colgaba al apagarse, Android mostraba
 * "GatoMix no responde". Al quitar la tarea, Dart calla y guarda
 * (runAppCloseSequence, < 3 s) y este guardian, en un hilo aparte (no
 * depende del hilo principal), termina el proceso a los 3 s si no se volvio
 * a abrir GatoMix. Home/Atras no quitan la tarea: la musica sigue.
 */
object CloseWatchdog {
    const val GRACE_MS = 3000L

    fun shouldKill(liveTasks: Int): Boolean = liveTasks == 0

    fun arm(
        graceMs: Long,
        liveTasks: () -> Int,
        kill: () -> Unit,
        sleep: (Long) -> Unit = { Thread.sleep(it) },
        start: (Runnable) -> Unit = { r ->
            Thread(r, "gatomix-close-watch").apply { isDaemon = true }.start()
        },
    ) {
        start(Runnable {
            try {
                sleep(graceMs)
            } catch (_: InterruptedException) {
                return@Runnable
            }
            val n = try {
                liveTasks()
            } catch (_: Throwable) {
                0
            }
            if (shouldKill(n)) kill()
        })
    }
}

class CloseWatchService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int =
        START_NOT_STICKY

    override fun onTaskRemoved(rootIntent: Intent?) {
        val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        CloseWatchdog.arm(
            graceMs = CloseWatchdog.GRACE_MS,
            liveTasks = { am.appTasks.size },
            kill = { Process.killProcess(Process.myPid()) },
        )
        super.onTaskRemoved(rootIntent)
    }
}
