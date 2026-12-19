package com.one.huaji

import java.io.ByteArrayOutputStream
import java.io.FilterInputStream
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.GZIPInputStream

internal class CampusMapData private constructor(private val files: Map<String, ByteArray>) {
    fun open(path: String): InputStream? = files[path]?.let { CampusMapAssets.decode(it.inputStream()) }

    companion object {
        private const val MAX_COMPRESSED = 4 * 1024 * 1024
        // 更新包只覆盖这三份数据，路径和解压上限与 Dart 端的 _limits 保持一致。
        private val limits = mapOf(
            "static-local/data/campus.geojson" to 4 * 1024 * 1024,
            "static-local/data/indoor.geojson" to 8 * 1024 * 1024,
            "static-local/data/dorms.json" to 512 * 1024,
        )

        fun snapshot(arguments: Any?): CampusMapData {
            if (arguments == null) return CampusMapData(emptyMap())
            require(arguments is Map<*, *> && arguments.keys == limits.keys)
            var remaining = MAX_COMPRESSED
            val files = limits.mapValues { (path, limit) ->
                val value = arguments[path]
                require(value is ByteArray && value.size in 18..remaining)
                require(value[0] == 0x1f.toByte() && value[1] == 0x8b.toByte() && value[2] == 8.toByte())
                // Dart 已校验实际解压长度和 CRC，这里用 gzip 尾部的小端 ISIZE 快速核对大小。
                val size = ByteBuffer.wrap(value).order(ByteOrder.LITTLE_ENDIAN).getInt(value.size - 4)
                require(size in 1..limit)
                remaining -= value.size
                value.copyOf()
            }
            return CampusMapData(files)
        }
    }
}

// 缓存仅属于当前 Flutter 引擎；数据包优先，室内大文件始终按需流式读取。
internal class CampusMapAssetCache(private val budget: Int = 2560 * 1024) {
    private val cached = mutableMapOf<String, ByteArray>()
    private var available = budget

    fun open(path: String, data: CampusMapData, asset: () -> InputStream): InputStream {
        data.open(path)?.let { return it }
        if (path == "static-local/data/indoor.geojson") return CampusMapAssets.decode(asset())
        val limit = synchronized(cached) {
            cached[path]?.let { return it.inputStream() }
            minOf(available, 1024 * 1024)
        }
        val input = CampusMapAssets.decode(asset())
        if (limit <= 0) return input
        return object : FilterInputStream(input) {
            private var copy: ByteArrayOutputStream? = ByteArrayOutputStream()

            override fun read(): Int = super.read().also { value ->
                val buffer = copy
                if (value < 0) finish()
                else if (buffer != null && buffer.size() < limit) buffer.write(value)
                else copy = null
            }

            override fun read(bytes: ByteArray, offset: Int, length: Int): Int =
                super.read(bytes, offset, length).also { count ->
                    val buffer = copy
                    if (count < 0) finish()
                    else if (buffer != null && count <= limit - buffer.size()) buffer.write(bytes, offset, count)
                    else copy = null
                }

            override fun skip(count: Long): Long = super.skip(count).also {
                if (it > 0) copy = null
            }

            // 读至 EOF 才表明 gzip 校验成功；中途关页、跳读、超额或损坏均不写入。
            private fun finish() {
                val buffer = copy ?: return
                copy = null
                synchronized(cached) {
                    if (path !in cached && buffer.size() <= available) {
                        cached[path] = buffer.toByteArray()
                        available -= buffer.size()
                    }
                }
            }
        }
    }
}

internal object CampusMapAssets {
    const val ORIGIN = "https://appassets.androidplatform.net"
    const val PREFIX = "/assets/campus_map/"
    const val ENTRY = "$ORIGIN${PREFIX}index.html"
    // MapLibre 用 blob URL 创建渲染工作线程，因此 worker-src 需要单独放行 blob:。
    const val CONTENT_POLICY = "default-src 'none'; script-src 'self'; worker-src 'self' blob:; " +
        "style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; " +
        "connect-src 'self' data: blob:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"

    private val file = Regex("""(?:static-local|data)/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)+""")
    private val types = mapOf(
        "js" to "application/javascript",
        "css" to "text/css",
        "json" to "application/json",
        "geojson" to "application/geo+json",
        "pbf" to "application/x-protobuf",
        "txt" to "text/plain",
    )

    fun isOrigin(origin: String) = origin == ORIGIN || origin == "$ORIGIN/"

    fun mimeType(path: String): String? = when {
        path == "index.html" -> "text/html"
        !file.matches(path) -> null
        else -> types[path.substringAfterLast('.')]
    }

    fun accepts(url: String, method: String, mainFrame: Boolean): Boolean {
        if (method != "GET") return false
        if (mainFrame) return url == ENTRY
        if (!url.startsWith(ORIGIN + PREFIX)) return false
        val path = url.removePrefix(ORIGIN + PREFIX)
        return path != "index.html" && mimeType(path) != null
    }

    fun decode(stream: InputStream): InputStream = try {
        GZIPInputStream(stream, 32 * 1024)
    } catch (error: Exception) {
        stream.close()
        throw error
    }
}
