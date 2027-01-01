// Profiles (Instagram-style pages), the profile editors, reviews, and an artist pitching a venue.
// The web version of ui/Profiles.kt.

import type { ComponentChildren } from "preact";
import { useEffect, useState } from "preact/hooks";
import {
  BadgeCheck, Ban, Camera, CalendarCheck, Eye, EyeOff, Flag, Globe, Mail, Phone, Plus, Send, Star, SquareUser, Tag, Ticket,
  Trash2, AudioLines, Music as MusicIcon, CirclePlay, UserPlus, Users, UserX,
} from "lucide-preact";
import {
  type ArtistProfile, type Booking, type LabelProfile, type PortfolioItem, type Role, type Service, type Track, type VenueProfile, Links, MESSAGE_MAX,
  Music, isPerformerArtist, rolesLabel, rolesOf, withRoles,
  Portfolio, otherName, VENUE_KINDS, artistProblems, newService, preparedArtist, preparedVenue,
  venueKindLabel, venueProblems, Demo, LABEL_DEMO_NOTES_LENGTH, LABEL_KINDS, LABEL_MAX_ROSTER, books, labelKindLabel, labelProblems,
  preparedLabel, roleLabel, searchKey,
} from "../logic/market";
import { priceText, money } from "../logic/payments";
import { GigPlan, nextShowTime } from "../logic/gigs";
import {
  type Identity, type Post, type ProfileTab, type Review, artistIdentity, makeReview, placeOfVenue, ratingSummary, trackRecord,
  labelIdentity, shownTabs, venueIdentity,
} from "../logic/social";
import { Connect } from "../data/connect";
import { TicketMath } from "../logic/tickets";
import { MarketError, quietly } from "../data/backend";
import { Market } from "../data/market";
import { Session, blockedStore } from "../data/session";
import { type ProfileStats, Social, SocialModel, emptyStats, loadStats } from "../data/social";
import { useStore } from "../data/store";
import { Uploads } from "../data/uploads";
import {
  AboutSection, Avatar, Button, DateTimeRow, Empty, Field, FormScreen, Footnote, GenrePicker, GenreTags, IntField,
  LabeledRow, LinkRow, Loading, Menu, MinutesStepper, NumberField, Picker, Screen, SectionTitle, Spinner, Stars, Toggle,
  notice, pickFiles, promptDialog, showError, useBusy, useNav,
} from "./kit";
import { CityRow, PersonRow, PlaceCard, PlacePicker, PortfolioEditor, PortfolioStrip, PostTile } from "./media";
import { ComposeScreen, PostDetail } from "./feed";
import { BookingRequestForm, ChatOpener } from "./bookings";
import { ProfileEventsTab } from "./tickets";
import { MusicEditor, MusicList, RolePicker } from "./music";

// MARK: Shared pieces

/** Picks a photo and uploads it, then sets the URL. */
export function PhotoRow({ url, name, uid, onChange }: { url: string; name: string; uid: string; onChange: (u: string) => void }) {
  const [uploading, setUploading] = useState(false);
  async function pick() {
    const [f] = await pickFiles("image/*", false);
    if (!f) return;
    setUploading(true);
    try { onChange(await Market.uploadPhoto(f, uid)); } catch (e) { await showError(e, "Couldn't upload the photo"); }
    setUploading(false);
  }
  return (
    <div class="photo-row">
      <Avatar url={url} name={name} size={72} />
      <button type="button" class="text-btn" disabled={uploading} onClick={pick}>{url ? "Change photo" : "Add a photo"}</button>
      {uploading && <Spinner small />}
    </div>
  );
}

/** Report and block, wherever people see each other's content. */
export function ReportBlockMenu({ target, kind, name, onBlocked = () => {} }: { target: string; kind: string; name: string; onBlocked?: () => void }) {
  return (
    <Menu vertical items={[
      { label: `Report ${name}`, icon: <Flag size={16} />, onClick: async () => {
        const reason = await promptDialog(`Report ${name}`, "What's wrong?", "Send report");
        if (reason == null) return;
        await quietly(() => Market.report(target, kind, reason, Session.me));
        await notice("Thanks. The report is reviewed within 24 hours.");
      } },
      { label: `Block ${name}`, danger: true, icon: <Ban size={16} />, onClick: async () => {
        await quietly(() => Session.block(target));
        await notice(`${name} is blocked. You won't see each other's profiles or requests. Unblock in Profile → Settings → Blocked.`);
        onBlocked();
      } },
    ]} />
  );
}

// MARK: Artist editor

export function ArtistProfileEditor({ uid, start, onSaved }: { uid: string; start: ArtistProfile; onSaved: (a: ArtistProfile) => void }) {
  const nav = useNav();
  const [p, setP] = useState(start);
  const [uploaded] = useState<PortfolioItem[]>([]);
  const [uploadedTracks] = useState<Track[]>([]);
  const [uploading, setUploading] = useState(false);
  const [busy, run] = useBusy();
  const set = (x: Partial<ArtistProfile>) => setP((a) => ({ ...a, ...x }));
  const setService = (i: number, s: Service) => setP((a) => ({ ...a, services: a.services.map((x, j) => (j === i ? s : x)) }));
  const work = p.portfolio ?? [];

  const cancel = () => {
    if (uploaded.length) void Uploads.deleteFiles([...uploaded], uid);
    if (uploadedTracks.length) void Uploads.deleteTrackFiles([...uploadedTracks], uid);
    nav.pop();
  };
  const save = async () => {
    const problems = artistProblems(p);
    if (problems.length) { await notice(problems.join("\n"), "Almost there"); return; }
    await run(async () => {
      const saved = preparedArtist(p, uid);
      await Market.saveArtist(p, uid);
      void Uploads.deleteFiles(Portfolio.removed([...(start.portfolio ?? []), ...uploaded], saved.portfolio ?? []), uid);
      void Uploads.deleteTrackFiles(Music.removed([...(start.tracks ?? []), ...uploadedTracks], saved.tracks ?? []), uid);
      onSaved(saved);
      nav.pop();
    }, "Almost there");
  };
  const performer = isPerformerArtist(p);

  return (
    <FormScreen title="Your artist profile" confirm="Save" busy={busy} confirmEnabled={!uploading} onCancel={cancel} onConfirm={save}>
      <PhotoRow url={p.photoURL} name={p.name} uid={uid} onChange={(u) => set({ photoURL: u })} />
      <Field value={p.name} onInput={(v) => set({ name: v })} label={performer ? "Artist or band name" : "Your name or business name"} max={80} />
      <RolePicker roles={rolesOf(p)} onChange={(r) => setP((a) => withRoles(a, r))} />
      <CityRow label="City you're based in" city={p.city} picked={(c) => set({ city: c })} />
      {(performer || p.genres.length > 0) && <GenrePicker genres={p.genres} onChange={(g) => set({ genres: g })} />}
      <SectionTitle>About</SectionTitle>
      <Field value={p.bio} onInput={(v) => set({ bio: v })} label="Bio" multiline rows={4} max={2000} />
      <MusicEditor tracks={p.tracks ?? []} onChange={(t) => set({ tracks: t })} uid={uid} onBusy={setUploading} onUploaded={(t) => uploadedTracks.push(t)} />
      {/* Photos and videos go in posts now; ones added here before can still be removed. */}
      {work.length > 0 && <PortfolioEditor items={work} onChange={(w) => set({ portfolio: w })} uid={uid} role="artist" canAdd={false} onBusy={setUploading} onUploaded={(i) => uploaded.push(i)} />}
      <SectionTitle>Services and prices</SectionTitle>
      {p.services.map((s, i) => (
        <div class="row">
          <button type="button" class="plain left grow" onClick={() => nav.push(() => <ServiceEditor start={s} onChange={(n) => setService(i, n)} />)}>
            <span>{s.name || "New service"}</span>
            {s.minutes > 0 && <small class="muted block">{GigPlan.setLength(s.minutes)}</small>}
          </button>
          <span>{priceText(s.price)}</span>
          <button type="button" class="icon-btn" aria-label="Remove" onClick={() => set({ services: p.services.filter((_, j) => j !== i) })}><Trash2 size={18} /></button>
        </div>
      ))}
      <button type="button" class="text-btn icon" onClick={() => {
        const s = newService();
        const i = p.services.length;
        set({ services: [...p.services, s] });
        nav.push(() => <ServiceEditor start={s} onChange={(n) => setService(i, n)} />);
      }}><Plus size={18} />Add a service</button>
      <Footnote>What a venue can book you for, with a starting price. Leave the price at 0 to show "Ask".</Footnote>
      <SectionTitle>Links</SectionTitle>
      <Field value={p.instagram} onInput={(v) => set({ instagram: v })} label="Instagram @handle" />
      <Field value={p.soundcloud} onInput={(v) => set({ soundcloud: v })} label="SoundCloud link" />
      <Field value={p.spotify} onInput={(v) => set({ spotify: v })} label="Spotify link" />
      <Field value={p.youtube} onInput={(v) => set({ youtube: v })} label="YouTube link" />
      <Field value={p.website} onInput={(v) => set({ website: v })} label="Website" />
      <Toggle label="Show me in venue searches" checked={p.published} onChange={(v) => set({ published: v })} />
      <Footnote>Turn this off to take a break from new requests. Your profile stays saved.</Footnote>
    </FormScreen>
  );
}

function ServiceEditor({ start, onChange }: { start: Service; onChange: (s: Service) => void }) {
  const [s, setS] = useState(start);
  const set = (x: Partial<Service>) => { const n = { ...s, ...x }; setS(n); onChange(n); };
  return (
    <Screen title="Service">
      <div class="form">
        <Field value={s.name} onInput={(v) => set({ name: v })} label='Name, like "DJ set" or "Full band, 3 sets"' max={80} />
        <MinutesStepper label="Length" minutes={s.minutes} onChange={(m) => set({ minutes: m })} />
        <NumberField value={s.price} onChange={(v) => set({ price: v })} label="Starting price" />
        <Field value={s.details} onInput={(v) => set({ details: v })} label="Details" multiline rows={3} max={500} />
      </div>
    </Screen>
  );
}

// MARK: Venue editor

export function VenueProfileEditor({ uid, start, onSaved }: { uid: string; start: VenueProfile; onSaved: (v: VenueProfile) => void }) {
  const nav = useNav();
  const [p, setP] = useState(start);
  const [uploaded] = useState<PortfolioItem[]>([]);
  const [uploading, setUploading] = useState(false);
  const [busy, run] = useBusy();
  const set = (x: Partial<VenueProfile>) => setP((v) => ({ ...v, ...x }));
  const save = async () => {
    const problems = venueProblems(p);
    if (problems.length) { await notice(problems.join("\n"), "Almost there"); return; }
    await run(async () => {
      const saved = preparedVenue(p, uid);
      await Market.saveVenue(p, uid);
      void Uploads.deleteFiles(Portfolio.removed([...(start.portfolio ?? []), ...uploaded], saved.portfolio ?? []), uid);
      onSaved(saved);
      nav.pop();
    }, "Almost there");
  };
  return (
    <FormScreen title="Your venue" confirm="Save" busy={busy} confirmEnabled={!uploading} onConfirm={save}
      onCancel={() => { if (uploaded.length) void Uploads.deleteFiles([...uploaded], uid); nav.pop(); }}>
      <PhotoRow url={p.photoURL} name={p.name} uid={uid} onChange={(u) => set({ photoURL: u })} />
      <Field value={p.name} onInput={(v) => set({ name: v })} label="Venue name" max={80} />
      <Picker label="Type" options={VENUE_KINDS.map((k) => k[0])} selected={p.kind} text={venueKindLabel} onSelect={(k) => set({ kind: k })} />
      <LabeledRow label={p.address || "Find the address on Google Maps"} value={p.city} onClick={() => nav.push(() => (
        <PlacePicker prompt="Find your venue" picked={(pl) => setP((v) => ({
          ...v, name: v.name || pl.name, address: pl.address, city: pl.city || v.city, latitude: pl.latitude, longitude: pl.longitude,
        }))} />
      ))} />
      <Field value={p.city} onInput={(v) => set({ city: v })} label="City" max={80} />
      <IntField value={p.capacity} onChange={(v) => set({ capacity: v })} label="Capacity" />
      <GenrePicker genres={p.genres} onChange={(g) => set({ genres: g })} />
      <SectionTitle>About the room</SectionTitle>
      <Field value={p.about} onInput={(v) => set({ about: v })} label="About" multiline rows={3} max={2000} />
      <PortfolioEditor items={p.portfolio ?? []} onChange={(w) => set({ portfolio: w })} uid={uid} role="venue" onBusy={setUploading} onUploaded={(i) => uploaded.push(i)} />
      <SectionTitle>Stage and gear</SectionTitle>
      <Field value={p.stage} onInput={(v) => set({ stage: v })} label="Stage (size, riser, DJ booth...)" multiline rows={2} max={1000} />
      <Field value={p.soundSystem} onInput={(v) => set({ soundSystem: v })} label="Sound system (PA, mixer, monitors)" multiline rows={2} max={1000} />
      <Field value={p.backline} onInput={(v) => set({ backline: v })} label="Backline (drums, amps, decks, CDJs)" multiline rows={2} max={1000} />
      <SectionTitle>Booking</SectionTitle>
      <Field value={p.hours} onInput={(v) => set({ hours: v })} label="Music nights (e.g. Thu-Sat, 9 pm-2 am)" max={80} />
      <Field value={p.typicalPay} onInput={(v) => set({ typicalPay: v })} label="Typical pay (e.g. $200-400 + bar tab)" max={80} />
      <SectionTitle>Contact</SectionTitle>
      <Field value={p.contactName} onInput={(v) => set({ contactName: v })} label="Booking contact name" max={80} />
      <Field value={p.phone} onInput={(v) => set({ phone: v })} label="Phone" type="tel" max={80} />
      <Field value={p.email} onInput={(v) => set({ email: v })} label="Email" type="email" />
      <Field value={p.website} onInput={(v) => set({ website: v })} label="Website" />
      <Field value={p.instagram} onInput={(v) => set({ instagram: v })} label="Instagram @handle" />
      <Footnote>Shown to artists on Artist Sphere.</Footnote>
      <Toggle label="Show the venue to artists" checked={p.published} onChange={(v) => set({ published: v })} />
    </FormScreen>
  );
}

// MARK: Profile pages

/** An artist's profile. Venues and labels see Request a booking. `onEdit` is set on your own profile in the Profile tab. */
export function ArtistProfileView({ artist, onEdit, extraActions }: { artist: ArtistProfile; onEdit?: () => void; extraActions?: ComponentChildren }) {
  const nav = useNav();
  const isMine = Session.me === artist.id;
  const canBook = books(Session.role) && !isMine;
  const id = artistIdentity(artist);
  const links = [Links.instagram(artist.instagram), Links.url(artist.soundcloud), Links.url(artist.spotify), Links.url(artist.youtube), Links.url(artist.website)];
  return (
    <ProfilePage
      identity={id} title={artist.name} subtitle={[rolesLabel(artist), artist.city].filter(Boolean).join(" · ")}
      headline={artist.minPrice > 0 ? `From ${money(artist.minPrice)}` : ""} bio={artist.bio} genres={artist.genres}
      work={artist.portfolio ?? []} workTitle="Work" music={artist.tracks ?? []}
      live={artist.published && artist.services.length > 0 ? "Taking bookings" : null}
      topActions={<>{extraActions}{!isMine && <ReportBlockMenu target={artist.id} kind="artist" name={artist.name} onBlocked={() => nav.pop()} />}</>}
      actions={(stats, setStats) => isMine ? (onEdit && (
        <OwnProfileButtons edit="Edit profile" listed={artist.published} text={["Listed in venue searches", "Hidden from venue searches"]} onEdit={onEdit}
          onCompose={() => nav.push(() => <ComposeScreen onPosted={(p) => setStats({ ...stats, posts: [p, ...stats.posts], postCount: stats.postCount + 1, tab: "posts" })} />)} />
      )) : (
        <>
          <FollowButtons stats={stats} setStats={setStats} target={id} />
          {canBook && <Button icon={<CalendarCheck size={18} />} onClick={() => nav.push(() => <BookingRequestForm artist={artist} service={artist.services[0] ?? null} />)}>Request a booking</Button>}
        </>
      )}
      services={artist.services.length === 0 ? (
        <Empty title={isMine ? "List your services" : "No services listed"} icon={<Tag size={40} />}
          detail={isMine ? "Add what you offer and your prices in Edit profile. Venues and labels can click one to book it." : `${artist.name} hasn't listed services and prices yet.`} />
      ) : (
        <AboutSection title={canBook ? "Click one to book it" : "Services and prices"}>
          {artist.services.map((s) => (
            <button class="plain left service" disabled={!canBook} onClick={() => nav.push(() => <BookingRequestForm artist={artist} service={s} />)}>
              <span class="spread"><b>{s.name}</b><span>{priceText(s.price)}</span></span>
              {s.minutes > 0 && <small class="muted block">{GigPlan.setLength(s.minutes)}</small>}
              {s.details && <span class="muted block pre">{s.details}</span>}
            </button>
          ))}
        </AboutSection>
      )}
      about={(() => {
        // Everything filled in under Edit profile.
        const details = detailRows([
          ["What they do", rolesLabel(artist)], ["Based in", artist.city], ["Genres", artist.genres.join(", ")],
          ["Starting price", artist.minPrice > 0 ? money(artist.minPrice) : ""],
        ]);
        const empty = !artist.bio.trim() && details.length === 0 && !links.some(Boolean);
        return empty ? <Footnote>{isMine ? "Add a bio, genres and links in Edit profile and they show up here." : "Nothing here yet."}</Footnote> : (
          <>
            {artist.bio.trim() && <AboutSection title="Bio"><p class="pre">{artist.bio}</p></AboutSection>}
            {details.length > 0 && <AboutSection title="Details">{details}</AboutSection>}
            {links.some(Boolean) && (
              <AboutSection title="Listen and follow">
                <LinkRow title="Instagram" icon={<Camera size={18} />} url={links[0]} />
                <LinkRow title="SoundCloud" icon={<AudioLines size={18} />} url={links[1]} />
                <LinkRow title="Spotify" icon={<MusicIcon size={18} />} url={links[2]} />
                <LinkRow title="YouTube" icon={<CirclePlay size={18} />} url={links[3]} />
                <LinkRow title="Website" icon={<Globe size={18} />} url={links[4]} />
              </AboutSection>
            )}
          </>
        );
      })()}
    />
  );
}

/** Label-and-value lines for an About card, skipping the empty ones. */
function detailRows(rows: (readonly [string, string])[]) {
  return rows.filter(([, v]) => v.trim()).map(([k, v]) => <div><small class="muted block">{k}</small><span class="pre">{v}</span></div>);
}

/** A venue's page, with its contact details and location under About. */
/** Shown on a venue page we made from public listings, in place of the follow, message and request
 * buttons, until the venue claims it. */
function UnclaimedVenueNote({ who = "venue", opens = "Requests and messages open" }: { who?: string; opens?: string }) {
  return (
    <div class="callout unclaimed">
      <span class="grow"><b class="block">Not on Artist Sphere yet</b>
        <small class="muted">We made this page from public listings. {opens} once the {who} claims it. Until then, reach them with the contact details below.</small></span>
    </div>
  );
}

export function VenueProfileView({ venue, onEdit, extraActions }: { venue: VenueProfile; onEdit?: () => void; extraActions?: ComponentChildren }) {
  const nav = useNav();
  const isMine = Session.me === venue.id;
  const id = venueIdentity(venue);
  const place = placeOfVenue(venue);
  const details = detailRows([
    ["Type", venueKindLabel(venue.kind)], ["Capacity", venue.capacity > 0 ? String(venue.capacity) : ""], ["Genres", venue.genres.join(", ")],
    ["Stage", venue.stage], ["Sound system", venue.soundSystem], ["Backline", venue.backline], ["Music nights", venue.hours], ["Typical pay", venue.typicalPay],
  ]);
  return (
    <ProfilePage
      identity={id} title={venue.name} subtitle={[venueKindLabel(venue.kind), venue.city].filter(Boolean).join(" · ")}
      headline={venue.capacity > 0 ? `Capacity ${venue.capacity}` : ""} bio={venue.about} genres={venue.genres}
      work={venue.portfolio ?? []} workTitle="The room"
      topActions={<>{extraActions}{!isMine && <ReportBlockMenu target={venue.id} kind="venue" name={venue.name} onBlocked={() => nav.pop()} />}</>}
      actions={(stats, setStats) => isMine ? (onEdit && (
        <OwnProfileButtons edit="Edit venue" listed={venue.published} text={["Visible to artists", "Hidden from artists"]} onEdit={onEdit}
          onCompose={() => nav.push(() => <ComposeScreen onPosted={(p) => setStats({ ...stats, posts: [p, ...stats.posts], postCount: stats.postCount + 1, tab: "posts" })} />)} />
      )) : venue.unclaimed ? (
        <UnclaimedVenueNote />
      ) : (
        <>
          <FollowButtons stats={stats} setStats={setStats} target={id} />
          {Session.role === "artist" && <Button icon={<CalendarCheck size={18} />} onClick={() => nav.push(() => <PitchForm venue={venue} />)}>Ask to play here</Button>}
        </>
      )}
      services={null}
      about={
        <>
          {venue.about.trim() && <AboutSection title="About the room"><p class="pre">{venue.about}</p></AboutSection>}
          {place ? <AboutSection title="Where"><PlaceCard place={place} /></AboutSection>
            : venue.address && <AboutSection title="Where"><p>{venue.address}</p></AboutSection>}
          {details.length > 0 && <AboutSection title="Details">{details}</AboutSection>}
          <AboutSection title="Contact">
            {venue.contactName && <LabeledRow label="Booking" value={venue.contactName} />}
            <LinkRow title={venue.phone} icon={<Phone size={18} />} url={GigPlan.phoneURL(venue.phone)} />
            <LinkRow title={venue.email} icon={<Mail size={18} />} url={GigPlan.emailURL(venue.email)} />
            <LinkRow title="Website" icon={<Globe size={18} />} url={Links.url(venue.website)} />
            <LinkRow title="Instagram" icon={<Camera size={18} />} url={Links.instagram(venue.instagram)} />
          </AboutSection>
        </>
      }
    />
  );
}

function OwnProfileButtons({ edit, listed, text, onEdit, onCompose }: { edit: string; listed: boolean; text: [string, string]; onEdit: () => void; onCompose: () => void }) {
  return (
    <div class="column tight">
      <div class="two">
        <Button kind="secondary" onClick={onEdit}>{edit}</Button>
        <Button kind="secondary" icon={<Plus size={18} />} onClick={onCompose}>New post</Button>
      </div>
      <Footnote tone={listed ? "good" : "warn"}>{listed ? <Eye size={13} /> : <EyeOff size={13} />} {listed ? text[0] : text[1]}</Footnote>
    </div>
  );
}

/**
 * An Instagram-style profile in the v2 design boards' look (board 6), like the iPhone's ProfilePage: a lit
 * magenta/pink/cyan header with the name huge and faded across it, the avatar with a cyan ring when `live`
 * ("Taking bookings", "Taking demos"), mono readouts, compact buttons, Music and Work, then labelled tabs
 * with a pink underline.
 */
function ProfilePage(p: {
  identity: Identity; title: string; subtitle: string; headline: string; bio: string; genres: string[]; work: PortfolioItem[];
  workTitle: string; topActions: ComponentChildren; services: ComponentChildren | null; about: ComponentChildren;
  actions: (s: ProfileStats, set: (s: ProfileStats) => void) => ComponentChildren;
  live?: string | null; music?: Track[];
}) {
  const nav = useNav();
  const blocked = useStore(blockedStore);
  const [stats, setStats] = useState<ProfileStats>(emptyStats());
  const [bioOpen, setBioOpen] = useState(false);
  const isMine = Session.me === p.identity.uid;
  useEffect(() => {
    let live = true;
    void loadStats(p.identity.uid, blocked).then((s) => live && setStats((x) => ({ ...x, ...s })));
    return () => { live = false; };
  }, [p.identity.uid]);
  const r = ratingSummary(stats.reviews);
  const record = trackRecord(stats.reviews, p.identity.role).label;
  const tab =(t: ProfileTab) => setStats((s) => ({ ...s, tab: t }));
  const removed = (id: string) => setStats((s) => ({
    ...s, posts: s.posts.filter((x) => x.id !== id), tagged: s.tagged.filter((x) => x.id !== id),
    postCount: s.posts.some((x) => x.id === id) ? Math.max(0, s.postCount - 1) : s.postCount,
  }));
  // Short mono readouts instead of a paragraph, each one clickable.
  const readout = (n: number, one: string, many: string, onClick: () => void) => (
    <button class="readout" onClick={onClick} aria-label={`${n} ${n === 1 ? one : many}`}>{stats.loaded ? n : "–"} {(n === 1 ? one : many).toUpperCase()}</button>
  );
  // Their first work photo (for a venue with none, its picture).
  const cover = p.work.find((w) => w.kind === "photo")?.url ?? (p.identity.role === "venue" && p.identity.photoURL ? p.identity.photoURL : null);
  const music = p.music ?? [];

  return (
    <Screen title={p.title} actions={p.topActions}>
      {/* A lit wash with the name huge and faded across it, over their photo, fading into black. */}
      <div class="profile-cover v2" aria-hidden="true">
        {cover && <img src={cover} alt="" loading="lazy" />}
        <span class="cover-name">{p.identity.name.toUpperCase()}</span>
      </div>
      <div class="profile-head">
        <div class={"profile-avatar" + (p.live ? " live" : "")}><Avatar url={p.identity.photoURL} name={p.identity.name} size={88} /></div>
        <div class="profile-info">
          <div class="name-row">
            <b class="profile-name">{p.identity.name}</b>
            {p.live && <span class="live-tag">{p.live.toUpperCase()}</span>}
          </div>
          {p.subtitle && <small class="muted">{p.subtitle}</small>}
          <div class="readouts">
            {readout(stats.postCount, "post", "posts", () => tab("posts"))}
            {readout(stats.followers, "follower", "followers", () => nav.push(() => <FollowList uid={p.identity.uid} followers />))}
            {readout(stats.following, "following", "following", () => nav.push(() => <FollowList uid={p.identity.uid} followers={false} />))}
            {r.count > 0 && <button class="readout cyan" onClick={() => tab("reviews")} aria-label={`${r.short} stars from ${r.count} reviews`}>{r.short} RATING</button>}
          </div>
          {record && (
            <small class="muted row-plain" aria-label={`Track record: ${record}`}><BadgeCheck size={15} /> {record}</small>
          )}
          {p.headline && <span class="profile-headline">{p.headline}</span>}
          {p.bio && <p class={"bio pre" + (bioOpen ? "" : " clamp")} onClick={() => setBioOpen(!bioOpen)}>{p.bio}</p>}
          {p.genres.length > 0 && <GenreTags genres={p.genres} />}
        </div>
        {/* Compact buttons (Edit profile, New post, Follow, Message, Send a demo, Request a booking). */}
        <div class="compact-buttons">{p.actions(stats, setStats)}</div>
        {music.length > 0 && (<div><b class="small">Music</b><MusicList tracks={music} /></div>)}
        {p.work.length > 0 && (<><b class="small">{p.workTitle}</b><PortfolioStrip items={p.work} /></>)}
      </div>
      <div class="profile-tabs v2" role="tablist">
        {shownTabs(p.services != null).map(([t, label]) => (
          <button role="tab" aria-selected={stats.tab === t} class={stats.tab === t ? "on" : ""} onClick={() => tab(t)}>{label}</button>
        ))}
      </div>
      {stats.tab === "posts" && (
        <PostGrid posts={stats.posts} loaded={stats.loaded} title={isMine ? "Share your first post" : "No posts yet"}
          detail={isMine ? "Photos and videos you post show up here, like a grid on Instagram. Click + to share one." : `When ${p.identity.name} posts, it shows up here.`}
          icon={isMine
            ? <button class="empty-add" aria-label="New post" title="New post"
                onClick={() => nav.push(() => <ComposeScreen onPosted={(post) => setStats((s) => ({ ...s, posts: [post, ...s.posts], postCount: s.postCount + 1, tab: "posts" }))} />)}>
                <Plus size={32} strokeWidth={2.5} />
              </button>
            : <Camera size={40} />}
          onRemoved={removed} />
      )}
      {stats.tab === "tagged" && (
        <PostGrid posts={stats.tagged} loaded={stats.loaded} title={isMine ? "Photos and videos of you" : "No tagged posts"}
          detail={isMine ? "When an artist or venue tags you in a post, it shows up here, with where it was." : `When people tag ${p.identity.name} in a post, it shows up here.`}
          icon={<SquareUser size={40} />} onRemoved={removed} />
      )}
      {/* One tab for an artist's tickets and their services and prices: tickets on top, then the
          services under a divider. Venues have no services, so they see just the tickets. */}
      {(stats.tab === "events" || stats.tab === "services") && (
        <>
          {p.services != null && <h3 class="tab-heading">Tickets</h3>}
          <ProfileEventsTab events={TicketMath.upcoming(stats.events)} loaded={stats.loaded} isMine={isMine} name={p.identity.name} compact={p.services != null} />
          {p.services != null && (
            <div class="pad column services-part">
              <h3 class="tab-heading flush">Services &amp; prices</h3>
              {p.services}
            </div>
          )}
        </>
      )}
      {stats.tab === "reviews" && (stats.reviews.length === 0
        ? <Empty title={stats.loaded ? "No reviews yet" : "Loading…"} icon={<Star size={40} />} detail="Reviews come from artists and venues after a gig booked on Artist Sphere." />
        : (
          <div class="pad column">
            <span>
              <b>{r.short} ★ from {r.count} {r.count === 1 ? "review" : "reviews"}</b>
              <small class="muted block">Every review comes from a gig booked and played through Artist Sphere.</small>
            </span>
            {stats.reviews.map((x) => <ReviewRow review={x} />)}
          </div>
        ))}
      {stats.tab === "about" && <div class="pad column">{p.about}</div>}
    </Screen>
  );
}

/**
 * Follow and Message, under someone else's profile header. Fans (no profile, so they don't follow)
 * get a way to the shows and tickets, and Message.
 */
function FollowButtons({ stats, setStats, target }: { stats: ProfileStats; setStats: (s: ProfileStats) => void; target: Identity }) {
  const nav = useNav();
  const following = useStore(SocialModel.following).has(target.uid);
  const [busy, run] = useBusy();
  if (Session.role === "fan") {
    // Fans don't follow (no profile), but they can see the shows and message.
    return (
      <div class="two">
        <Button icon={<Ticket size={18} />} onClick={() => setStats({ ...stats, tab: "events" })}>Shows and tickets</Button>
        <Button kind="secondary" icon={<Send size={17} />} onClick={() => nav.push(() => <ChatOpener target={target} />)}>Message</Button>
      </div>
    );
  }
  const toggle = () => run(async () => {
    const now = await SocialModel.toggleFollow(target);
    setStats({ ...stats, followers: Math.max(0, stats.followers + (now ? 1 : -1)) });
  });
  return (
    <div class="two">
      {following ? <Button kind="secondary" disabled={busy} onClick={toggle}>Following</Button>
        : <Button disabled={busy} icon={<UserPlus size={18} />} onClick={toggle}>Follow</Button>}
      <Button kind="secondary" icon={<Send size={17} />} onClick={() => nav.push(() => <ChatOpener target={target} />)}>Message</Button>
    </div>
  );
}

// MARK: The grid

export function PostGrid({ posts, loaded, title, detail, icon, onRemoved }: {
  posts: Post[]; loaded: boolean; title: string; detail: string; icon: ComponentChildren; onRemoved: (id: string) => void;
}) {
  const nav = useNav();
  if (posts.length === 0) return loaded ? <Empty title={title} icon={icon} detail={detail} /> : <Loading />;
  return (
    <div class="grid">
      {posts.map((p) => <PostTile post={p} onClick={() => nav.push(() => <PostDetail post={p} onGone={() => onRemoved(p.id)} />)} />)}
    </div>
  );
}

// MARK: Followers and following

function FollowList({ uid, followers }: { uid: string; followers: boolean }) {
  const nav = useNav();
  const blocked = useStore(blockedStore);
  const [list, setList] = useState<Awaited<ReturnType<typeof Social.followers>> | null>(null);
  useEffect(() => { void quietly(() => (followers ? Social.followers(uid) : Social.following(uid))).then((l) => setList(l ?? [])); }, [uid]);
  const shown = (list ?? []).filter((f) => !blocked.has(followers ? f.follower : f.target));
  return (
    <Screen title={followers ? "Followers" : "Following"}>
      {list == null ? <Loading /> : shown.length === 0 && <Empty title={followers ? "No followers yet" : "Not following anyone yet"} icon={<Users size={40} />} />}
      <div class="list">
        {shown.map((f) => {
          const id = followers ? f.follower : f.target;
          const role = followers ? f.followerRole : f.targetRole;
          return <PersonRow photo={followers ? f.followerPhotoURL : f.targetPhotoURL} name={followers ? f.followerName : f.targetName}
            detail={roleLabel(role)} onClick={() => nav.push(() => <ProfileScreen uid={id} role={role} />)} />;
        })}
      </div>
    </Screen>
  );
}

/** Loads someone's profile by ID, for links from posts, comments and follower lists. */
export function ProfileScreen({ uid, role }: { uid: string; role: Role }) {
  const [artist, setArtist] = useState<ArtistProfile | null>(null);
  const [venue, setVenue] = useState<VenueProfile | null>(null);
  const [label, setLabel] = useState<LabelProfile | null>(null);
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    void (async () => {
      // Fans have no public profile, so there's nothing to load and it shows "not available".
      if (role === "artist") setArtist((await quietly(() => Market.artist(uid))) ?? null);
      else if (role === "venue") setVenue((await quietly(() => Market.venue(uid))) ?? null);
      else if (role === "label") setLabel((await quietly(() => Market.label(uid))) ?? null);
      setLoaded(true);
    })();
  }, [uid]);
  if (artist) return <ArtistProfileView artist={artist} />;
  if (venue) return <VenueProfileView venue={venue} />;
  if (label) return <LabelProfileView label={label} />;
  return (
    <Screen title="Profile">
      {loaded ? <Empty title="Profile not available" icon={<UserX size={40} />} detail="It may be hidden or deleted." /> : <Loading />}
    </Screen>
  );
}

// MARK: Reviews

export function ReviewRow({ review }: { review: Review }) {
  return (
    <div class="review">
      <div class="spread">
        <span><Stars value={review.stars} /> <b>{review.reviewerName}</b></span>
        <span class="muted small">
          {review.at.toLocaleDateString()}
          {review.reviewer !== Session.me && <Menu vertical items={[{ label: "Report review", icon: <Flag size={16} />, onClick: async () => {
            const reason = await promptDialog("Report this review", "What's wrong?", "Send report");
            if (reason == null) return;
            await quietly(() => Market.report(review.reviewer, `review:${review.id}`, reason, Session.me));
            await notice("Thanks. The report is reviewed within 24 hours.");
          } }]} />}
        </span>
      </div>
      {review.text && <p class="pre">{review.text}</p>}
    </div>
  );
}

/** Rating the other side after a booked gig. */
export function ReviewForm({ booking, onDone }: { booking: Booking; onDone: (r: Review) => void }) {
  const nav = useNav();
  const [stars, setStars] = useState(5);
  const [text, setText] = useState("");
  const [busy, run] = useBusy();
  return (
    <FormScreen title="Review" confirm="Post" busy={busy} onConfirm={() => {
      const r = makeReview(booking, Session.me, stars, text);
      if (r) void run(async () => { await Social.leave(r); onDone(r); nav.pop(); }, "Couldn't post the review");
    }}>
      <SectionTitle>Rate {otherName(booking, Session.me)}</SectionTitle>
      <div class="star-picker">
        {[1, 2, 3, 4, 5].map((i) => (
          <button type="button" aria-label={`${i} stars`} aria-pressed={i <= stars} onClick={() => setStars(i)}>
            <Star size={36} fill={i <= stars ? "currentColor" : "none"} />
          </button>
        ))}
      </div>
      <Field value={text} onInput={setText} label="How did it go? (optional)" multiline rows={3} max={1000} />
      <Footnote>Shows on their profile with your name. Be fair: other artists and venues use it to decide who to work with.</Footnote>
    </FormScreen>
  );
}

// MARK: An artist asking a venue for a gig

export function PitchForm({ venue, opening }: { venue: VenueProfile; opening?: Post }) {
  const nav = useNav();
  const [me, setMe] = useState<ArtistProfile | null>(null);
  const [serviceId, setServiceId] = useState("");
  const [date, setDate] = useState(opening?.gigDate ?? nextShowTime());
  const [setMinutes, setSetMinutes] = useState(opening?.setMinutes ?? 60);
  const [offer, setOffer] = useState(opening?.pay ?? 0);
  const [message, setMessage] = useState("");
  const [busy, run] = useBusy();

  useEffect(() => {
    void quietly(() => Market.artist(Session.me)).then((a) => {
      setMe(a ?? null);
      const s = a?.services[0];
      if (s) {
        setServiceId(s.id);
        if (!opening) { setSetMinutes(s.minutes); if (s.price > 0) setOffer(s.price); }
      }
    });
  }, []);

  const send = () => run(async () => {
    const uid = Session.me;
    const a = await Market.artist(uid);
    if (!a || artistProblems(a).length) throw new MarketError(`Set up your artist profile first (Profile tab), so ${venue.name} can see who you are and hear your stuff.`);
    // The venue's details as they are now; the database rules check they match its profile.
    const v = await Market.venue(venue.id);
    if (!v) throw new MarketError(`${venue.name} isn't on Artist Sphere anymore.`);
    const service = a.services.find((s) => s.id === serviceId);
    await Market.request({
      id: "", venueId: v.id, artistId: uid, venueName: v.name, artistName: a.name, venueAddress: v.address,
      venueLatitude: v.latitude, venueLongitude: v.longitude, venueContactName: v.contactName, venuePhone: v.phone,
      venueEmail: v.email, serviceName: opening ? "Gig opening" : service?.name ?? "", date, loadIn: null, setMinutes, offer,
      status: "pending", lastBy: uid, createdAt: new Date(), updatedAt: new Date(),
    }, message);
    nav.pop();
  }, "Couldn't send");

  const services = me?.services ?? [];
  const picked = services.find((s) => s.id === serviceId) ?? services[0];
  return (
    <FormScreen title={opening ? "I'm interested" : "Ask to play"} confirm="Send" busy={busy} confirmEnabled={offer >= 0} onConfirm={send}>
      <SectionTitle>{opening ? `${venue.name}'s gig opening` : `Play at ${venue.name}`}</SectionTitle>
      {services.length > 0 && picked && (
        <Picker label="Service" options={services} selected={picked} text={(s) => `${s.name} · ${priceText(s.price)}`} onSelect={(s) => {
          setServiceId(s.id);
          if (!opening) { setSetMinutes(s.minutes); if (s.price > 0) setOffer(s.price); }
        }} />
      )}
      <DateTimeRow label="Set starts" value={date} onChange={setDate} notBefore={new Date()} />
      <MinutesStepper label="Set length" minutes={setMinutes} onChange={setSetMinutes} />
      <NumberField value={offer} onChange={setOffer} label={opening ? "Pay" : "Your price"} />
      <SectionTitle>Message</SectionTitle>
      <Field value={message} onInput={setMessage} label="Message" multiline rows={4} max={MESSAGE_MAX} />
      <Footnote>Say who you are and why you'd fit the room; your profile links your mixes. {venue.name} can book you, decline or send a counter offer.</Footnote>
    </FormScreen>
  );
}


// MARK: Labels

/** A record label's page: roster, demo policy and contact under About. Artists see Send a demo. */
export function LabelProfileView({ label, onEdit, extraActions }: { label: LabelProfile; onEdit?: () => void; extraActions?: ComponentChildren }) {
  const nav = useNav();
  const isMine = Session.me === label.id;
  const id = labelIdentity(label);
  return (
    <ProfilePage
      identity={id} title={label.name} subtitle={[labelKindLabel(label.kind), label.city].filter(Boolean).join(" · ")}
      live={label.acceptingDemos && !label.unclaimed ? "Taking demos" : null}
      headline={label.roster.length === 0 ? "" : label.roster.length === 1 ? "1 artist" : `${label.roster.length} artists`}
      bio={label.about} genres={label.genres} work={label.portfolio ?? []} workTitle="Releases and nights"
      topActions={<>{extraActions}{!isMine && <ReportBlockMenu target={label.id} kind="label" name={label.name} onBlocked={() => nav.pop()} />}</>}
      actions={(stats, setStats) => isMine ? (onEdit && (
        <OwnProfileButtons edit="Edit label" listed={label.published} text={["Visible on Artist Sphere", "Hidden from Artist Sphere"]} onEdit={onEdit}
          onCompose={() => nav.push(() => <ComposeScreen onPosted={(p) => setStats({ ...stats, posts: [p, ...stats.posts], postCount: stats.postCount + 1, tab: "posts" })} />)} />
      )) : label.unclaimed ? (
        <UnclaimedVenueNote who="label" opens="Messages and demos open" />
      ) : (
        <>
          <FollowButtons stats={stats} setStats={setStats} target={id} />
          {Session.role === "artist" && label.acceptingDemos && (
            <Button icon={<AudioLines size={18} />} onClick={() => nav.push(() => <DemoForm label={label} />)}>Send a demo</Button>
          )}
        </>
      )}
      services={null}
      about={
        <>
          {label.about.trim() && <AboutSection title="About the label"><p class="pre">{label.about}</p></AboutSection>}
          {(() => {
            const details = detailRows([["Type", labelKindLabel(label.kind)], ["Based in", label.city], ["Genres", label.genres.join(", ")]]);
            return details.length > 0 && <AboutSection title="Details">{details}</AboutSection>;
          })()}
          <AboutSection title="Demos">
            <b class={label.acceptingDemos ? "ok" : "muted"}>{label.acceptingDemos ? "Accepting demos" : "Not taking demos right now"}</b>
            {label.acceptingDemos && label.demoNotes && <p class="pre">{label.demoNotes}</p>}
          </AboutSection>
          {label.roster.length > 0 && <AboutSection title="Roster">{label.roster.map((r) => <div>{r}</div>)}</AboutSection>}
          <AboutSection title="Contact">
            {label.contactName && <LabeledRow label="Contact" value={label.contactName} />}
            <LinkRow title={label.phone} icon={<Phone size={18} />} url={GigPlan.phoneURL(label.phone)} />
            <LinkRow title={label.email} icon={<Mail size={18} />} url={GigPlan.emailURL(label.email)} />
            <LinkRow title="Instagram" icon={<Camera size={18} />} url={Links.instagram(label.instagram)} />
            <LinkRow title="SoundCloud" icon={<AudioLines size={18} />} url={Links.url(label.soundcloud)} />
            <LinkRow title="Spotify" icon={<MusicIcon size={18} />} url={Links.url(label.spotify)} />
            <LinkRow title="Website" icon={<Globe size={18} />} url={Links.url(label.website)} />
          </AboutSection>
        </>
      }
    />
  );
}

export function LabelProfileEditor({ uid, start, onSaved }: { uid: string; start: LabelProfile; onSaved: (l: LabelProfile) => void }) {
  const nav = useNav();
  const [p, setP] = useState(start);
  const [newArtist, setNewArtist] = useState("");
  const [uploaded] = useState<PortfolioItem[]>([]);
  const [uploading, setUploading] = useState(false);
  const [busy, run] = useBusy();
  const set = (x: Partial<LabelProfile>) => setP((v) => ({ ...v, ...x }));
  const withArtist = (l: LabelProfile): LabelProfile => {
    const name = newArtist.trim().slice(0, 80);
    if (!name || l.roster.length >= LABEL_MAX_ROSTER || l.roster.some((r) => searchKey(r) === searchKey(name))) return l;
    return { ...l, roster: [...l.roster, name] };
  };
  const addArtist = () => { setP(withArtist); setNewArtist(""); };
  const save = async () => {
    const full = withArtist(p);
    setP(full);
    setNewArtist("");
    const problems = labelProblems(full);
    if (problems.length) { await notice(problems.join("\n"), "Almost there"); return; }
    await run(async () => {
      const saved = preparedLabel(full, uid);
      await Market.saveLabel(full, uid);
      void Uploads.deleteFiles(Portfolio.removed([...(start.portfolio ?? []), ...uploaded], saved.portfolio ?? []), uid);
      onSaved(saved);
      nav.pop();
    }, "Almost there");
  };
  return (
    <FormScreen title="Your label" confirm="Save" busy={busy} confirmEnabled={!uploading} onConfirm={save}
      onCancel={() => { if (uploaded.length) void Uploads.deleteFiles([...uploaded], uid); nav.pop(); }}>
      <PhotoRow url={p.photoURL} name={p.name} uid={uid} onChange={(u) => set({ photoURL: u })} />
      <Field value={p.name} onInput={(v) => set({ name: v })} label="Label name" max={80} />
      <Picker label="Type" options={LABEL_KINDS.map((k) => k[0])} selected={p.kind} text={labelKindLabel} onSelect={(k) => set({ kind: k })} />
      <Field value={p.city} onInput={(v) => set({ city: v })} label="City" max={80} />
      <GenrePicker genres={p.genres} onChange={(g) => set({ genres: g })} />
      <SectionTitle>About the label</SectionTitle>
      <Field value={p.about} onInput={(v) => set({ about: v })} label="About" multiline rows={3} max={2000} />
      <SectionTitle>Roster</SectionTitle>
      {p.roster.map((r) => (
        <div class="row">
          <span class="grow">{r}</span>
          <button class="icon-btn" aria-label={`Remove ${r}`} onClick={() => set({ roster: p.roster.filter((x) => x !== r) })}><Trash2 size={16} /></button>
        </div>
      ))}
      <div class="row">
        <span class="grow"><Field value={newArtist} onInput={setNewArtist} label="Add an artist" max={80} /></span>
        <Button kind="secondary" disabled={!newArtist.trim() || p.roster.length >= LABEL_MAX_ROSTER} onClick={addArtist}>Add</Button>
      </div>
      <Footnote>Artists on the label, shown on your page.</Footnote>
      <SectionTitle>Demos</SectionTitle>
      <Toggle label="Accepting demos" checked={p.acceptingDemos} onChange={(v) => set({ acceptingDemos: v })} />
      {p.acceptingDemos && (
        <Field value={p.demoNotes} onInput={(v) => set({ demoNotes: v })} label="What to send (e.g. private SoundCloud links, up to 3 tracks)"
          multiline rows={2} max={LABEL_DEMO_NOTES_LENGTH} />
      )}
      <Footnote>{p.acceptingDemos ? "Artists see a Send a demo button on your page. Demos arrive in Messages, so you can reply there."
        : "The Send a demo button is hidden. Artists can still message you."}</Footnote>
      <PortfolioEditor items={p.portfolio ?? []} onChange={(w) => set({ portfolio: w })} uid={uid} role="label" onBusy={setUploading} onUploaded={(i) => uploaded.push(i)} />
      <SectionTitle>Contact and links</SectionTitle>
      <Field value={p.contactName} onInput={(v) => set({ contactName: v })} label="Contact name (A&R, booking)" max={80} />
      <Field value={p.phone} onInput={(v) => set({ phone: v })} label="Phone" type="tel" max={80} />
      <Field value={p.email} onInput={(v) => set({ email: v })} label="Email" type="email" />
      <Field value={p.website} onInput={(v) => set({ website: v })} label="Website" />
      <Field value={p.instagram} onInput={(v) => set({ instagram: v })} label="Instagram @handle" />
      <Field value={p.soundcloud} onInput={(v) => set({ soundcloud: v })} label="SoundCloud link" />
      <Field value={p.spotify} onInput={(v) => set({ spotify: v })} label="Spotify link" />
      <Footnote>Shown on your page on Artist Sphere.</Footnote>
      <Toggle label="Show the label on Artist Sphere" checked={p.published} onChange={(v) => set({ published: v })} />
    </FormScreen>
  );
}

/** An artist sends a label a track: a link and a note, delivered as a message in the label's Messages. */
export function DemoForm({ label }: { label: LabelProfile }) {
  const nav = useNav();
  const [title, setTitle] = useState("");
  const [link, setLink] = useState("");
  const [note, setNote] = useState("");
  const [busy, run] = useBusy();
  const send = async () => {
    const problem = Demo.problems(link)[0];
    if (problem) { await notice(problem, "Couldn't send"); return; }
    await run(async () => {
      if (!SocialModel.me.get()) await SocialModel.refresh();
      const me = SocialModel.me.get();
      if (!me) throw new MarketError(`Set up your artist profile first (Profile tab), so ${label.name} can see who you are and hear more of your stuff.`);
      const chat = await Connect.open(labelIdentity(label), me);
      await Connect.send(Demo.message(title, link, note), chat.id, Session.me);
      await notice(`It's in your messages with ${label.name}. Their reply shows up there.`, "Demo sent");
      nav.pop();
    }, "Couldn't send");
  };
  return (
    <FormScreen title="Send a demo" confirm="Send" busy={busy} confirmEnabled={link.trim() !== ""} onConfirm={send}>
      {label.demoNotes && (
        <>
          <SectionTitle>What {label.name} wants</SectionTitle>
          <p class="pre">{label.demoNotes}</p>
        </>
      )}
      <SectionTitle>The track</SectionTitle>
      <Field value={title} onInput={setTitle} label="Track title" max={Demo.titleLength} />
      <Field value={link} onInput={setLink} label="Link (SoundCloud, Dropbox, Google Drive...)" type="url" />
      <Footnote>Use a private or unlisted link if it isn't out yet.</Footnote>
      <SectionTitle>Message</SectionTitle>
      <Field value={note} onInput={setNote} label="Message" multiline rows={4} max={Demo.noteLength} />
      <Footnote>Who you are and why it fits the label. It arrives in {label.name}'s Messages with your profile, so they can reply there.</Footnote>
    </FormScreen>
  );
}
