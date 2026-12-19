package com.one.huaji

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CampusMapPositionTest {
    private val now = 121_000_000_000L
    private val fix = CampusFix(110.5, 27.2, 30f, now)

    @Test
    fun onlyRecentMonotonicCoherentFixesCanReachThePage() {
        assertTrue(fix.validAt(now))
        assertTrue(fix.validAt(now + 15_000_000_000L))
        assertFalse(fix.validAt(now + 15_000_000_001L))
        assertFalse(fix.validAt(now - 1))
        assertFalse(fix.copy(elapsedNanos = 0L).validAt(now))
        for (bad in listOf(
            fix.copy(longitude = Double.NaN), fix.copy(longitude = 180.001),
            fix.copy(latitude = -90.001), fix.copy(latitude = Double.POSITIVE_INFINITY),
            fix.copy(accuracy = Float.NaN), fix.copy(accuracy = 0f), fix.copy(accuracy = -5f),
            fix.copy(accuracy = 5001f),
        )) assertFalse(bad.validAt(now))
    }

    @Test
    fun preferAccuracyUntilTheBetterFixExpiresAndPreferNewerTies() {
        val old = fix.copy(elapsedNanos = now - 10_000_000_000L)
        val precise = old.copy(accuracy = 12f)
        assertTrue(fix.betterThan(null, now))
        assertTrue(fix.betterThan(old, now))
        assertFalse(old.betterThan(fix, now))
        assertFalse(fix.betterThan(precise, now))
        assertTrue(fix.betterThan(precise, now + 6_000_000_000L))
        assertFalse(precise.betterThan(fix, now + 6_000_000_000L))
    }

    @Test
    fun onlyNumericIdsMayBeEchoedAndCancelIsADistinctOperation() {
        val request = "position:"
        val cancel = "cancelPosition:"
        assertEquals(0, CampusPositionMessage.id("position:0", request))
        assertEquals(Int.MAX_VALUE, CampusPositionMessage.id("position:2147483647", request))
        assertEquals(84, CampusPositionMessage.id("cancelPosition:84", cancel))
        for (bad in listOf(
            "locate", "position:", "position:-1", "position:+1", "position:2147483648",
            "position:２", "position:8.2", "position: 2", "position:2)", "position:2\n",
            "cancelPosition:2", "position:" + "0".repeat(300),
        )) assertNull(CampusPositionMessage.id(bad, request))
        assertNull(CampusPositionMessage.id("position:2", cancel))
    }
}
