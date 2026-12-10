package com.drawingtablet.network

const val DEFAULT_SERVER_PORT = 9999

data class ServerAddress(val host: String, val port: Int) {
    override fun toString(): String = "$host:$port"

    companion object {
        fun parse(text: String): ServerAddress? {
            val parts = text.trim().split(":")
            if (parts.size > 2) return null
            val host = parts[0].trim()
            if (host.isEmpty() || host.any { it.isWhitespace() }) return null
            val port = if (parts.size == 2) parts[1].trim().toIntOrNull() else DEFAULT_SERVER_PORT
            if (port == null || port !in 1..65535) return null
            return ServerAddress(host, port)
        }
    }
}
