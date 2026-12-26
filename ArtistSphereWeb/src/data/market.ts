// Reads and writes for profiles, bookings, messages and reports. firebase/firestore.rules checks
// every write. A port of Market in data/Backend.kt.

import {
  addDoc, collection, deleteField, doc, getDoc, getDocs, limit, limitToLast, onSnapshot, orderBy, query,
  serverTimestamp, setDoc, updateDoc, where,
} from "firebase/firestore";
import {
  type ArtistProfile, type Booking, type BookingAction, type LabelProfile, type Message, type Role, type VenueProfile,
  BookingRules, MESSAGE_MAX, clipped, genresMatching, preparedArtist, preparedLabel, preparedVenue,
} from "../logic/market";
import { db } from "./backend";
import * as C from "./codec";
import { Store } from "./store";
import { uploadJPEG } from "./uploads";

export const photoPath = (uid: string) => `profiles/${uid}/photo.jpg`;

export const Market = {
  async artist(uid: string): Promise<ArtistProfile | null> {
    const d = C.fields(await getDoc(doc(db, "artists", uid)));
    return d ? C.artist(d) : null;
  },

  async venue(uid: string): Promise<VenueProfile | null> {
    const d = C.fields(await getDoc(doc(db, "venues", uid)));
    return d ? C.venue(d) : null;
  },

  async label(uid: string): Promise<LabelProfile | null> {
    const d = C.fields(await getDoc(doc(db, "labels", uid)));
    return d ? C.label(d) : null;
  },

  async saveLabel(l: LabelProfile, uid: string) {
    await setDoc(doc(db, "labels", uid), C.labelMap(preparedLabel(l, uid)));
  },

  /** Published labels, for Discover's Labels tab, tagging and New message. */
  async labels(): Promise<LabelProfile[]> {
    const snap = await getDocs(query(collection(db, "labels"), where("published", "==", true), orderBy("updatedAt", "desc"), limit(500)));
    return snap.docs.map((d) => C.label(C.fields(d)!));
  },

  async saveArtist(a: ArtistProfile, uid: string) {
    await setDoc(doc(db, "artists", uid), C.artistMap(preparedArtist(a, uid)));
  },

  async saveVenue(v: VenueProfile, uid: string) {
    await setDoc(doc(db, "venues", uid), C.venueMap(preparedVenue(v, uid)));
  },

  uploadPhoto: (file: File, uid: string) => uploadJPEG(file, photoPath(uid), 1024),

  /** Published artists, newest first, optionally of one genre. Further filtering is filterArtists. */
  async artists(genre: string | null): Promise<ArtistProfile[]> {
    const parts = [where("published", "==", true)];
    if (genre) parts.push(where("genres", "array-contains-any", genresMatching(genre)));
    const snap = await getDocs(query(collection(db, "artists"), ...parts, orderBy("updatedAt", "desc"), limit(200)));
    return snap.docs.map((d) => C.artist(C.fields(d)!));
  },

  /** Published venues, for artists' Discover tab and tagging. */
  async venues(): Promise<VenueProfile[]> {
    const snap = await getDocs(query(collection(db, "venues"), where("published", "==", true), orderBy("updatedAt", "desc"), limit(1000)));
    return snap.docs.map((d) => C.venue(C.fields(d)!));
  },

  // MARK: Bookings

  listenBookings(uid: string, role: Role, onChange: (b: Booking[]) => void, onError: () => void = () => {}) {
    return onSnapshot(
      query(collection(db, "bookings"), where(role === "artist" ? "artistId" : "venueId", "==", uid), orderBy("updatedAt", "desc"), limit(300)),
      (snap) => onChange(snap.docs.map((d) => C.booking(C.fields(d)!))),
      onError,
    );
  },

  async request(b: Booking, msg: string) {
    const r = doc(collection(db, "bookings"));
    const x = { ...b, id: r.id };
    await setDoc(r, C.bookingMap(x));
    // A venue's request or an artist's pitch: the message is from whoever asked.
    if (msg.trim()) await Market.send(msg, x.id, x.lastBy);
  },

  /** Accept, decline or cancel. */
  async answer(b: Booking, action: BookingAction, by: string) {
    await updateDoc(doc(db, "bookings", b.id), { status: BookingRules.statusAfter(action), lastBy: by, updatedAt: serverTimestamp() });
  },

  async counter(b: Booking, date: Date, loadIn: Date | null, setMinutes: number, offer: number, by: string) {
    await updateDoc(doc(db, "bookings", b.id), {
      status: "countered", lastBy: by, date: C.ts(date), loadIn: loadIn ? C.ts(loadIn) : deleteField(),
      setMinutes, offer, updatedAt: serverTimestamp(),
    });
  },

  // MARK: Messages inside a booking

  listenMessages(booking: string, onChange: (m: Message[]) => void) {
    return onSnapshot(
      query(collection(db, "bookings", booking, "messages"), orderBy("at"), limitToLast(500)),
      (snap) => onChange(snap.docs.map((d) => C.message(C.fields(d)!))),
      () => {},
    );
  },

  async send(text: string, booking: string, from: string) {
    const r = doc(collection(db, "bookings", booking, "messages"));
    await setDoc(r, { id: r.id, from, text: clipped(text, MESSAGE_MAX), at: serverTimestamp() });
  },

  // MARK: Reports (read them in the Firebase console)

  async report(target: string, kind: string, reason: string, by: string) {
    await addDoc(collection(db, "reports"), { reporter: by, target, kind, reason: clipped(reason, 1000), at: serverTimestamp() });
  },
};

/** The signed-in user's bookings, kept live. */
export const BookingsModel = {
  all: new Store<Booking[]>([]),
  loaded: new Store(false),
  key: "",
  off: null as null | (() => void),

  start(uid: string, role: Role) {
    if (this.key === uid + role) return;
    this.stop();
    this.key = uid + role;
    this.off = Market.listenBookings(uid, role, (b) => {
      this.all.set(b);
      this.loaded.set(true);
    }, () => this.loaded.set(true)); // Don't spin forever if the list can't load (offline, signed out).
  },

  stop() {
    this.off?.();
    this.off = null;
    this.key = "";
    this.all.set([]);
    this.loaded.set(false);
  },
};
