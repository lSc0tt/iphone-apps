// Direct messages and the activity list. firebase/firestore.rules checks every write. A port of
// data/ConnectData.kt.

import {
  collection, deleteDoc, doc, getDoc, getDocs, limit, limitToLast, onSnapshot, orderBy, query, serverTimestamp,
  setDoc, updateDoc, where, writeBatch,
} from "firebase/firestore";
import { MESSAGE_MAX, type Message, clipped } from "../logic/market";
import type { Identity } from "../logic/social";
import {
  ACTIVITY_MAX_TEXT, type Activity, type ActivityKind, type Chat, ActivityFeed, CHAT_PREVIEW_LENGTH, Inbox,
  activityDocId, chatDocId, chatMembers,
} from "../logic/connect";
import { MarketError, db, prefs, quietly } from "./backend";
import * as C from "./codec";
import { Store } from "./store";

const chats = () => collection(db, "chats");

export const Connect = {
  /** The chat between me and `other`, started if there isn't one yet. */
  async open(other: Identity, me: Identity): Promise<Chat> {
    if (other.uid === me.uid) throw new MarketError("That's you.");
    const id = chatDocId(me.uid, other.uid);
    const r = doc(db, "chats", id);
    const existing = C.fields(await getDoc(r));
    if (existing) return C.chat(existing);
    const members = chatMembers(me.uid, other.uid);
    await setDoc(r, {
      id, members,
      names: { [me.uid]: me.name, [other.uid]: other.name.slice(0, 80) },
      photos: { [me.uid]: me.photoURL, [other.uid]: other.photoURL.slice(0, 300) },
      roles: { [me.uid]: me.role, [other.uid]: other.role },
      lastText: "", lastFrom: "", lastAt: serverTimestamp(), read: {},
    });
    return {
      id, members, names: { [me.uid]: me.name, [other.uid]: other.name }, photos: { [me.uid]: me.photoURL, [other.uid]: other.photoURL },
      roles: { [me.uid]: me.role, [other.uid]: other.role }, lastText: "", lastFrom: "", lastAt: new Date(), read: {},
    };
  },

  listenChats(uid: string, onChange: (c: Chat[]) => void) {
    return onSnapshot(query(chats(), where("members", "array-contains", uid), orderBy("lastAt", "desc"), limit(100)),
      (snap) => onChange(snap.docs.map((d) => C.chat(C.fields(d)!))), () => {});
  },

  listenMessages(chat: string, onChange: (m: Message[]) => void) {
    return onSnapshot(query(collection(db, "chats", chat, "messages"), orderBy("at"), limitToLast(300)),
      (snap) => onChange(snap.docs.map((d) => C.message(C.fields(d)!))), () => {});
  },

  /** The message and the chat's preview change together. */
  async send(text: string, chat: string, from: string) {
    const body = clipped(text, MESSAGE_MAX);
    if (!body) return;
    const c = doc(db, "chats", chat);
    const r = doc(collection(db, "chats", chat, "messages"));
    const batch = writeBatch(db);
    batch.set(r, { id: r.id, from, text: body, at: serverTimestamp() });
    batch.update(c, { lastText: body.slice(0, CHAT_PREVIEW_LENGTH), lastFrom: from, lastAt: serverTimestamp(), [`read.${from}`]: serverTimestamp() });
    await batch.commit();
  },

  markRead: (chat: string, uid: string) => quietly(() => updateDoc(doc(db, "chats", chat), { [`read.${uid}`]: serverTimestamp() })),

  /**
   * A fan's public card (fans/{uid}): the name and photo artists and venues see in messages. Fans
   * have no profile page, so this is all of them anyone sees.
   */
  async fanCard(uid: string): Promise<Identity | null> {
    const d = (await getDoc(doc(db, "fans", uid))).data();
    const name = typeof d?.name === "string" ? d.name.trim() : "";
    if (!name) return null;
    return { uid, role: "fan", name, photoURL: typeof d?.photoURL === "string" ? d.photoURL : "", city: "" };
  },

  async saveFanCard(uid: string, name: string, photoURL: string) {
    await setDoc(doc(db, "fans", uid), { id: uid, name: name.trim().slice(0, 60), photoURL: photoURL.slice(0, 300), updatedAt: serverTimestamp() });
  },

  /**
   * Tells `to` about a like, comment, follow, review or tag. Best effort. Fans' likes don't send one
   * (activity is between artists and venues, whose profiles people can open).
   */
  async notify(kind: ActivityKind, to: string, from: Identity | null, o: { postId?: string; ref?: string; text?: string; stars?: number } = {}) {
    if (!from || from.role === "fan" || !to || to === from.uid) return;
    const id = activityDocId(kind, from.uid, to, o.postId ?? "", o.ref ?? "");
    const data: Record<string, unknown> = {
      id, to, from: from.uid, fromRole: from.role, fromName: from.name, fromPhotoURL: from.photoURL, kind,
      postId: o.postId ?? "", ref: o.ref ?? "", text: clipped(o.text ?? "", ACTIVITY_MAX_TEXT), at: serverTimestamp(),
    };
    if (o.stars != null) data.stars = o.stars;
    await quietly(() => setDoc(doc(db, "activity", id), data));
  },

  unnotify: (id: string) => quietly(() => deleteDoc(doc(db, "activity", id))),

  listenActivity(uid: string, onChange: (a: Activity[]) => void) {
    return onSnapshot(query(collection(db, "activity"), where("to", "==", uid), orderBy("at", "desc"), limit(100)),
      (snap) => onChange(snap.docs.map((d) => C.activity(C.fields(d)!)).filter((a): a is Activity => !!a)), () => {});
  },

  /** Removes my chats (and what I wrote in them) and activity to or from me. Best effort. */
  async deleteEverything(uid: string) {
    const mine = await quietly(() => getDocs(query(chats(), where("members", "array-contains", uid))));
    for (const c of mine?.docs ?? []) {
      const msgs = await quietly(() => getDocs(query(collection(c.ref, "messages"), where("from", "==", uid))));
      for (const m of msgs?.docs ?? []) await quietly(() => deleteDoc(m.ref));
      await quietly(() => deleteDoc(c.ref));
    }
    for (const field of ["to", "from"]) {
      const snap = await quietly(() => getDocs(query(collection(db, "activity"), where(field, "==", uid))));
      for (const d of snap?.docs ?? []) await quietly(() => deleteDoc(d.ref));
    }
  },
};

/** The signed-in user's chats and activity, kept live for the badges. */
export const ConnectModel = {
  chats: new Store<Chat[]>([]),
  activity: new Store<Activity[]>([]),
  /** When the activity list was last opened (ms). */
  seen: new Store(0),
  offs: [] as (() => void)[],
  uid: "",

  start(uid: string) {
    if (this.uid === uid) return;
    this.stop();
    this.uid = uid;
    this.seen.set(Number(prefs.get(`activitySeen.${uid}`)) || 0);
    this.offs = [Connect.listenChats(uid, (c) => this.chats.set(c)), Connect.listenActivity(uid, (a) => this.activity.set(a))];
  },

  stop() {
    this.offs.forEach((o) => o());
    this.offs = [];
    this.uid = "";
    this.chats.set([]);
    this.activity.set([]);
    this.seen.set(0);
  },

  unreadChats: (blocked: Set<string>) => Inbox.unreadCount(ConnectModel.chats.get(), ConnectModel.uid, blocked),
  newActivity: (blocked: Set<string>) => ActivityFeed.newCount(ConnectModel.activity.get(), ConnectModel.seen.get(), blocked),

  markActivitySeen() {
    this.seen.set(Date.now());
    prefs.set(`activitySeen.${this.uid}`, String(this.seen.get()));
  },
};
