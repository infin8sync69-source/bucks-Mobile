package com.bucks.app.data

import io.github.jan.supabase.postgrest.postgrest
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** One person who recommended (↑) a post; post_recommenders names only adults I sync with (post_recommenders.sql). */
@Serializable data class Recommender(val id: String, val name: String = "", @SerialName("short_code") val shortCode: String = "", @SerialName("photo_url") val photoUrl: String? = null)

/** Who recommended a post. Throws when the server doesn't have post_recommenders yet; the sheet then shows the count only. */
suspend fun Backend.postRecommenders(postId: String): List<Recommender> =
    client.postgrest.rpc("post_recommenders", buildJsonObject { put("p_post", postId) }).decodeList()
