package com.drawingtablet.network

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ProtocolTest {
    @Test
    fun fingerDrawingMatchesServerWireFormat() {
        assertArrayEquals(
            byteArrayOf(3, 5, 0, 7, 0, 0, 0, 1),
            ProtocolCodec.encodeControl(ControlPacket.SetFingerDrawing(true))
        )
    }

    @Test
    fun parsesServerAddresses() {
        assertEquals(ServerAddress("192.168.1.10", 9999), ServerAddress.parse(" 192.168.1.10 "))
        assertEquals(ServerAddress("desk.local", 1234), ServerAddress.parse("desk.local:1234"))
        for (bad in listOf("", "  ", ":9999", "host:", "host:0", "host:70000", "host:x", "a b", "fe80::1")) {
            assertNull(bad, ServerAddress.parse(bad))
        }
    }
}
