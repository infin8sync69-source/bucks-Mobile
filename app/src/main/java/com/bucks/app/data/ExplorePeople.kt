package com.bucks.app.data

/**
 * Who the "People you may know" row in Explore › All shows (PEOPLE_DISCOVERY_AUDIT option B2, QA BUG-086). Same rule as iOS
 * BucksCore/ExplorePeople.swift:
 * - only for a viewer known to be an adult (a teen, a child, or an age not known yet sees no people row);
 * - only while the viewer syncs with fewer than [SYNC_LIMIT] people: it helps someone new, then steps aside for posts;
 * - never someone already synced or put away with Not now; at most [MAX] cards, in suggest_people's own order (mutual syncs, then home cell).
 * Not now is kept on this phone only, per signed-in person.
 */
object ExplorePeople {
    const val MAX = 6
    const val SYNC_LIMIT = 5

    fun pick(suggestions: List<PersonSuggestion>, viewerBand: String, syncedIds: Set<String>, dismissed: Set<String>): List<PersonSuggestion> {
        if (viewerBand != "ADULT" || syncedIds.size >= SYNC_LIMIT) return emptyList()
        return suggestions.filter { it.id !in syncedIds && it.id !in dismissed }.distinctBy { it.id }.take(MAX)
    }
}
