// Direct messages and the activity list. A port of GigBook/Logic/Connect.swift and logic/Connect.kt.
//   chats/{uidA}_{uidB}           Chat      the two members only; IDs sorted so each pair has one chat
//   chats/{id}/messages/{id}      Message
//   activity/{id}                 Activity  read by `to`; written by `from` right after the like etc.

import type { Role } from "./market";

export interface Chat {
  id: string;
  /** The two user IDs, sorted. */
  members: string[];
  names: Record<string, string>;
  photos: Record<string, string>;
  roles: Record<string, Role>;
  lastText: string;
  lastFrom: string;
  lastAt: Date;
  /** When each member last opened the chat. */
  read: Record<string, Date>;
}

export const CHAT_PREVIEW_LENGTH = 200;
export const chatMembers = (a: string, b: string) => [a, b].sort();
export const chatDocId = (a: string, b: string) => chatMembers(a, b).join("_");
export const chatOther = (c: Chat, me: string) => c.members.find((m) => m !== me) ?? "";
export const chatOtherName = (c: Chat, me: string) => c.names[chatOther(c, me)] ?? "";
export const chatOtherPhoto = (c: Chat, me: string) => c.photos[chatOther(c, me)] ?? "";
export const chatOtherRole = (c: Chat, me: string): Role => c.roles[chatOther(c, me)] ?? "artist";
/** The other person wrote last, after I last looked. */
export const chatIsUnread = (c: Chat, me: string) =>
  c.lastFrom !== "" && c.lastFrom !== me && (c.read[me]?.getTime() ?? -Infinity) < c.lastAt.getTime();
/** Opened, but nobody has written yet. */
export const chatIsEmpty = (c: Chat) => c.lastFrom === "";

export const Inbox = {
  /** Chats to list: someone has written, not with someone blocked, newest first. */
  visible: (chats: Chat[], me: string, blocked: Set<string>) =>
    chats.filter((c) => !chatIsEmpty(c) && !blocked.has(chatOther(c, me))).sort((a, b) => b.lastAt.getTime() - a.lastAt.getTime()),
  unreadCount: (chats: Chat[], me: string, blocked: Set<string>) =>
    Inbox.visible(chats, me, blocked).filter((c) => chatIsUnread(c, me)).length,
};

export type ActivityKind = "like" | "comment" | "follow" | "review" | "tag";
export const activityKindOf = (s: unknown): ActivityKind | null =>
  (["like", "comment", "follow", "review", "tag"] as const).find((x) => x === s) ?? null;

/** Something someone did for you: a like, comment, follow, review or tag. */
export interface Activity {
  id: string;
  to: string;
  from: string;
  fromRole: Role;
  fromName: string;
  fromPhotoURL: string;
  kind: ActivityKind;
  /** The post liked, commented on or tagged in; empty for follows and reviews. */
  postId: string;
  /** The comment's ID, or the booking's for a review. */
  ref: string;
  text: string;
  stars: number | null;
  at: Date;
}
export const ACTIVITY_MAX_TEXT = 140;

/** Fixed IDs, so liking twice makes one entry and unliking can remove it. The rules check them. */
export function activityDocId(kind: ActivityKind, from: string, to: string, postId = "", ref = ""): string {
  switch (kind) {
    case "like": return `like_${postId}_${from}`;
    case "comment": return `comment_${ref}`;
    case "follow": return `follow_${from}_${to}`;
    case "review": return `review_${ref}_${from}`;
    case "tag": return `tag_${postId}_${to}`;
  }
}

/** What they did, after their name: "liked your post". */
export function activitySummary(a: Activity): string {
  switch (a.kind) {
    case "like": return "liked your post";
    case "comment": return a.text ? `commented: ${a.text}` : "commented on your post";
    case "follow": return "started following you";
    case "review": return `left you ${a.stars ? `a ${a.stars}-star review` : "a review"}` + (a.text ? `: ${a.text}` : "");
    case "tag": return a.text ? `tagged you in a post: ${a.text}` : "tagged you in a post";
  }
}

export const ActivityFeed = {
  visible: (list: Activity[], blocked: Set<string>) =>
    list.filter((a) => !blocked.has(a.from)).sort((a, b) => b.at.getTime() - a.at.getTime()),
  newCount: (list: Activity[], seen: number, blocked: Set<string>) =>
    ActivityFeed.visible(list, blocked).filter((a) => a.at.getTime() > seen).length,
};
