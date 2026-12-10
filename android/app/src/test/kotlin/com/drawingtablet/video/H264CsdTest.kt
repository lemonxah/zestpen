package com.drawingtablet.video

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertNull
import org.junit.Test

class H264CsdTest {
    private val sps = byteArrayOf(0x67, 0x42, 0x00, 0x1f, 0x11)
    private val pps = byteArrayOf(0x68, 0x4a, 0x22)
    private val idr = byteArrayOf(0x65, 0x11, 0x22, 0x33, 0x44)
    private val aud = byteArrayOf(0x09, 0x10)
    private val long = byteArrayOf(0, 0, 0, 1)
    private val short = byteArrayOf(0, 0, 1)

    @Test
    fun keepsStartCodesWithLongPrefixes() {
        val (csd0, csd1) = extractH264Csd(long + aud + long + sps + long + pps + long + idr)
        assertArrayEquals(long + sps, csd0)
        assertArrayEquals(long + pps, csd1)
    }

    @Test
    fun normalizesShortPrefixes() {
        val (csd0, csd1) = extractH264Csd(short + sps + short + pps + short + idr)
        assertArrayEquals(long + sps, csd0)
        assertArrayEquals(long + pps, csd1)
    }

    @Test
    fun missingParameterSetsReturnNull() {
        val (csd0, csd1) = extractH264Csd(long + idr)
        assertNull(csd0)
        assertNull(csd1)
    }
}
