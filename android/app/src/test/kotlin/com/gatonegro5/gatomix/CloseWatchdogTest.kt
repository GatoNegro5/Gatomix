package com.gatonegro5.gatomix

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

// 3.2.58: cerrar GatoMix desde Recientes termina el proceso (la musica no
// sigue) salvo que se haya vuelto a abrir dentro del margen.
class CloseWatchdogTest {
    @Test
    fun terminaElProcesoSiNoQuedaTarea() {
        var killed = false
        var slept = -1L
        CloseWatchdog.arm(
            graceMs = CloseWatchdog.GRACE_MS,
            liveTasks = { 0 },
            kill = { killed = true },
            sleep = { slept = it },
            start = { it.run() },
        )
        assertTrue(killed)
        assertEquals(CloseWatchdog.GRACE_MS, slept)
    }

    @Test
    fun noTerminaSiSeVolvioAAbrir() {
        var killed = false
        CloseWatchdog.arm(3000L, { 1 }, { killed = true }, { }, { it.run() })
        assertFalse(killed)
    }

    @Test
    fun interrumpidoNoTermina() {
        var killed = false
        CloseWatchdog.arm(
            3000L,
            { 0 },
            { killed = true },
            { throw InterruptedException() },
            { it.run() },
        )
        assertFalse(killed)
    }

    @Test
    fun siNoSePuedeLeerLaTareaIgualCierra() {
        var killed = false
        CloseWatchdog.arm(3000L, { throw SecurityException() }, { killed = true }, { }, { it.run() })
        assertTrue(killed)
    }

    @Test
    fun margenCabeAntesDelAnrYDespuesDeDart() {
        // Dart: 3 pasos x 900 ms = 2,7 s; ANR de servicio: 20 s.
        assertTrue(CloseWatchdog.GRACE_MS in 2800L..5000L)
    }
}
