package com.one.huaji

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.zip.GZIPOutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class CampusMapAssetsTest {
    private val base = CampusMapAssets.ORIGIN + CampusMapAssets.PREFIX
    private val campus = "static-local/data/campus.geojson"
    private val indoor = "static-local/data/indoor.geojson"
    private val dorms = "static-local/data/dorms.json"

    private fun gzip(text: String): ByteArray = ByteArrayOutputStream().also { out ->
        GZIPOutputStream(out).use { it.write(text.toByteArray()) }
    }.toByteArray()

    private fun update(version: String) = listOf(campus, indoor, dorms)
        .associateWith { gzip("$version/$it") }

    @Test
    fun reloadsUseReadOnlyPageSnapshotsAndNullRestoresBuiltinFiles() {
        val previousArgs = update("before").toMutableMap()
        val previous = CampusMapData.snapshot(previousArgs)
        val inFlight = previous.open(indoor)!!
        previousArgs.getValue(campus).fill(0)
        previousArgs.clear()
        val current = CampusMapData.snapshot(update("after"))
        val builtin = CampusMapData.snapshot(null)
        for (path in listOf(campus, indoor, dorms)) {
            assertEquals("before/$path", previous.open(path)!!.bufferedReader().use { it.readText() })
            assertEquals("after/$path", current.open(path)!!.bufferedReader().use { it.readText() })
            assertEquals(null, builtin.open(path))
        }
        assertEquals("before/$indoor", inFlight.bufferedReader().use { it.readText() })
        for (path in listOf("index.html", "data/version.json", "static-local/data/style.json", "static-local/app.js")) {
            assertEquals(null, current.open(path))
        }
    }

    @Test
    fun channelRejectsPartialSetsScriptsInvalidBytesAndOversizedData() {
        val good = update("map")
        val bad: List<Any> = listOf(
            "not a map", emptyMap<String, ByteArray>(), good - campus,
            good + ("static-local/app.js" to gzip("x")),
            (good - indoor) + ("data/version.json" to gzip("x")),
            good + (campus to "not bytes"), good + (dorms to byteArrayOf(1, 2)),
            good + (indoor to ByteArray(32)), good + (campus to ByteArray(4 * 1024 * 1024 + 1)),
            good + (dorms to gzip("x".repeat(512 * 1024 + 1))),
        )
        for (input in bad) assertThrows(IllegalArgumentException::class.java) {
            CampusMapData.snapshot(input)
        }
        assertEquals("map/$dorms", CampusMapData.snapshot(good).open(dorms)!!.bufferedReader().use { it.readText() })
    }

    @Test
    fun corruptedUpdateFailsInsteadOfReadingAnOlderDataFile() {
        val update = update("next")
        val compressed = update.getValue(campus)
        compressed[compressed.size - 8] = (compressed[compressed.size - 8].toInt() xor 1).toByte()
        val data = CampusMapData.snapshot(update)
        assertThrows(IOException::class.java) { data.open(campus)!!.use { it.readBytes() } }
    }

    @Test
    fun completedAssetsAreReusedButUpdatesAndIndoorFilesRemainIndependent() {
        val cache = CampusMapAssetCache()
        val builtin = CampusMapData.snapshot(null)
        var loads = 0
        fun open(path: String, data: CampusMapData = builtin) = cache.open(path, data) {
            loads++
            gzip("builtin/$path").inputStream()
        }
        val first = open(campus)
        assertEquals('b'.code, first.read())
        assertEquals("uiltin/$campus", first.bufferedReader().use { it.readText() })
        val left = open(campus)
        val right = open(campus)
        assertEquals('b'.code, left.read())
        assertEquals("builtin/$campus", right.bufferedReader().use { it.readText() })
        left.close()
        assertEquals("preview/$campus", open(campus, CampusMapData.snapshot(update("preview"))).bufferedReader().use { it.readText() })
        assertEquals("builtin/$campus", open(campus).bufferedReader().use { it.readText() })
        assertEquals(1, loads)
        repeat(2) { open(indoor).use { it.readBytes() } }
        assertEquals(3, loads)
    }

    @Test
    fun skippedPartialCorruptAndOverBudgetAssetsNeverPoisonTheCache() {
        val cache = CampusMapAssetCache(budget = 8)
        val builtin = CampusMapData.snapshot(null)
        var loads = 0
        fun open(path: String, value: String) = cache.open(path, builtin) {
            loads++
            gzip(value).inputStream()
        }
        open(campus, "partial").use { it.read() }
        open(campus, "skipped").use { it.skip(3); it.readBytes() }
        val corrupt = gzip("error")
        corrupt[corrupt.size - 8] = (corrupt[corrupt.size - 8].toInt() xor 1).toByte()
        assertThrows(IOException::class.java) {
            cache.open(campus, builtin) { corrupt.inputStream() }.use { it.readBytes() }
        }
        assertEquals("too large", open(campus, "too large").bufferedReader().use { it.readText() })
        assertEquals("valid", open(campus, "valid").bufferedReader().use { it.readText() })
        assertEquals("valid", open(campus, "ignored").bufferedReader().use { it.readText() })
        repeat(2) { open(dorms, "full").use { it.readBytes() } }
        assertEquals(6, loads)
    }

    @Test
    fun localOriginAndMainFrameAreExact() {
        assertTrue(CampusMapAssets.isOrigin(CampusMapAssets.ORIGIN))
        assertTrue(CampusMapAssets.isOrigin(CampusMapAssets.ORIGIN + "/"))
        assertTrue(CampusMapAssets.accepts(CampusMapAssets.ENTRY, "GET", true))
        assertFalse(CampusMapAssets.accepts(CampusMapAssets.ENTRY, "GET", false))
        for (bad in listOf(
            "http://appassets.androidplatform.net", "https://appassets.androidplatform.net.evil.test",
            "https://appassets.androidplatform.net:4321", "https://appassets.androidplatform.net@other.test",
            "file:///android_asset", "content://assets", "null",
        )) {
            assertFalse(bad, CampusMapAssets.isOrigin(bad))
            assertFalse(bad, CampusMapAssets.accepts(bad + CampusMapAssets.PREFIX + "index.html", "GET", true))
        }
    }

    @Test
    fun onlyMapResourcesAreServedAndTheyUseTheirUncompressedTypes() {
        for ((path, mime) in mapOf(
            "static-local/vendor/maplibre-gl.js" to "application/javascript",
            "static-local/glyphs/xiaomi/0-255.pbf" to "application/x-protobuf",
            "static-local/data/indoor.geojson" to "application/geo+json",
            "static-local/map.css" to "text/css",
            "data/version.json" to "application/json",
        )) {
            assertTrue(path, CampusMapAssets.accepts(base + path, "GET", false))
            assertEquals(mime, CampusMapAssets.mimeType(path))
            assertFalse(CampusMapAssets.accepts(base + path, "POST", false))
            assertFalse(CampusMapAssets.accepts(base + path, "GET", true))
        }
        for (bad in listOf(
            "other/index.html", "../index.html", "data/%2e%2e/config.json", "data/%2Fcross.json",
            "static-local/../app.js", "static-local//map.js", "static-local/app.js.gz",
            "static-local/map.js?external", "data/a\\b.json", "static-local/app.js#hash",
        )) assertFalse(bad, CampusMapAssets.accepts(base + bad, "GET", false))
    }

    @Test
    fun gzipDecodingPreservesBinaryAssetsAndClosesMalformedStreams() {
        val bytes = ByteArray(65538) { (it % 251).toByte() }
        val compressed = ByteArrayOutputStream()
        GZIPOutputStream(compressed).use { it.write(bytes) }
        val decoded = CampusMapAssets.decode(compressed.toByteArray().inputStream()).use { it.readBytes() }
        assertArrayEquals(bytes, decoded)
        val malformed = object : ByteArrayInputStream(byteArrayOf(4, 5)) {
            var closed = false
            override fun close() { closed = true }
        }
        assertThrows(IOException::class.java) { CampusMapAssets.decode(malformed) }
        assertTrue(malformed.closed)
    }
}
