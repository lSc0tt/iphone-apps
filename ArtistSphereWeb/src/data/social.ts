// Reads and writes for posts, likes, comments, follows and reviews. firebase/firestore.rules checks
// every write. A port of data/SocialData.kt.

import {
  type Query, collection, collectionGroup, deleteDoc, doc, getCountFromServer, getDoc, getDocFromServer, getDocs,
  increment, limit, limitToLast, onSnapshot, orderBy, query, serverTimestamp, setDoc, updateDoc, where, writeBatch,
} from "firebase/firestore";
import { deleteObject, ref } from "firebase/storage";
import type { Role } from "../logic/market";
import { clipped } from "../logic/market";
import {
  type Comment, type FeedScope, type Follow, type Identity, type Post, type ProfileTab, type Review,
  COMMENT_MAX, Feed, POST_MAX_MEDIA, POST_MEDIA_FOLDER, artistIdentity, followDocId, gigKind, gridVisible, isTagged,
  labelIdentity, preparedPost, ratingSummary, reviewDocId, tagList, venueIdentity,
} from "../logic/social";
import { activityDocId } from "../logic/connect";
import type { EventListing } from "../logic/tickets";
import { MarketError, db, quietly, storage } from "./backend";
import * as C from "./codec";
import { Connect } from "./connect";
import { Market } from "./market";
import { Store } from "./store";
import { type DraftMedia, Uploads } from "./uploads";
import { Tickets } from "./tickets";

const posts = () => collection(db, "posts");
const run = async (q: Query) => (await getDocs(q)).docs.map((d) => C.fields(d)!);

export const needsProfile = () => new MarketError("Set up your profile first (Profile tab), so people know who's posting.");

export const Social = {
  /** Your name, photo and city as they are on your profile right now. */
  async identity(uid: string, role: Role): Promise<Identity | null> {
    // No profile page; the name and photo on their fan card, for messages only.
    if (role === "fan") return Connect.fanCard(uid);
    if (role === "artist") {
      const a = await Market.artist(uid);
      return a && a.name ? artistIdentity(a) : null;
    }
    if (role === "label") {
      const l = await Market.label(uid);
      return l && l.name ? labelIdentity(l) : null;
    }
    const v = await Market.venue(uid);
    return v && v.name ? venueIdentity(v) : null;
  },

  // MARK: Posts

  /**
   * Uploads the photos and videos, then posts with the byline from the current profile (the rules
   * check it matches), then lets everyone tagged know. If anything fails, the files uploaded so far
   * are deleted again. `onStatus` gets a line to show and, while a video uploads, its progress.
   */
  async publish(draft: Post, media: DraftMedia[], uid: string, role: Role, onStatus: (line: string, f: number | null) => void): Promise<Post> {
    const me = await Social.identity(uid, role);
    if (!me) throw needsProfile();
    const r = doc(posts());
    const picked = media.slice(0, POST_MAX_MEDIA);
    const uploaded = [];
    let p: Post = { ...draft, id: r.id, authorId: me.uid, authorRole: me.role, authorName: me.name, authorPhotoURL: me.photoURL, authorCity: me.city };
    try {
      for (let i = 0; i < picked.length; i++) {
        const m = picked[i];
        const of = picked.length > 1 ? ` ${i + 1} of ${picked.length}` : "";
        if (m.isVideo) {
          const line = `Shrinking and uploading video${of}…`;
          onStatus(line, null);
          uploaded.push(await Uploads.video(m.file, uid, POST_MEDIA_FOLDER, (f) => onStatus(line, f)));
        } else {
          onStatus(`Uploading photo${of}…`, null);
          uploaded.push(await Uploads.photo(m.file, uid, POST_MEDIA_FOLDER));
        }
      }
      onStatus("Posting…", null);
      p = preparedPost({ ...p, media: uploaded });
      await setDoc(r, C.postMap(p));
    } catch (e) {
      await Uploads.deleteFiles(uploaded, uid, POST_MEDIA_FOLDER);
      throw e;
    }
    for (const t of tagList(p)) await Connect.notify("tag", t.uid, me, { postId: p.id, text: p.text });
    return { ...p, createdAt: new Date() };
  },

  async feed(scope: FeedScope, role: Role, following: string[]): Promise<Post[]> {
    if (scope === "everyone") return (await run(query(posts(), orderBy("createdAt", "desc"), limit(60)))).map(C.post);
    if (scope === "gigs") {
      return (await run(query(posts(), where("kind", "==", gigKind(role)), orderBy("createdAt", "desc"), limit(100)))).map(C.post);
    }
    const pages = await Promise.all(Feed.chunks(following).map(async (ids) =>
      (await run(query(posts(), where("authorId", "in", ids), orderBy("createdAt", "desc"), limit(60)))).map(C.post)));
    return Feed.merge(pages);
  },

  async post(id: string): Promise<Post | null> {
    if (!id) return null;
    const d = C.fields(await getDoc(doc(db, "posts", id)));
    return d ? C.post(d) : null;
  },

  posts: async (by: string) => (await run(query(posts(), where("authorId", "==", by), orderBy("createdAt", "desc"), limit(60)))).map(C.post),

  /** Posts other people tagged `uid` in, for the Tagged tab on their profile. */
  postsTagging: async (uid: string) =>
    (await run(query(posts(), where("tagged", "array-contains", uid), orderBy("createdAt", "desc"), limit(60)))).map(C.post),

  postCount: async (of: string) => (await getCountFromServer(query(posts(), where("authorId", "==", of)))).data().count,

  async delete(p: Post) {
    await deleteDoc(doc(db, "posts", p.id));
    if (p.media && p.media.length) await Uploads.deleteFiles(p.media, p.authorId, POST_MEDIA_FOLDER);
    else if (p.photoURL) await quietly(() => deleteObject(ref(storage, `posts/${p.authorId}/${p.id}.jpg`)));
  },

  /** Takes `uid`'s tag off someone else's post (the rules let a tagged person do only that). */
  async untag(postId: string, uid: string) {
    const r = doc(db, "posts", postId);
    const d = C.fields(await getDocFromServer(r));
    if (!d) return;
    const p = C.post(d);
    if (!isTagged(p, uid)) return;
    await updateDoc(r, {
      tags: tagList(p).filter((t) => t.uid !== uid).map(C.tagMap),
      tagged: (p.tagged ?? []).filter((x) => x !== uid),
    });
    await Connect.unnotify(activityDocId("tag", p.authorId, uid, postId));
  },

  // MARK: Likes

  /** Which of these posts `uid` has liked. */
  async liked(ids: string[], uid: string): Promise<Set<string>> {
    const hits = await Promise.all(ids.map(async (id) => ((await quietly(() => getDoc(doc(db, "posts", id, "likes", uid))))?.exists() ? id : null)));
    return new Set(hits.filter((x): x is string => !!x));
  },

  /** The like and the post's count change together, or not at all. */
  async setLike(on: boolean, post: string, uid: string) {
    const p = doc(db, "posts", post);
    const like = doc(db, "posts", post, "likes", uid);
    const batch = writeBatch(db);
    if (on) {
      batch.set(like, { uid, at: serverTimestamp() });
      batch.update(p, { likeCount: increment(1) });
    } else {
      batch.delete(like);
      batch.update(p, { likeCount: increment(-1) });
    }
    await batch.commit();
  },

  // MARK: Comments

  listenComments(post: string, onChange: (c: Comment[]) => void) {
    return onSnapshot(query(collection(db, "posts", post, "comments"), orderBy("at"), limitToLast(300)),
      (snap) => onChange(snap.docs.map((d) => C.comment(C.fields(d)!))), () => {});
  },

  /** Comments, then lets the post's author know in their activity list. */
  async comment(text: string, post: Post, uid: string, role: Role) {
    const me = await Social.identity(uid, role);
    if (!me) throw needsProfile();
    const body = clipped(text, COMMENT_MAX);
    const p = doc(db, "posts", post.id);
    const r = doc(collection(db, "posts", post.id, "comments"));
    const batch = writeBatch(db);
    batch.set(r, { id: r.id, from: me.uid, fromRole: me.role, fromName: me.name, fromPhotoURL: me.photoURL, text: body, at: serverTimestamp() });
    batch.update(p, { commentCount: increment(1) });
    await batch.commit();
    await Connect.notify("comment", post.authorId, me, { postId: post.id, ref: r.id, text: body });
  },

  async deleteComment(c: Comment, post: string) {
    const batch = writeBatch(db);
    batch.delete(doc(db, "posts", post, "comments", c.id));
    batch.update(doc(db, "posts", post), { commentCount: increment(-1) });
    await batch.commit();
    await Connect.unnotify(activityDocId("comment", c.from, "", "", c.id));
  },

  // MARK: Follows

  following: async (of: string) => (await run(query(collection(db, "follows"), where("follower", "==", of), limit(500)))).map(C.follow),
  followers: async (of: string) => (await run(query(collection(db, "follows"), where("target", "==", of), limit(500)))).map(C.follow),

  async counts(of: string): Promise<[number, number]> {
    const f = collection(db, "follows");
    const [a, b] = await Promise.all([
      getCountFromServer(query(f, where("target", "==", of))),
      getCountFromServer(query(f, where("follower", "==", of))),
    ]);
    return [a.data().count, b.data().count];
  },

  async follow(target: Identity, uid: string, role: Role) {
    const me = await Social.identity(uid, role);
    if (!me) throw new MarketError("Set up your profile first (Profile tab), so people can see who's following them.");
    const id = followDocId(me.uid, target.uid);
    await setDoc(doc(db, "follows", id), {
      id, follower: me.uid, followerRole: me.role, followerName: me.name, followerPhotoURL: me.photoURL, target: target.uid,
      targetRole: target.role, targetName: target.name.slice(0, 80), targetPhotoURL: target.photoURL.slice(0, 300), at: serverTimestamp(),
    } satisfies Omit<Follow, "at"> & { at: unknown });
  },

  unfollow: (target: string, uid: string) => deleteDoc(doc(db, "follows", followDocId(uid, target))),

  // MARK: Reviews

  /** Average stars per profile, from the most recent reviews, for Discover's rating filter and sort.
   * Loaded only when someone filters or sorts by rating. */
  async ratingsBySubject(): Promise<Record<string, { count: number; average: number }>> {
    const recent = (await run(query(collection(db, "reviews"), orderBy("at", "desc"), limit(1000)))).map(C.review);
    const by: Record<string, Review[]> = {};
    for (const r of recent) (by[r.subject] ??= []).push(r);
    return Object.fromEntries(Object.entries(by).map(([k, v]) => [k, ratingSummary(v)]));
  },

  reviews: async (of: string) =>
    (await run(query(collection(db, "reviews"), where("subject", "==", of), orderBy("at", "desc"), limit(50)))).map(C.review),

  async review(booking: string, by: string): Promise<Review | null> {
    const d = await quietly(async () => C.fields(await getDoc(doc(db, "reviews", reviewDocId(booking, by)))));
    return d ? C.review(d) : null;
  },

  async leave(r: Review) {
    await setDoc(doc(db, "reviews", r.id), {
      id: r.id, bookingId: r.bookingId, reviewer: r.reviewer, reviewerRole: r.reviewerRole, reviewerName: r.reviewerName,
      subject: r.subject, stars: r.stars, text: r.text, at: serverTimestamp(),
    });
    const me = await quietly(() => Social.identity(r.reviewer, r.reviewerRole));
    await Connect.notify("review", r.subject, me ?? null, { ref: r.bookingId, text: r.text, stars: r.stars });
  },

  // MARK: Deleting an account

  /** Removes everything this account posted or followed. Best effort: each step carries on if one fails. */
  async deleteEverything(uid: string) {
    const mine = await quietly(() => getDocs(query(posts(), where("authorId", "==", uid))));
    for (const d of mine?.docs ?? []) await quietly(() => Social.delete(C.post(C.fields(d)!)));
    const tagged = await quietly(() => getDocs(query(posts(), where("tagged", "array-contains", uid))));
    for (const d of tagged?.docs ?? []) await quietly(() => Social.untag(d.id, uid));
    for (const field of ["follower", "target"]) {
      const snap = await quietly(() => getDocs(query(collection(db, "follows"), where(field, "==", uid))));
      for (const d of snap?.docs ?? []) await quietly(() => deleteDoc(d.ref));
    }
    const reviews = await quietly(() => getDocs(query(collection(db, "reviews"), where("reviewer", "==", uid))));
    for (const d of reviews?.docs ?? []) await quietly(() => deleteDoc(d.ref));
    // Comments and likes on other people's posts, with the post's count brought down too.
    for (const [group, field, counter] of [["comments", "from", "commentCount"], ["likes", "uid", "likeCount"]]) {
      const snap = await quietly(() => getDocs(query(collectionGroup(db, group), where(field, "==", uid))));
      for (const d of snap?.docs ?? []) {
        const parent = d.ref.parent.parent;
        const batch = writeBatch(db);
        batch.delete(d.ref);
        if (parent) batch.update(parent, { [counter]: increment(-1) });
        // The post may be gone already; then just the comment or like is deleted.
        if ((await quietly(() => batch.commit())) === undefined) await quietly(() => deleteDoc(d.ref));
      }
    }
  },
};

/** The signed-in user's social state: how they appear, who they follow, what they've liked. */
export const SocialModel = {
  me: new Store<Identity | null>(null),
  following: new Store<Set<string>>(new Set()),
  liked: new Store<Set<string>>(new Set()),
  checked: new Set<string>(),
  uid: "",
  role: "artist" as Role,

  start(uid: string, role: Role) {
    if (this.uid === uid) return;
    this.stop();
    this.uid = uid;
    this.role = role;
    void quietly(() => this.refresh());
  },

  stop() {
    this.uid = "";
    this.me.set(null);
    this.following.set(new Set());
    this.liked.set(new Set());
    this.checked = new Set();
  },

  async refresh() {
    if (!this.uid) return;
    this.me.set((await quietly(() => Social.identity(this.uid, this.role))) ?? null);
    const list = await quietly(() => Social.following(this.uid));
    if (list) this.following.set(new Set(list.map((f) => f.target)));
  },

  async loadLikes(list: Post[]) {
    if (!this.uid) return;
    const fresh = list.map((p) => p.id).filter((id) => !this.checked.has(id));
    if (!fresh.length) return;
    fresh.forEach((id) => this.checked.add(id));
    const hits = await Social.liked(fresh, this.uid);
    this.liked.set(new Set([...this.liked.get(), ...hits]));
  },

  /** Likes or unlikes; returns true if it's now liked. Puts it back if the write fails. */
  async toggleLike(p: Post): Promise<boolean> {
    const on = !this.liked.get().has(p.id);
    const flip = (add: boolean) => {
      const next = new Set(this.liked.get());
      if (add) next.add(p.id);
      else next.delete(p.id);
      this.liked.set(next);
    };
    flip(on);
    try {
      await Social.setLike(on, p.id, this.uid);
    } catch (e) {
      flip(!on);
      throw e;
    }
    if (on) {
      if (!this.me.get()) await this.refresh();
      await Connect.notify("like", p.authorId, this.me.get(), { postId: p.id });
    } else {
      await Connect.unnotify(activityDocId("like", this.uid, p.authorId, p.id));
    }
    return on;
  },

  /** Follows or unfollows; returns true if now following. */
  async toggleFollow(target: Identity): Promise<boolean> {
    const next = new Set(this.following.get());
    if (next.has(target.uid)) {
      await Social.unfollow(target.uid, this.uid);
      next.delete(target.uid);
      this.following.set(next);
      await Connect.unnotify(activityDocId("follow", this.uid, target.uid));
      return false;
    }
    await Social.follow(target, this.uid, this.role);
    next.add(target.uid);
    this.following.set(next);
    if (!this.me.get()) await this.refresh();
    await Connect.notify("follow", target.uid, this.me.get());
    return true;
  },
};

/** One profile's followers, following, reviews, posts, tagged posts and events, for its page. */
export interface ProfileStats {
  followers: number;
  following: number;
  postCount: number;
  reviews: Review[];
  posts: Post[];
  tagged: Post[];
  events: EventListing[];
  loaded: boolean;
  tab: ProfileTab;
}

export const emptyStats = (): ProfileStats => ({
  followers: 0, following: 0, postCount: 0, reviews: [], posts: [], tagged: [], events: [], loaded: false, tab: "posts",
});

export async function loadStats(uid: string, blocked: Set<string>): Promise<Partial<ProfileStats>> {
  const [counts, count, reviews, postList, tagged, events] = await Promise.all([
    quietly(() => Social.counts(uid)), quietly(() => Social.postCount(uid)), quietly(() => Social.reviews(uid)),
    quietly(() => Social.posts(uid)), quietly(() => Social.postsTagging(uid)), quietly(() => Tickets.events(uid)),
  ]);
  const shown = gridVisible(postList ?? [], blocked);
  return {
    followers: counts?.[0] ?? 0, following: counts?.[1] ?? 0, reviews: (reviews ?? []).filter((r) => !blocked.has(r.reviewer)),
    posts: shown, tagged: gridVisible(tagged ?? [], blocked), events: events ?? [], postCount: Math.max(count ?? 0, shown.length), loaded: true,
  };
}

export { ratingSummary };
