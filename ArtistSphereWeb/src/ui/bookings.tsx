// Discover, booking requests, one booking with its messages, direct messages and the activity list.
// The web version of ui/Bookings.kt.

import { useEffect, useRef, useState } from "preact/hooks";
import {
  Bell, Building2, CircleArrowUp, Disc3, SlidersHorizontal, CircleDollarSign, FileText, Heart, Inbox as InboxIcon, MessageCircle, Music, Plus, Search, Send, SquareUser, Star, UserPlus,
} from "lucide-preact";
import {
  type ArtistKind, type ArtistProfile, type Booking, type BookingAction, type Message, type Service, type VenueProfile,
  ARTIST_KINDS, BookingRules, GENRES, MESSAGE_MAX, VENUE_KINDS, artistKindLabel, hasProfile, isPerformer, roleLabel, rolesLabel,
  bookingStatusLabel, filterArtists, filterVenues, isOpen, otherName, otherParty, searchKey, venueKindLabel, venueProblems, waitingOn,
} from "../logic/market";
import { PayMath, PayRules, money, priceText } from "../logic/payments";
import {
  type DiscoverFilter, type Rating, CAPACITY_CHOICES, PAY_CHOICES, PRICE_CHOICES, RATING_CHOICES, SORTS,
  activeCount, applyToArtists, applyToVenues, needsRatings, newFilter, sortLabel,
} from "../logic/discoverFilter";
import { GENRE_FAMILIES } from "../logic/genres";
import { GigPlan, agreementText, nextShowTime, roomLines, roomOf } from "../logic/gigs";
import { type Identity, type Review, artistIdentity, canReview, venueIdentity } from "../logic/social";
import {
  type Activity, type Chat, ActivityFeed, Inbox, activitySummary, chatIsUnread, chatOther, chatOtherName, chatOtherPhoto, chatOtherRole,
} from "../logic/connect";
import { MarketError, friendly, quietly } from "../data/backend";
import { Connect, ConnectModel } from "../data/connect";
import { BookingsModel, Market } from "../data/market";
import { PayModel } from "../data/pay";
import { Session, blockedStore, cityStore } from "../data/session";
import { Social, SocialModel } from "../data/social";
import { useStore, useStores } from "../data/store";
import { CityField } from "./account";
import {
  Avatar, Button, Card, DateTimeRow, FeatureCard, Thumb, Empty, Field, FormScreen, Footnote, LabeledRow, Loading, MinutesStepper, NumberField,
  Picker, Screen, SectionTitle, Segmented, Stars, Toggle, confirmDialog, fmt, share, useBusy, useNav, showError,
} from "./kit";
import { ArtistProfileView, LabelProfileView, PitchForm, ProfileScreen, ReportBlockMenu, ReviewForm, VenueProfileView } from "./profiles";
import { PlacePicker } from "./media";
import type { Place } from "../data/places";
import { type LabelProfile, books, byLabel, filterLabels, labelKindLabel, labelProblems, whereName } from "../logic/market";
import { labelIdentity } from "../logic/social";
import { PostLoader } from "./feed";
import { PayForm, PayScreen, PaymentDetail, PaymentRow } from "./pay";
import type { ComponentChildren } from "preact";

// MARK: Discover (artists, labels and fans): venues, artists and labels, the ones in your city first

type DiscoverTab = "venues" | "artists" | "labels";
const DISCOVER_TABS: DiscoverTab[] = ["venues", "artists", "labels"];
const discoverTabLabel = (t: DiscoverTab) => ({ venues: "Venues", artists: "Artists", labels: "Labels" })[t];

export function DiscoverScreen() {
  const nav = useNav();
  const blocked = useStore(blockedStore);
  const me = useStore(SocialModel.me);
  // Labels open on Artists (who they book and sign); everyone else on the venue map.
  const [tab, setTab] = useState<DiscoverTab>(Session.role === "label" ? "artists" : "venues");
  const venuesTab = tab === "venues";
  const [demosOnly, setDemosOnly] = useState(false);
  const [labels, setLabels] = useState<LabelProfile[]>([]);
  const [text, setText] = useState("");
  const [filter, setFilter] = useState<DiscoverFilter>(newFilter);
  // Average stars per profile, loaded the first time the filter needs them.
  const [ratings, setRatings] = useState<Record<string, Rating> | null>(null);
  const [venues, setVenues] = useState<VenueProfile[]>([]);
  const [artists, setArtists] = useState<ArtistProfile[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    setLoading(true);
    void (async () => {
      try {
        if (tab === "venues") setVenues(await Market.venues());
        else if (tab === "artists") setArtists(await Market.artists(null));
        else setLabels(await Market.labels());
        setError(null);
      } catch (e) { setError(friendly(e)); }
      setLoading(false);
    })();
  }, [tab]);
  // Fans have no profile, so their city is the private one on their account.
  const fan = Session.role === "fan";
  const fanCity = useStore(cityStore);
  const city = fan ? fanCity : me?.city ?? "";
  useEffect(() => {
    if (needsRatings(filter) && !ratings) void quietly(() => Social.ratingsBySubject()).then((r) => r && setRatings(r));
  }, [needsRatings(filter)]);
  const shownVenues = applyToVenues(filter, filterVenues(venues, { text, city, kind: filter.venueKind, blocked }), ratings ?? {});
  const shownArtists = applyToArtists(filter, filterArtists(artists, { text, city, blocked: new Set([...blocked, Session.me]) }), ratings ?? {});
  const shownLabels = filterLabels(labels, { text, city, demosOnly, blocked: new Set([...blocked, Session.me]) });
  const n = activeCount(filter, !venuesTab);
  const openFilter = () => nav.push(() => <DiscoverFilterScreen start={filter} artists={!venuesTab} onDone={setFilter} />);
  // Discover opens on the venue map (ui/map.tsx, with Leaflet), like the iPhone app; it loads on first use.
  const [onMap, setOnMap] = useState(true);
  const [MapView, setMapView] = useState<typeof import("./map").default | null>(null);
  useEffect(() => {
    if (onMap && !MapView) void import("./map").then((m) => setMapView(() => m.default)).catch((e) => { setError(friendly(e)); setOnMap(false); });
  }, [onMap]);
  return (
    <Screen title="Discover" back={false} tabRoot
      left={tab !== "labels" ? <button class="text-btn" onClick={openFilter}><SlidersHorizontal size={18} /> {n > 0 ? `Filter (${n})` : "Filter"}</button> : undefined}>
      <div class="pad column">
        {fan && (
          <>
            <SectionTitle>Near you</SectionTitle>
            <CityField />
            <Footnote>{city ? `Venues and artists in ${city} come first.` : "Add your city to see venues and artists there first."}</Footnote>
          </>
        )}
        <SearchField text={text} onInput={setText}
          placeholder={tab === "venues" ? "Venue, city or genre" : tab === "labels" ? "Label, city, genre or artist" : "Name, genre or style"} />
        <Segmented options={DISCOVER_TABS} selected={tab} text={discoverTabLabel} onSelect={setTab} />
        {tab === "labels" && <Toggle label="Taking demos" checked={demosOnly} onChange={setDemosOnly} />}
        {tab !== "labels" && (n > 0 || filter.sort !== "recommended") && (
          <div class="row">
            <button class="text-btn" onClick={openFilter}><SlidersHorizontal size={16} /> {n > 0 ? `${n} filter${n === 1 ? "" : "s"} on` : sortLabel(filter.sort, !venuesTab)}</button>
            <span class="grow" />
            <button class="text-btn muted" onClick={() => setFilter(newFilter())}>Clear</button>
          </div>
        )}
        {venuesTab && <Segmented options={[false, true]} selected={onMap} text={(m) => (m ? "Map" : "List")} onSelect={setOnMap} />}
      </div>
      {venuesTab && onMap ? (
        MapView ? <MapView venues={shownVenues} city={city} onOpenVenue={(v) => nav.push(() => <VenueProfileView venue={v} />)}
          onAskToBook={(v) => nav.push(() => <PitchForm venue={v} />)} /> : <Loading />
      ) : tab === "labels" ? (
        <>
          {shownLabels.length === 0 && (loading ? <Loading /> : <Empty title="No labels found" icon={<Disc3 size={40} />} detail={error ?? "Try another search. Labels are new on Artist Sphere, and more join every week."} />)}
          <div class="list">{shownLabels[0] && (() => { const l = shownLabels[0]; return <FeatureCard title={l.name} url={l.photoURL} tag={l.acceptingDemos ? "Taking demos" : "Featured"}
            subtitle={[labelKindLabel(l.kind), l.city, l.genres.slice(0, 2).join(", ")].filter(Boolean).join(" · ")} onClick={() => nav.push(() => <LabelProfileView label={l} />)} />; })()}
            {shownLabels.slice(1).map((l) => <LabelRow l={l} onClick={() => nav.push(() => <LabelProfileView label={l} />)} />)}</div>
        </>
      ) : venuesTab ? (
        <>
          {shownVenues.length === 0 && (loading ? <Loading /> : <Empty title="No venues found" icon={<Building2 size={40} />} detail={error ?? "Try changing the filter or search. New venues join every week."} />)}
          <div class="list">{shownVenues[0] && (() => { const v = shownVenues[0]; return <FeatureCard title={v.name} url={v.photoURL} tag="Featured"
            subtitle={[venueKindLabel(v.kind), v.city, v.capacity > 0 ? `${v.capacity} cap` : ""].filter(Boolean).join(" · ")} onClick={() => nav.push(() => <VenueProfileView venue={v} />)} />; })()}
            {shownVenues.slice(1).map((v) => <VenueRow v={v} onClick={() => nav.push(() => <VenueProfileView venue={v} />)} />)}</div>
        </>
      ) : (
        <>
          {shownArtists.length === 0 && (loading ? <Loading /> : <Empty title="No artists found" icon={<Music size={40} />} detail={error ?? "Try changing the filter or search."} />)}
          <div class="list">{shownArtists[0] && (() => { const a = shownArtists[0]; return <FeatureCard title={a.name} url={a.photoURL} tag="Featured"
            subtitle={[rolesLabel(a), a.city, a.minPrice > 0 ? `from ${money(a.minPrice)}` : ""].filter(Boolean).join(" · ")} onClick={() => nav.push(() => <ArtistProfileView artist={a} />)} />; })()}
            {shownArtists.slice(1).map((a) => <ArtistRow a={a} onClick={() => nav.push(() => <ArtistProfileView artist={a} />)} />)}</div>
        </>
      )}
    </Screen>
  );
}

/** Discover's filter: sort, rating, genre, price and type for artists; pay, type and size for venues. */
function DiscoverFilterScreen({ start, artists, onDone }: { start: DiscoverFilter; artists: boolean; onDone: (f: DiscoverFilter) => void }) {
  const nav = useNav();
  const [f, setF] = useState(start);
  const set = (p: Partial<DiscoverFilter>) => setF({ ...f, ...p });
  return (
    <Screen title="Filter"
      left={<button class="text-btn" onClick={() => setF(newFilter())}>Clear</button>}
      actions={<button class="text-btn strong" onClick={() => { onDone(f); nav.pop(); }}>Done</button>}>
      <div class="pad column">
        <SectionTitle>Sort by</SectionTitle>
        <Picker label="Sort" options={SORTS} selected={f.sort} text={(s) => sortLabel(s, artists)} onSelect={(s) => set({ sort: s })} />
        <SectionTitle>Reviews</SectionTitle>
        <Picker label="Rating" options={RATING_CHOICES} selected={f.minRating} text={(r) => (r === 0 ? "Any rating" : `${r} stars and up`)} onSelect={(r) => set({ minRating: r })} />
        <SectionTitle>Genre</SectionTitle>
        <label class="field select">
          <select value={f.genre ?? ""} onChange={(e) => set({ genre: e.currentTarget.value || null })}>
            <option value="">Any genre</option>
            {GENRE_FAMILIES.map((fam) => (
              <optgroup label={fam.name}>
                {fam.genres.map((g, i) => <option value={g}>{i === 0 && fam.genres.length > 1 ? `${g} (all)` : g}</option>)}
              </optgroup>
            ))}
          </select>
          <span>Genre</span>
        </label>
        {artists ? (
          <>
            <SectionTitle>Service needed</SectionTitle>
            <label class="field select">
              <select value={f.artistKind ?? ""} onChange={(e) => set({ artistKind: (e.currentTarget.value || null) as ArtistKind | null })}>
                <option value="">Any type</option>
                <optgroup label="Performers">{ARTIST_KINDS.filter((k) => isPerformer(k[0])).map((k) => <option value={k[0]}>{k[1]}</option>)}</optgroup>
                <optgroup label="Crew and staff">{ARTIST_KINDS.filter((k) => !isPerformer(k[0]) && k[0] !== "other").map((k) => <option value={k[0]}>{k[1]}</option>)}</optgroup>
                <option value="other">{artistKindLabel("other")}</option>
              </select>
              <span>Type</span>
            </label>
            <Field label="Service" value={f.service} placeholder="e.g. wedding, 3 hours, open bar" onInput={(v) => set({ service: v })} />
            <SectionTitle>Price</SectionTitle>
            <Picker label="Starting price" options={PRICE_CHOICES} selected={f.maxPrice} text={(p) => (p === 0 ? "Any price" : `Up to ${money(p)}`)} onSelect={(p) => set({ maxPrice: p })} />
          </>
        ) : (
          <>
            <SectionTitle>Venue</SectionTitle>
            <Picker label="Type" options={[null, ...VENUE_KINDS.map((k) => k[0])]} selected={f.venueKind} text={(k) => (k ? venueKindLabel(k) : "Any type")} onSelect={(k) => set({ venueKind: k })} />
            <Picker label="Size" options={CAPACITY_CHOICES} selected={f.minCapacity} text={(c) => (c === 0 ? "Any size" : `Holds ${c}+`)} onSelect={(c) => set({ minCapacity: c })} />
            <Picker label="Pays" options={PAY_CHOICES} selected={f.minPay} text={(p) => (p === 0 ? "Any pay" : `${money(p)}+ a gig`)} onSelect={(p) => set({ minPay: p })} />
          </>
        )}
      </div>
    </Screen>
  );
}

/** The venues' Discover tab: search artists by genre, type and budget. */
export function FindArtistsScreen() {
  const nav = useNav();
  const blocked = useStore(blockedStore);
  const [results, setResults] = useState<ArtistProfile[]>([]);
  const [genre, setGenre] = useState<string | null>(null);
  const [kind, setKind] = useState<ArtistKind | null>(null);
  const [text, setText] = useState("");
  const [maxPrice, setMaxPrice] = useState(0);
  const [city, setCity] = useState("");
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    setLoading(true);
    void (async () => {
      try { setResults(await Market.artists(genre)); setError(null); } catch (e) { setError(friendly(e)); }
      setLoading(false);
    })();
  }, [genre]);
  // Artists from the venue's own city come first.
  useEffect(() => { void quietly(() => Market.venue(Session.me)).then((v) => setCity(v?.city ?? "")); }, []);
  const shown = filterArtists(results, { text, city, maxPrice, kind, blocked });
  return (
    <Screen title="Find artists" back={false}>
      <div class="pad column">
        <SearchField text={text} onInput={setText} placeholder="Name, genre or style" />
        <div class="filters">
          <Picker label="Genre" options={[null, ...GENRES]} selected={genre} text={(g) => g ?? "Any genre"} onSelect={setGenre} />
          <Picker label="Type" options={[null, ...ARTIST_KINDS.map((k) => k[0])]} selected={kind} text={(k) => (k ? artistKindLabel(k) : "Any type")} onSelect={setKind} />
          <Picker label="Budget" options={[0, 100, 200, 300, 500, 750, 1000, 2000]} selected={maxPrice} text={(p) => (p === 0 ? "Any budget" : `Up to ${money(p)}`)} onSelect={setMaxPrice} />
        </div>
      </div>
      {shown.length === 0 && (loading ? <Loading /> : <Empty title="No artists found" icon={<Music size={40} />} detail={error ?? "Try another genre or a wider budget. New artists join every week."} />)}
      <div class="list">{shown.map((a) => <ArtistRow a={a} onClick={() => nav.push(() => <ArtistProfileView artist={a} />)} />)}</div>
    </Screen>
  );
}

export const SearchField = ({ text, onInput, placeholder }: { text: string; onInput: (v: string) => void; placeholder: string }) => (
  <label class="search"><Search size={18} /><input type="search" value={text} placeholder={placeholder} onInput={(e) => onInput(e.currentTarget.value)} /></label>
);

function VenueRow({ v, onClick }: { v: VenueProfile; onClick: () => void }) {
  return (
    <button class="list-row" onClick={onClick}>
      <Thumb url={v.photoURL} name={v.name} />
      <span class="grow">
        <b>{v.name}</b>
        <small class="muted block">{[venueKindLabel(v.kind), v.city, v.unclaimed ? "Not on Artist Sphere yet" : ""].filter(Boolean).join(" · ")}</small>
        {v.genres.length > 0 && <small class="muted block">{v.genres.slice(0, 3).join(", ")}</small>}
      </span>
      <span class="end">
        {v.capacity > 0 && <small class="muted block">{v.capacity} cap</small>}
        {v.typicalPay && <b class="small">{v.typicalPay}</b>}
      </span>
    </button>
  );
}

function LabelRow({ l, onClick }: { l: LabelProfile; onClick: () => void }) {
  return (
    <button class="list-row" onClick={onClick}>
      <Thumb url={l.photoURL} name={l.name} />
      <span class="grow">
        <b>{l.name}</b>
        <small class="muted block">{[labelKindLabel(l.kind), l.city, l.unclaimed ? "Not on Artist Sphere yet" : ""].filter(Boolean).join(" · ")}</small>
        {l.genres.length > 0 && <small class="muted block">{l.genres.slice(0, 3).join(", ")}</small>}
      </span>
      {l.acceptingDemos && !l.unclaimed && <span class="end"><b class="small ok">Demos open</b></span>}
    </button>
  );
}

function ArtistRow({ a, onClick }: { a: ArtistProfile; onClick: () => void }) {
  return (
    <button class="list-row" onClick={onClick}>
      <Thumb url={a.photoURL} name={a.name} />
      <span class="grow">
        <b>{a.name}</b>
        <small class="muted block">{[rolesLabel(a), a.city].filter(Boolean).join(" · ")}</small>
        <small class="muted block">{a.genres.slice(0, 3).join(", ")}</small>
      </span>
      {a.minPrice > 0 && <span class="end"><small class="muted block">from</small><b>{money(a.minPrice)}</b></span>}
    </button>
  );
}

// MARK: Requesting

/** A venue (or label) asking an artist. `date`: the day from an artist's open-date post, if booking from one.
 * A label also picks where the show is. */
export function BookingRequestForm({ artist, service, date }: { artist: ArtistProfile; service: Service | null; date?: Date | null }) {
  const nav = useNav();
  const isLabel = Session.role === "label";
  const [place, setPlace] = useState<Place | null>(null);
  const [serviceId, setServiceId] = useState(service?.id ?? "");
  const [start, setStart] = useState(date ?? nextShowTime());
  const [loadIn, setLoadIn] = useState<Date | null>(null);
  const [setMinutes, setSetMinutes] = useState(service?.minutes ?? 60);
  const [offer, setOffer] = useState(service?.price ?? 0);
  const [message, setMessage] = useState("");
  const [busy, run] = useBusy();
  const send = () => run(async () => {
    const uid = Session.me;
    if (isLabel) {
      if (!place) throw new MarketError(`Pick where the show is, so ${artist.name} knows where to go.`);
      const l = await Market.label(uid);
      if (!l || labelProblems(l).length) throw new MarketError(`Set up your label's page first (Profile tab), so ${artist.name} knows who's asking.`);
      const ls = artist.services.find((x) => x.id === serviceId);
      await Market.request({
        id: "", venueId: uid, artistId: artist.id, venueName: l.name, artistName: artist.name, venueAddress: place.address.slice(0, 300),
        venueLatitude: place.latitude, venueLongitude: place.longitude, venueContactName: l.contactName, venuePhone: l.phone, venueEmail: l.email,
        serviceName: ls?.name ?? "", date: start, loadIn, setMinutes, offer, status: "pending", lastBy: uid, createdAt: new Date(), updatedAt: new Date(),
        bookerRole: "label", placeName: place.name.trim().slice(0, 120),
      }, message);
      nav.pop();
      return;
    }
    const v = await Market.venue(uid);
    if (!v || venueProblems(v).length) throw new MarketError(`Set up your venue profile first (Profile tab), so ${artist.name} knows who's asking.`);
    const s = artist.services.find((x) => x.id === serviceId);
    await Market.request({
      id: "", venueId: uid, artistId: artist.id, venueName: v.name, artistName: artist.name, venueAddress: v.address,
      venueLatitude: v.latitude, venueLongitude: v.longitude, venueContactName: v.contactName, venuePhone: v.phone, venueEmail: v.email,
      serviceName: s?.name ?? "", date: start, loadIn, setMinutes, offer, status: "pending", lastBy: uid, createdAt: new Date(), updatedAt: new Date(),
    }, message);
    nav.pop();
  }, "Couldn't send");
  const picked = artist.services.find((x) => x.id === serviceId) ?? artist.services[0];
  return (
    <FormScreen title="Booking request" confirm="Send" busy={busy} confirmEnabled={offer >= 0} onConfirm={send}>
      {isLabel && (
        <>
          <SectionTitle>Where's the show?</SectionTitle>
          <LabeledRow label={place?.name ?? "Find the venue on the map"} value={place?.address ?? ""}
            onClick={() => nav.push(() => <PlacePicker prompt="Find the venue" picked={setPlace} />)} />
          <Footnote>Goes in {artist.name}'s gig tracker with your contact details.</Footnote>
        </>
      )}
      <SectionTitle>Book {artist.name}</SectionTitle>
      {picked && (
        <Picker label="Service" options={artist.services} selected={picked} text={(s) => `${s.name} · ${priceText(s.price)}`} onSelect={(s) => {
          setServiceId(s.id);
          setSetMinutes(s.minutes);
          if (s.price > 0) setOffer(s.price);
        }} />
      )}
      <TimesFields start={start} onStart={setStart} loadIn={loadIn} onLoadIn={setLoadIn} minutes={setMinutes} onMinutes={setSetMinutes} />
      <NumberField value={offer} onChange={setOffer} label="Your offer" />
      {(() => {
        const cents = PayMath.cents(offer);
        return cents >= PayMath.MIN_CENTS && cents <= PayMath.MAX_CENTS && (
          <Footnote>{artist.name} keeps all {PayMath.format(cents)}. You'd pay {PayMath.format(PayMath.bankQuote(cents).total)} from a bank account or {PayMath.format(PayMath.quote(cents).total)} by card, once the gig is booked.</Footnote>
        );
      })()}
      <SectionTitle>Message</SectionTitle>
      <Field value={message} onInput={setMessage} label="Message" multiline rows={4} max={MESSAGE_MAX} />
      <Footnote>The night, the crowd, what you need. {artist.name} can accept, decline or send a counter offer.</Footnote>
    </FormScreen>
  );
}

/** The labels' Bookings tab: their requests, with the payments they've sent a click away. */
export function LabelBookingsScreen() {
  const nav = useNav();
  return <BookingsList asTab actions={<button class="text-btn icon" onClick={() => nav.push(() => <PayScreen />)}><CircleDollarSign size={18} />Payments</button>} />;
}

/** Set start, an optional load-in, and the set length. */
function TimesFields(p: { start: Date; onStart: (d: Date) => void; loadIn: Date | null; onLoadIn: (d: Date | null) => void; minutes: number; onMinutes: (m: number) => void }) {
  return (
    <>
      <DateTimeRow label="Set starts" value={p.start} onChange={p.onStart} notBefore={new Date()} />
      <Toggle label="Load-in time" checked={p.loadIn != null} onChange={(on) => p.onLoadIn(on ? new Date(p.start.getTime() - 3600_000) : null)} />
      {p.loadIn && <DateTimeRow label="Load-in" value={p.loadIn} onChange={p.onLoadIn} />}
      <MinutesStepper label="Set length" minutes={p.minutes} onChange={p.onMinutes} />
    </>
  );
}

// MARK: The list of requests

/** Every booking, grouped by who has to answer. The venues' Requests tab; at the top of Gigs for artists. */
export function BookingsList({ asTab, actions }: { asTab?: boolean; actions?: ComponentChildren }) {
  const nav = useNav();
  const all = useStore(BookingsModel.all);
  const loaded = useStore(BookingsModel.loaded);
  const blocked = useStore(blockedStore);
  const me = Session.me;
  const list = all.filter((b) => !blocked.has(otherParty(b, me)));
  const today = new Date();
  today.setHours(0, 0, 0, 0);
  const waiting = list.filter((b) => waitingOn(b, me));
  const open = list.filter((b) => isOpen(b.status) && !waitingOn(b, me));
  const booked = list.filter((b) => b.status === "accepted" && b.date >= today);
  const rest = list.filter((b) => !isOpen(b.status) && !booked.includes(b));
  return (
    <Screen title="Requests" back={!asTab} actions={actions} tabRoot={asTab}>
      {loaded && list.length === 0 && (
        <Empty title="No booking requests yet" icon={<InboxIcon size={40} />}
          detail={Session.role === "artist" ? "Pitch a venue (Discover tab), answer a gig opening in your feed, or post your open dates. Venues and labels can also find you."
            : Session.role === "label" ? "Find an artist in Discover and click Request a booking, or book one from an open date in your feed."
            : "Find an artist and click Request a booking, or post a gig opening and let artists come to you."} />
      )}
      {!loaded && <Loading />}
      {([["Waiting on you", waiting], ["Waiting on them", open], ["Booked", booked], ["Past and closed", rest]] as const).map(([title, items]) => items.length > 0 && (
        <>
          <div class="pad-x"><SectionTitle>{title}</SectionTitle></div>
          <div class="list">{items.map((b) => <BookingRow b={b} me={me} onClick={() => nav.push(() => <BookingDetail id={b.id} />)} />)}</div>
        </>
      ))}
    </Screen>
  );
}

function BookingRow({ b, me, onClick }: { b: Booking; me: string; onClick: () => void }) {
  const tone = b.status === "accepted" ? "good" : waitingOn(b, me) ? "warn" : "muted";
  return (
    <button class="list-row" onClick={onClick}>
      <span class="grow">
        <b>{otherName(b, me)}</b>
        <small class="muted block">{fmt.dateTime(b.date)}</small>
        {b.serviceName && <small class="muted block">{b.serviceName}</small>}
      </span>
      <span class="end"><span>{money(b.offer)}</span><small class={`block bold ${tone}`}>{bookingStatusLabel[b.status]}</small></span>
    </button>
  );
}

// MARK: One booking

function BookingDetail({ id }: { id: string }) {
  const nav = useNav();
  const all = useStore(BookingsModel.all);
  useStores(PayModel.payments);
  const me = Session.me;
  const booking = all.find((b) => b.id === id);
  const [messages, setMessages] = useState<Message[]>([]);
  const [draft, setDraft] = useState("");
  const [artist, setArtist] = useState<ArtistProfile | null>(null);
  const [venue, setVenue] = useState<VenueProfile | null>(null);
  const [label, setLabel] = useState<LabelProfile | null>(null);
  const [myReview, setMyReview] = useState<Review | null>(null);
  const [reviewChecked, setReviewChecked] = useState(false);
  const [busy, run] = useBusy();
  useEffect(() => Market.listenMessages(id, setMessages), [id]);
  useEffect(() => {
    if (!booking) return;
    void (async () => {
      if (books(Session.role)) setArtist((await quietly(() => Market.artist(booking.artistId))) ?? null);
      // Both sides need the venue, for the agreement's stage and sound. A label's booking has no room.
      if (byLabel(booking)) setLabel((await quietly(() => Market.label(booking.venueId))) ?? null);
      else setVenue((await quietly(() => Market.venue(booking.venueId))) ?? null);
      if (canReview(booking, me)) {
        setMyReview(await Social.review(booking.id, me));
        setReviewChecked(true);
      }
    })();
  }, [id, !!booking]);
  if (!booking) return <Screen title="Booking"><Empty title="Booking not available" icon={<InboxIcon size={40} />} /></Screen>;

  const actions = BookingRules.actions(booking, me);
  const other = otherName(booking, me);
  async function act(a: BookingAction) {
    if (a === "counter") { nav.push(() => <CounterForm booking={booking!} />); return; }
    const when = fmt.dateTime(booking!.date);
    const msg = a === "accept"
      ? (me === booking!.venueId ? `Book ${booking!.artistName} for ${money(booking!.offer)} on ${when}? It goes in their gig tracker.`
        : `Book this gig for ${money(booking!.offer)} on ${when}?`)
      : a === "decline" ? "Turn down this request?"
        : booking!.status === "accepted" ? "Cancel a confirmed gig? Let them know why in a message." : "Withdraw your offer?";
    const label = BookingRules.label(a, booking!, me, money(booking!.offer));
    if (await confirmDialog(label, msg, label, a !== "accept")) await run(() => Market.answer(booking!, a, me));
  }
  const paid = PayModel.forBooking(booking.id);
  const send = () => {
    const text = draft;
    setDraft("");
    void run(() => Market.send(text, booking.id, me));
  };
  return (
    <Screen title={bookingStatusLabel[booking.status]} actions={<ReportBlockMenu target={otherParty(booking, me)} kind={`booking:${booking.id}`} name={other} onBlocked={() => nav.pop()} />}
      bottom={<MessageComposer draft={draft} setDraft={setDraft} onSend={send} />}>
      <div class="pad column">
        <BookingStub booking={booking} me={me} />
        {/* The rest of the details (the stub has the offer, time, length, place and status). */}
        {(booking.loadIn || booking.serviceName) && (
          <Card>
            {booking.loadIn && <LabeledRow label="Load-in" value={fmt.time(booking.loadIn)} />}
            {booking.serviceName && <LabeledRow label="Service" value={booking.serviceName} />}
          </Card>
        )}
        {isOpen(booking.status) && !waitingOn(booking, me) && <Footnote>Waiting for {other} to answer.</Footnote>}
        {actions.length > 0 && (
          <div class="column tight">
            {actions.map((a) => <Button kind={a === "accept" ? "primary" : "secondary"} disabled={busy} onClick={() => void act(a)}>{BookingRules.label(a, booking, me, money(booking.offer))}</Button>)}
            {Session.role === "artist" && actions.includes("accept") && <Footnote>Accepting adds the gig to your Gigs tab with the venue, pay, contact and times filled in.</Footnote>}
          </div>
        )}
        {/* What the venue provides, and the whole agreement to share. Before the booking is accepted
            it's a draft: accepting is both sides agreeing to it. */}
        {(booking.status === "accepted" || isOpen(booking.status)) && (() => {
          const accepted = booking.status === "accepted";
          const room = venue ? roomOf(venue) : null;
          const lines = room ? roomLines(room) : [];
          return (
            <>
              <SectionTitle>{accepted ? "Gig agreement" : "Draft agreement"}</SectionTitle>
              <Card>
                {lines.map(([k, v]) => <LabeledRow label={k} value={v} />)}
                {venue && lines.length === 0 && <Footnote>{booking.venueName} hasn't listed its stage or sound yet. Ask in a message.</Footnote>}
                <button class="text-btn icon" onClick={() => void share(agreementText(booking, room, money), `Gig agreement: ${booking.artistName} at ${booking.venueName}`)}>
                  <FileText size={18} />{accepted ? "Share agreement" : "Share draft agreement"}
                </button>
              </Card>
              <Footnote>{accepted
                ? "Pay, times, what the venue provides and how changes and cancelling work, all in one place. Save it or send it to your band."
                : "When this is accepted, these terms are what both sides agreed to. Anything else you need, ask for it in a message or a counter offer."}</Footnote>
            </>
          );
        })()}
        {booking.status === "accepted" && (
          <>
            <SectionTitle>Payment</SectionTitle>
            <Card>
              {paid.map((p) => <PaymentRow p={p} me={me} onClick={() => nav.push(() => <PaymentDetail p={p} />)} />)}
              {/* The venue pays the artist; the artist just sees the payment arrive. */}
              {PayRules.canPay(Session.role) ? (
                <button class="text-btn icon" onClick={() => {
                  // Offered the agreed fee less what the venue has already sent.
                  const sent = paid.filter((p) => p.from === me && p.status === "succeeded").reduce((s, p) => s + p.amount, 0);
                  const left = Math.max(0, PayMath.cents(booking.offer) - sent);
                  const note = booking.serviceName ? `${booking.serviceName}, ${fmt.date(booking.date)}` : `Gig on ${fmt.date(booking.date)}`;
                  const person = { uid: booking.artistId, name: booking.artistName, role: "artist" as const, photoURL: "" };
                  nav.push(() => <PayForm person={person} amount={PayMath.dollars(left)} bookingId={booking.id} startNote={note} />);
                }}><CircleDollarSign size={18} />Pay {other}</button>
              ) : paid.length === 0 && <div class="pad"><Footnote>No payment yet.</Footnote></div>}
            </Card>
            <Footnote>{PayRules.canPay(Session.role)
              ? "Pay the artist through Artist Sphere from your bank account or by card. They get the full amount, and the gig is marked paid in their tracker."
              : `When ${booking.venueName} pays you through Artist Sphere, it shows here and the gig is marked paid in your tracker. Set up payouts in the Pay tab so the money has somewhere to go.`}</Footnote>
          </>
        )}
        {canReview(booking, me) && reviewChecked && (myReview
          ? <p>Your review <Stars value={myReview.stars} /></p>
          : (
            <div>
              <button class="text-btn icon" onClick={() => nav.push(() => <ReviewForm booking={booking} onDone={setMyReview} />)}><Star size={18} />Rate {other}</button>
              <Footnote>Reviews show on profiles and help artists and venues pick who to work with.</Footnote>
            </div>
          ))}
        {artist && <button class="text-btn" onClick={() => nav.push(() => <ArtistProfileView artist={artist} />)}>View {artist.name}'s profile</button>}
        {venue && Session.role === "artist" && <button class="text-btn" onClick={() => nav.push(() => <VenueProfileView venue={venue} />)}>View {venue.name}</button>}
        {label && Session.role === "artist" && <button class="text-btn" onClick={() => nav.push(() => <LabelProfileView label={label} />)}>View {label.name}</button>}
        <SectionTitle>Messages</SectionTitle>
        {messages.length === 0 && <Footnote>No messages yet.</Footnote>}
        <div class="messages">{messages.map((m) => <MessageBubble m={m} mine={m.from === me} />)}</div>
      </div>
    </Screen>
  );
}

function MessageComposer({ draft, setDraft, onSend, disabled }: { draft: string; setDraft: (s: string) => void; onSend: () => void; disabled?: boolean }) {
  return (
    <form class="composer" onSubmit={(e) => { e.preventDefault(); if (draft.trim()) onSend(); }}>
      <textarea rows={1} placeholder="Message" value={draft} maxLength={MESSAGE_MAX} disabled={disabled}
        onInput={(e) => setDraft(e.currentTarget.value)}
        onKeyDown={(e) => { if (e.key === "Enter" && !e.shiftKey) { e.preventDefault(); if (draft.trim()) onSend(); } }} />
      <button class="icon-btn accent" aria-label="Send" disabled={!draft.trim() || disabled}><CircleArrowUp size={30} /></button>
    </form>
  );
}

export function MessageBubble({ m, mine }: { m: Message; mine: boolean }) {
  return (
    <div class={"bubble-row" + (mine ? " mine" : "")}>
      <div class="bubble pre">{m.text}</div>
      <small class="muted">{fmt.dateTime(m.at)}</small>
    </div>
  );
}

function CounterForm({ booking }: { booking: Booking }) {
  const nav = useNav();
  const [date, setDate] = useState(booking.date);
  const [loadIn, setLoadIn] = useState(booking.loadIn);
  const [setMinutes, setSetMinutes] = useState(booking.setMinutes);
  const [offer, setOffer] = useState(booking.offer);
  const [note, setNote] = useState("");
  const [busy, run] = useBusy();
  return (
    <FormScreen title="Counter offer" confirm="Send" busy={busy} confirmEnabled={offer >= 0} onConfirm={() => run(async () => {
      await Market.counter(booking, date, loadIn, setMinutes, offer, Session.me);
      const summary = `Counter offer: ${money(offer)}, ${fmt.dateTime(date)}.`;
      await Market.send(note.trim() ? `${summary}\n${note}` : summary, booking.id, Session.me);
      nav.pop();
    }, "Couldn't send")}>
      <SectionTitle>Change what you need</SectionTitle>
      <NumberField value={offer} onChange={setOffer} label="Offer" />
      <TimesFields start={date} onStart={setDate} loadIn={loadIn} onLoadIn={setLoadIn} minutes={setMinutes} onMinutes={setSetMinutes} />
      <Field value={note} onInput={setNote} label="Why (optional)" multiline rows={3} />
    </FormScreen>
  );
}

// MARK: Messages

/** All my conversations, newest first, with a search and a + to start a new one. */
export function InboxScreen() {
  const nav = useNav();
  const chats = useStore(ConnectModel.chats);
  const blocked = useStore(blockedStore);
  const [search, setSearch] = useState("");
  const me = Session.me;
  const all = Inbox.visible(chats, me, blocked);
  const key = searchKey(search);
  const list = key ? all.filter((c) => searchKey(`${chatOtherName(c, me)} ${c.lastText}`).includes(key)) : all;
  return (
    <Screen title="Messages" tabRoot actions={
      <button class="icon-btn" aria-label="New message" title="New message" onClick={() => nav.push(() => <NewMessageScreen />)}><Plus size={24} /></button>
    }>
      {all.length > 0 && <div class="pad"><SearchField text={search} onInput={setSearch} placeholder="Search messages" /></div>}
      {all.length > 0 && list.length === 0 && <Empty title="No results" icon={<Search size={40} />} detail={`Nothing matches "${search}".`} />}
      {all.length === 0 && (
        <Empty title="No messages yet" icon={<Send size={40} />}
          detail={Session.role === "artist" ? "Open any venue or artist and click Message to say hi, ask about the room or plan a night together."
            : Session.role === "venue" ? "Open any artist and click Message to ask about their sound, their dates or their price."
            : Session.role === "label" ? "Open any artist and click Message to talk releases, dates or a booking. Demos artists send you land here too."
              : "Click + to message any artist or venue to ask about a show."} />
      )}
      <div class="list">
        {list.map((c) => {
          const unread = chatIsUnread(c, me);
          return (
            <button class="list-row" onClick={() => nav.push(() => <ChatScreen chat={c} />)}>
              <Avatar url={chatOtherPhoto(c, me)} name={chatOtherName(c, me)} size={48} />
              <span class="grow">
                <span class="spread"><b>{chatOtherName(c, me)}</b><small class="muted">{fmt.relative(c.lastAt)}</small></span>
                <small class={"block clamp2" + (unread ? " bold" : " muted")}>{(c.lastFrom === me ? "You: " : "") + c.lastText}</small>
              </span>
              {unread && <span class="dot" />}
            </button>
          );
        })}
      </div>
    </Screen>
  );
}

/**
 * Pick anyone to message: every listed artist and venue, searchable (fans have no profiles to find,
 * so they're reached by replying). Picking one opens the chat in its place.
 */
function NewMessageScreen() {
  const nav = useNav();
  const blocked = useStore(blockedStore);
  const [people, setPeople] = useState<Identity[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [search, setSearch] = useState("");
  useEffect(() => {
    void (async () => {
      try {
        const [artists, venues] = await Promise.all([Market.artists(null), Market.venues()]);
        // Labels came later: if they can't load, everyone else still shows.
        const labels = (await quietly(() => Market.labels())) ?? [];
        const list = [...artists.map(artistIdentity), ...venues.map(venueIdentity), ...labels.map(labelIdentity)];
        setPeople(list.sort((a, b) => a.name.localeCompare(b.name)));
      } catch (e) { setError(friendly(e)); setPeople([]); }
    })();
  }, []);
  const key = searchKey(search);
  const shown = (people ?? []).filter((p) => p.uid !== Session.me && !blocked.has(p.uid) && (!key || searchKey(`${p.name} ${p.city}`).includes(key)));
  return (
    <Screen title="New message">
      <div class="pad"><SearchField text={search} onInput={setSearch} placeholder="Search artists, venues and labels" /></div>
      {people === null ? <Loading /> : shown.length === 0 && (
        <Empty title={search ? "No results" : "Nobody to show"} icon={<UserPlus size={40} />}
          detail={error ?? (search ? `Nothing matches "${search}".` : "Artists, venues and labels show up here once they publish a profile.")} />
      )}
      <div class="list">
        {shown.map((p) => (
          <button class="list-row" onClick={() => { nav.pop(); nav.push(() => <ChatOpener target={p} />); }}>
            <Avatar url={p.photoURL} name={p.name} size={44} />
            <span class="grow"><b>{p.name}</b><small class="muted block">{[roleLabel(p.role), p.city].filter(Boolean).join(" · ")}</small></span>
          </button>
        ))}
      </div>
    </Screen>
  );
}

export function ChatScreen({ chat }: { chat: Chat }) {
  const nav = useNav();
  const blocked = useStore(blockedStore);
  const me = Session.me;
  const other = chatOther(chat, me);
  const [messages, setMessages] = useState<Message[]>([]);
  const [draft, setDraft] = useState("");
  const end = useRef<HTMLDivElement>(null);
  useEffect(() => {
    void Connect.markRead(chat.id, me);
    return Connect.listenMessages(chat.id, setMessages);
  }, [chat.id]);
  useEffect(() => {
    end.current?.scrollIntoView({ block: "end" });
    if (messages.length && messages[messages.length - 1].from !== me && !document.hidden) void Connect.markRead(chat.id, me);
  }, [messages]);
  const isBlocked = blocked.has(other);
  const linked = hasProfile(chatOtherRole(chat, me));
  const send = () => {
    const text = draft;
    setDraft("");
    Connect.send(text, chat.id, me).catch((e) => { setDraft(text); void showError(e, "Couldn't send"); });
  };
  return (
    <Screen title={chatOtherName(chat, me)} actions={<ReportBlockMenu target={other} kind={`chat:${chat.id}`} name={chatOtherName(chat, me)} />}
      bottom={isBlocked
        ? <div class="pad"><Footnote>You blocked {chatOtherName(chat, me)}. Unblock in Profile → Settings → Blocked to message again.</Footnote></div>
        : <MessageComposer draft={draft} setDraft={setDraft} onSend={send} />}>
      {/* Fans have no profile page, so their name is just a header. */}
      <button class="chat-head plain" disabled={!linked} onClick={() => linked && nav.push(() => <ProfileScreen uid={other} role={chatOtherRole(chat, me)} />)}>
        <Avatar url={chatOtherPhoto(chat, me)} name={chatOtherName(chat, me)} size={64} />
        <b>{chatOtherName(chat, me)}</b>
        {linked ? <span class="accent small">View profile</span> : <span class="muted small">{roleLabel(chatOtherRole(chat, me))}</span>}
        {messages.length === 0 && <Footnote>Say hi. Keep it about gigs and music: messages can be reported.</Footnote>}
      </button>
      <div class="messages pad">{messages.map((m) => <MessageBubble m={m} mine={m.from === me} />)}</div>
      <div ref={end} />
    </Screen>
  );
}

/** Opens (or starts) the chat with someone, then shows it. */
export function ChatOpener({ target }: { target: Identity }) {
  const [chat, setChat] = useState<Chat | null>(null);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    void (async () => {
      try {
        if (!SocialModel.me.get()) await SocialModel.refresh();
        const me = SocialModel.me.get();
        if (!me) setError(Session.role === "fan"
          ? `Add your name in the Profile tab first, so ${target.name} knows who's writing.`
          : `Set up your profile first (Profile tab), so ${target.name} knows who's writing.`);
        else setChat(await Connect.open(target, me));
      } catch (e) { setError(friendly(e)); }
    })();
  }, [target.uid]);
  if (chat) return <ChatScreen chat={chat} />;
  return <Screen title={target.name}>{error ? <Empty title="Can't message yet" icon={<Send size={40} />} detail={error} /> : <Loading />}</Screen>;
}

// MARK: Activity

const ACTIVITY_ICONS: Record<Activity["kind"], [preact.ComponentChildren, string]> = {
  like: [<Heart size={12} fill="currentColor" />, "#e91e63"],
  comment: [<MessageCircle size={12} fill="currentColor" />, "#2196f3"],
  follow: [<UserPlus size={12} />, "#fe0557"],
  review: [<Star size={12} fill="currentColor" />, "#ff9800"],
  tag: [<SquareUser size={12} />, "#4caf50"],
};

export function ActivityScreen() {
  const nav = useNav();
  const activity = useStore(ConnectModel.activity);
  const blocked = useStore(blockedStore);
  const [seenBefore] = useState(ConnectModel.seen.get());
  useEffect(() => ConnectModel.markActivitySeen(), []);
  const list = ActivityFeed.visible(activity, blocked);
  return (
    <Screen title="Activity">
      {list.length === 0 && <Empty title="Nothing yet" icon={<Bell size={40} />} detail="Likes, comments, tags, new followers and reviews show up here. Post a clip or a gig to get things going." />}
      <div class="list">
        {list.map((a) => {
          const [icon, color] = ACTIVITY_ICONS[a.kind];
          return (
            <button class="list-row top" onClick={() => nav.push(() => (a.kind === "follow" || a.kind === "review"
              ? <ProfileScreen uid={a.from} role={a.fromRole} /> : <PostLoader id={a.postId} />))}>
              <span class="avatar-badge">
                <Avatar url={a.fromPhotoURL} name={a.fromName} size={44} />
                <span style={{ background: color }}>{icon}</span>
              </span>
              <span class="grow"><span class="clamp3"><b>{a.fromName}</b> {activitySummary(a)}</span><small class="muted block">{fmt.relative(a.at)}</small></span>
              {a.at.getTime() > seenBefore && <span class="dot" />}
            </button>
          );
        })}
      </div>
    </Screen>
  );
}

/** The top of a booking, shaped like a ticket stub: who it's with above the tear line, and the deal
 * below it with the offer as the biggest thing on screen. */
function BookingStub({ booking, me }: { booking: Booking; me: string }) {
  const other = otherName(booking, me);
  const waiting = isOpen(booking.status) && waitingOn(booking, me);
  const color = booking.status === "accepted" ? "var(--good)" : waiting ? "var(--warn)" : "var(--gray)";
  const where = [whereName(booking), booking.venueAddress].filter(Boolean).join(", ");
  return (
    <div class="stub">
      <div class="stub-who">
        <Avatar url="" name={other} size={48} />
        <span><b>{other}</b><small class="muted">{me === booking.venueId ? "You asked to book them" : byLabel(booking) ? "A label wants to book you" : "Wants to book you"}</small></span>
      </div>
      <div class="stub-tear" aria-hidden="true" />
      <div class="stub-deal">
        <div><small>{booking.status === "countered" ? "Counter offer" : "Offer"}</small><span class="stub-offer">{money(booking.offer)}</span></div>
        <div class="stub-facts">
          <span><small>Set starts</small><b>{fmt.dateTime(booking.date)}</b></span>
          {booking.setMinutes > 0 && <span><small>Length</small><b>{GigPlan.setLength(booking.setMinutes)}</b></span>}
        </div>
        {(byLabel(booking) || whereName(booking)) && <div class="stub-facts"><span><small>Where</small><b>{where}</b></span></div>}
        <span class="stub-status" style={{ color }}>{waiting ? "Needs your answer" : bookingStatusLabel[booking.status]}</span>
      </div>
    </div>
  );
}
