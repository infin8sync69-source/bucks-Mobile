package com.bucks.app.ui.social

/*
 * Social wave 1, Brief 5 (docs/SOCIAL_WAVE.md): soft-launch polish rules that both apps share. iOS: BucksCore/FeedPolish.swift.
 */
object FeedPolish {
    /**
     * The short recommendation pill on Explore: "Zeenath" for one person, "Zeenath +2" for three. With no name to show (an under-18
     * viewer, or the server sent none) it is the count alone, "3". The ↑ arrow in front is drawn by the pill, not part of this text.
     * The full sentence ("Zeenath and 2 others recommended") stays as the pill's spoken label.
     */
    fun recommendPill(name: String?, count: Int): String? {
        if (count <= 0) return null
        val first = name?.trim()?.substringBefore(' ')?.takeIf { it.isNotBlank() } ?: return "$count"
        return if (count == 1) first else "$first +${count - 1}"
    }
}
