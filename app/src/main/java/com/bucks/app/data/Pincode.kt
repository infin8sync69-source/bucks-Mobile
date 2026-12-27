package com.bucks.app.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.net.HttpURLConnection
import java.net.URL

/**
 * City, state and post-office locality details for a 6-digit Indian pincode (India Post's public directory),
 * cached in memory so delivery addresses fill cleanly. Best effort: offline or unknown returns null.
 */
data class PincodeInfo(val city: String, val state: String, val area: String = "", val offices: List<String> = emptyList())

object Pincode {
    private val cache = MapServices.Memo<PincodeInfo>(80, 24 * 3_600_000L)

    suspend fun lookupDetails(pin: String): PincodeInfo? {
        if (!Regex("[1-9][0-9]{5}").matches(pin)) return null
        return cache.of(pin) {
            withContext(Dispatchers.IO) {
                runCatching {
                    val c = URL("https://api.postalpincode.in/pincode/$pin").openConnection() as HttpURLConnection
                    try {
                        c.connectTimeout = 6_000; c.readTimeout = 8_000
                        if (c.responseCode != 200) null else {
                            val list = (Json.parseToJsonElement(c.inputStream.bufferedReader().use { it.readText() }) as? JsonArray)
                                ?.firstOrNull()?.jsonObject?.get("PostOffice")?.jsonArray.orEmpty()
                            val first = list.firstOrNull() as? JsonObject ?: return@runCatching null
                            val city = first["District"]?.jsonPrimitive?.contentOrNull.orEmpty()
                            val state = first["State"]?.jsonPrimitive?.contentOrNull.orEmpty()
                            val offices = list.mapNotNull { (it as? JsonObject)?.get("Name")?.jsonPrimitive?.contentOrNull?.trim()?.takeIf(String::isNotEmpty) }.distinct()
                            val area = offices.firstOrNull().orEmpty()
                            if (city.isBlank() || state.isBlank()) null else PincodeInfo(city, state, area, offices)
                        }
                    } finally { c.disconnect() }
                }.getOrNull()
            }
        }
    }

    suspend fun lookup(pin: String): Pair<String, String>? = lookupDetails(pin)?.let { it.city to it.state }
}
