package com.loganscott.gigbook.logic

import java.time.Instant

// Direct messages and the activity list. A port of GigBook/Logic/Connect.swift.
//   chats/{uidA}_{uidB}           Chat      the two members only; IDs sorted so each pair has one chat
//   chats/{id}/messages/{id}      Message
//   activity/{id}                 Activity  read by `to`; written by `from` right after the like etc.

data class Chat(
    val id: String = "",
    /** The two user IDs, sorted. */
    val members: List<String> = emptyList(),
    val names: Map<String, String> = emptyMap(),
    val photos: Map<String, String> = emptyMap(),
    val roles: Map<String, Role> = emptyMap(),
    val lastText: String = "",
    val lastFrom: String = "",
    val lastAt: Instant = Instant.now(),
    /** When each member last opened the chat. */
    val read: Map<String, Instant> = emptyMap(),
) {
    companion object {
        const val PREVIEW_LENGTH = 200
        fun docId(a: String, b: String) = members(a, b).joinToString("_")
        fun members(a: String, b: String) = listOf(a, b).sorted()
    }

    fun other(me: String) = members.firstOrNull { it != me } ?: ""
    fun otherName(me: String) = names[other(me)] ?: ""
    fun otherPhoto(me: String) = photos[other(me)] ?: ""
    fun otherRole(me: String) = roles[other(me)] ?: Role.ARTIST

    /** The other person wrote last, after I last looked. */
    fun isUnread(me: String) = lastFrom.isNotEmpty() && lastFrom != me && (read[me] ?: Instant.MIN) < lastAt

    /** Opened, but nobody has written yet. */
    val isEmpty get() = lastFrom.isEmpty()
}

object Inbox {
    /** Chats to list: someone has written, not with someone blocked, newest first. */
    fun visible(chats: List<Chat>, me: String, blocked: Set<String>) =
        chats.filter { !it.isEmpty && it.other(me) !in blocked }.sortedByDescending { it.lastAt }

    fun unreadCount(chats: List<Chat>, me: String, blocked: Set<String>) =
        visible(chats, me, blocked).count { it.isUnread(me) }
}

enum class ActivityKind(val raw: String) {
    LIKE("like"), COMMENT("comment"), FOLLOW("follow"), REVIEW("review"), TAG("tag");

    companion object {
        fun of(s: Any?) = entries.firstOrNull { it.raw == s }
    }
}

/** Something someone did for you: a like, comment, follow, review or tag. */
data class Activity(
    val id: String = "", val to: String, val from: String, val fromRole: Role, val fromName: String,
    val fromPhotoURL: String = "", val kind: ActivityKind,
    /** The post liked, commented on or tagged in; empty for follows and reviews. */
    val postId: String = "",
    /** The comment's ID, or the booking's for a review. */
    val ref: String = "",
    val text: String = "",
    val stars: Int? = null,
    val at: Instant = Instant.now(),
) {
    companion object {
        const val MAX_TEXT = 140

        /** Fixed IDs, so liking twice makes one entry and unliking can remove it. The rules check them. */
        fun docId(kind: ActivityKind, from: String, to: String, postId: String = "", ref: String = "") = when (kind) {
            ActivityKind.LIKE -> "like_${postId}_$from"
            ActivityKind.COMMENT -> "comment_$ref"
            ActivityKind.FOLLOW -> "follow_${from}_$to"
            ActivityKind.REVIEW -> "review_${ref}_$from"
            ActivityKind.TAG -> "tag_${postId}_$to"
        }
    }

    /** What they did, after their name: "liked your post". */
    val summary: String
        get() = when (kind) {
            ActivityKind.LIKE -> "liked your post"
            ActivityKind.COMMENT -> if (text.isEmpty()) "commented on your post" else "commented: $text"
            ActivityKind.FOLLOW -> "started following you"
            ActivityKind.REVIEW -> "left you ${stars?.let { "a $it-star review" } ?: "a review"}" + (if (text.isEmpty()) "" else ": $text")
            ActivityKind.TAG -> if (text.isEmpty()) "tagged you in a post" else "tagged you in a post: $text"
        }
}

object ActivityFeed {
    fun visible(list: List<Activity>, blocked: Set<String>) = list.filter { it.from !in blocked }.sortedByDescending { it.at }

    fun newCount(list: List<Activity>, seen: Instant, blocked: Set<String>) = visible(list, blocked).count { it.at > seen }
}
