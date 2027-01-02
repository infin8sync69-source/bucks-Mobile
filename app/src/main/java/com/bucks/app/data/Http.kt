package com.bucks.app.data

/** A download with time limits: URL.openStream() alone waits without end on a stalled connection, leaving a spinner that never stops. */
fun openTimed(url: String, connectMs: Int = 15_000, readMs: Int = 30_000): java.io.InputStream =
    java.net.URL(url).openConnection().apply { connectTimeout = connectMs; readTimeout = readMs }.getInputStream()
