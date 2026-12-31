// The artists' Gigs tab: booking requests at the top, this year's money, then every gig. The gig
// tracker lives in this browser, like it lives on the phone. The web version of ui/Gigs.kt.

import type { ComponentChildren } from "preact";
import { useEffect, useState } from "preact/hooks";
import { Car, ChevronRight, CircleCheck, Inbox, Mail, Map as MapIcon, MapPin, MessageSquare, Music, Phone, Plus, Share2, Sheet } from "lucide-preact";
import {
  type Gig, GIG_STATUSES, GigMath, GigPlan, MileageRate, gigStatus, gigStatusLabel, gigTitle, hasPlace, newGig,
} from "../logic/gigs";
import { waitingOn, otherParty } from "../logic/market";
import { money } from "../logic/payments";
import { mapsURL } from "../logic/social";
import { friendly } from "../data/backend";
import { GigStore, Reminders } from "../data/gigstore";
import { BookingsModel } from "../data/market";
import { Places } from "../data/places";
import { Session, blockedStore } from "../data/session";
import { useStore } from "../data/store";
import {
  Badge, Button, Card, DateTimeRow, Empty, Field, FormScreen, Footnote, LabeledRow, Menu, MinutesStepper, NumberField, Picker, Screen,
  SectionTitle, Segmented, Spinner, Toggle, download, fmt, share, useNav,
} from "./kit";
import { PlacePicker } from "./media";
import { BookingsList } from "./bookings";

const yearOf = (g: Gig) => new Date(g.date).getFullYear();

/** Your venues (left) and Add gig (right), for the top bar of the artists' Gigs & Pay page. */
export function GigButtons(): { left: ComponentChildren; actions: ComponentChildren } {
  const nav = useNav();
  return {
    left: <button class="icon-btn" aria-label="Your venues" title="Your venues" onClick={() => nav.push(() => <YourVenues />)}><MapIcon size={21} /></button>,
    actions: <button class="icon-btn" aria-label="Add gig" title="Add gig" onClick={() => nav.push(() => <GigEditor start={newGig()} isNew />)}><Plus size={24} /></button>,
  };
}

/**
 * The artists' gig tracker, as the first part of the Gigs & Pay page (PayTabScreen): tonight's
 * show, booking requests, this year's money, then every gig.
 */
export function GigSections() {
  const nav = useNav();
  const all = useStore(GigStore.gigs);
  const bookings = useStore(BookingsModel.all);
  const blocked = useStore(blockedStore);
  const gigs = [...all].sort((a, b) => b.date - a.date);
  const today = new Date();
  today.setHours(0, 0, 0, 0);
  const upcoming = gigs.filter((g) => g.date >= today.getTime()).reverse();
  const past = gigs.filter((g) => g.date < today.getTime());
  const owed = past.filter((g) => !g.paid && gigStatus(g) === "CONFIRMED").reduce((s, g) => s + g.pay, 0);
  const waiting = bookings.filter((b) => !blocked.has(otherParty(b, Session.me)) && waitingOn(b, Session.me)).length;
  const year = new Date().getFullYear();
  const t = GigMath.totals(gigs.filter((g) => yearOf(g) === year));
  const now = new Date();
  const showDay = [...gigs].reverse().find((g) =>
    GigPlan.isShowDay(new Date(g.date), g.loadIn != null ? new Date(g.loadIn) : null, g.setMinutes, gigStatus(g), now));
  return (
    <>
        <h2 class="page-heading">Gigs</h2>
        {/* Tonight's show, big and glanceable, above everything else. */}
        {showDay && <ShowDayCard g={showDay} />}
        {/* Booking requests live here for artists, as on the phones. */}
        <Card>
          <button class="row tappable" onClick={() => nav.push(() => <BookingsList />)}>
            <Inbox size={18} /><span class="row-label">Booking requests</span><Badge count={waiting} /><ChevronRight size={18} />
          </button>
        </Card>
        {/* This year at a glance, in a rimmed card (v2 design boards, board 5): what you earned in big
            numbers, a green tag when you're paid up or an amber one for what's owed, and the miles.
            Click for the full Money screen (totals, tax export, settings). */}
        <button class="money-card plain left" onClick={() => nav.push(() => <MoneyScreen />)}>
          <span class="rim-card">
            <span class="spread"><span class="muted">Earned in {year}</span><ChevronRight size={18} class="muted" /></span>
            <b class="big-money">{money(t.income)}</b>
            {t.owed > 0 ? <span class="tag amber">Owed {money(t.owed)}</span> : t.income > 0 && <span class="tag green glow">Paid up</span>}
          </span>
          <span class="money-stats">
            <span class="plain-card"><small class="mono amber-text">OWED TO YOU</small><b>{money(t.owed)}</b></span>
            <span class="plain-card"><small class="mono cyan-text">MILES</small><b>{t.miles.toFixed(0)}</b></span>
          </span>
        </button>
        {gigs.length === 0 && <Empty title="No gigs yet" icon={<Music size={40} />} detail="Click + to add your next show: the venue, the pay, the setlist and how far you drove." />}
        {upcoming.length > 0 && <h3 class="list-heading">Coming up</h3>}
        {upcoming.map((g) => <GigRow g={g} />)}
        {past.length > 0 && <h3 class="list-heading">Past</h3>}
        {past.map((g) => <GigRow g={g} />)}
        {owed > 0 && <Footnote><span class="amber-text">{money(owed)} still owed to you.</span></Footnote>}
        <Footnote>Your gigs are kept in this browser, separately from your phone's. Nothing about them is sent anywhere.</Footnote>
    </>
  );
}

/**
 * Show day at a glance: where, when, who to call and whether it's paid, readable mid-load-in.
 * Shows from 6 hours before load-in until an hour after the set (GigPlan.isShowDay).
 */
function ShowDayCard({ g }: { g: Gig }) {
  const [now, setNow] = useState(() => new Date());
  useEffect(() => {
    const t = setInterval(() => setNow(new Date()), 30_000);
    return () => clearInterval(t);
  }, []);
  const start = new Date(g.date);
  const loadIn = g.loadIn != null ? new Date(g.loadIn) : null;
  const directions = GigPlan.directionsURL(g.venueAddress, g.latitude, g.longitude);
  const tel = GigPlan.phoneURL(g.contactPhone);
  const sms = GigPlan.phoneURL(g.contactPhone, "sms");
  return (
    <>
      <SectionTitle>Show day</SectionTitle>
      <Card class="show-day">
        <div class="countdown">{GigPlan.countdown(start, loadIn, g.setMinutes, now)}</div>
        <h3>{gigTitle(g)}</h3>
        <div class="stats">
          {loadIn && <span><small class="muted">Load-in</small><b>{fmt.time(loadIn)}</b></span>}
          <span><small class="muted">Set</small><b>{fmt.time(start)}</b></span>
          {g.setMinutes > 0 && <span><small class="muted">Length</small><b>{GigPlan.setLength(g.setMinutes)}</b></span>}
          {g.pay > 0 && <span><small class="muted">{g.paid ? "Paid" : "Pay"}</small><b class={g.paid ? "good" : ""}>{money(g.pay)}</b></span>}
        </div>
        <div class="wrap">
          {directions && <a class="btn secondary" href={directions} target="_blank" rel="noopener"><Car size={18} /> Directions</a>}
          {tel && <a class="btn secondary" href={tel}><Phone size={18} /> Call</a>}
          {sms && <a class="btn secondary" href={sms}><MessageSquare size={18} /> Text</a>}
        </div>
        {g.contactName.trim() && <Footnote>Ask for {g.contactName.trim()}</Footnote>}
        {g.pay > 0 && !g.paid && start < now && (
          <Button icon={<CircleCheck size={18} />} onClick={() => GigStore.upsert({ ...g, paid: true })}>Mark as paid</Button>
        )}
      </Card>
    </>
  );
}

/**
 * A gig as a ticket stub (v2 design boards, board 2): the date big on the stub (lit pink while it's coming
 * up), the times and pay in mono, and wristband tags for paid, owed, on hold or cancelled.
 */
function GigRow({ g }: { g: Gig }) {
  const nav = useNav();
  const s = gigStatus(g);
  const now = Date.now();
  const start = new Date(g.date);
  const today = new Date();
  today.setHours(0, 0, 0, 0);
  const lit = g.date >= today.getTime() && s !== "CANCELLED";
  const time = fmt.time(start);
  const when = g.loadIn != null && g.date >= now ? `Load-in ${fmt.time(new Date(g.loadIn))} · ${time}` : time;
  return (
    <div class={"gig-stub" + (s === "CANCELLED" ? " cancelled" : "")}>
      <button class="plain left grow stub-body" onClick={() => nav.push(() => <GigEditor start={g} />)}>
        <span class={"stub-date" + (lit ? " lit" : "")} aria-hidden="true">
          <small>{start.toLocaleDateString(undefined, { weekday: "short" }).toUpperCase()}</small>
          <b>{String(start.getDate()).padStart(2, "0")}</b>
          <small>{start.toLocaleDateString(undefined, { month: "short" }).toUpperCase()}</small>
        </span>
        <span class="stub-info">
          <b class={"stub-title" + (s === "CANCELLED" ? " strike" : "")}>{gigTitle(g)}</b>
          <span class="visually-hidden">{fmt.dateTime(start)}</span>
          <small class="mono muted block">{g.pay > 0 ? `${when} · ${money(g.pay)}` : when}</small>
          <span class="wrap tight">
            {s === "HOLD" && <span class="tag pink2">{gigStatusLabel[s]}</span>}
            {s === "CANCELLED" && <span class="tag gray">{gigStatusLabel[s]}</span>}
            {g.pay > 0 && g.date < now && s === "CONFIRMED" && (g.paid ? <span class="tag green glow">Paid</span> : <span class="tag amber">Owed</span>)}
          </span>
        </span>
      </button>
      <Menu vertical items={[
        { label: g.paid ? "Mark unpaid" : "Mark paid", onClick: () => GigStore.upsert({ ...g, paid: !g.paid }) },
        { label: "Delete", danger: true, onClick: () => GigStore.delete(g) },
      ]} />
    </div>
  );
}

export function GigEditor({ start, isNew }: { start: Gig; isNew?: boolean }) {
  const nav = useNav();
  const [g, setG] = useState(start);
  const [roundTrip, setRoundTrip] = useState(true);
  const [working, setWorking] = useState(false);
  const [milesError, setMilesError] = useState<string | null>(null);
  const home = GigStore.home;
  const set = (x: Partial<Gig>) => setG((v) => ({ ...v, ...x }));

  // Saved gigs save as you go, like the phones; new ones on Save.
  useEffect(() => { if (!isNew) GigStore.upsert(g); }, [g]);

  async function workOutMiles(from = g) {
    if (!home || from.latitude == null || from.longitude == null) return;
    setWorking(true);
    try {
      const one = await Places.drivingMiles(home, [from.latitude, from.longitude]);
      set({ miles: Math.round(one * (roundTrip ? 2 : 1) * 10) / 10 });
      setMilesError(null);
    } catch (e) {
      setMilesError(`Couldn't get a driving route: ${friendly(e)}`);
    }
    setWorking(false);
  }

  /** Moving the gig moves its load-in with it. */
  const setDate = (d: Date) => setG((v) => ({ ...v, date: d.getTime(), loadIn: v.loadIn != null ? v.loadIn + (d.getTime() - v.date) : null }));
  const s = gigStatus(g);
  const rate = MileageRate.rate(new Date(g.date), null);
  const tel = GigPlan.phoneURL(g.contactPhone), sms = GigPlan.phoneURL(g.contactPhone, "sms"), mail = GigPlan.emailURL(g.contactEmail);

  const body = (
    <>
      <SectionTitle>When and where</SectionTitle>
      <Segmented options={GIG_STATUSES} selected={s} text={(x) => gigStatusLabel[x]} onSelect={(x) => set({ statusRaw: x })} />
      <DateTimeRow label="Set time" value={new Date(g.date)} onChange={setDate} />
      <LabeledRow label={g.venueName || "Choose venue"} value={g.venueAddress} onClick={() => nav.push(() => (
        <PlacePicker prompt="Find the venue" picked={(p) => {
          const next = { ...g, venueName: p.name, venueAddress: p.address, latitude: p.latitude, longitude: p.longitude };
          setG(next);
          setMilesError(null);
          if (home && next.miles === 0) void workOutMiles(next);
        }} />
      ))} />
      <Field value={g.venueName} onInput={(v) => set({ venueName: v })} label="Or type a venue name" />
      <SectionTitle>Times</SectionTitle>
      <Toggle label="Load-in time" checked={g.loadIn != null} onChange={(on) => set({ loadIn: on ? g.date - 3_600_000 : null })} />
      {g.loadIn != null && <DateTimeRow label="Load-in" value={new Date(g.loadIn)} onChange={(d) => set({ loadIn: d.getTime() })} />}
      <MinutesStepper label="Set length" minutes={g.setMinutes} max={600} onChange={(m) => set({ setMinutes: m })} />
      {Reminders.enabled && s === "CONFIRMED" && <Footnote>You get a reminder 2 hours before {g.loadIn == null ? "the set" : "load-in"} while Artist Sphere is open.</Footnote>}
      <SectionTitle>Booker or contact</SectionTitle>
      <Field value={g.contactName} onInput={(v) => set({ contactName: v })} label="Name" />
      <Field value={g.contactPhone} onInput={(v) => set({ contactPhone: v })} label="Phone" type="tel" />
      <Field value={g.contactEmail} onInput={(v) => set({ contactEmail: v })} label="Email" type="email" />
      <div class="wrap">
        {tel && <a class="text-btn icon" href={tel}><Phone size={16} />Call</a>}
        {sms && <a class="text-btn icon" href={sms}><MessageSquare size={16} />Text</a>}
        {mail && <a class="text-btn icon" href={mail}><Mail size={16} />Email</a>}
      </div>
      <SectionTitle>Money</SectionTitle>
      <NumberField value={g.pay} onChange={(v) => set({ pay: v })} label="Pay" />
      <Toggle label="Paid" checked={g.paid} onChange={(v) => set({ paid: v })} />
      <Field value={g.paymentMethod} onInput={(v) => set({ paymentMethod: v })} label="Paid how? (cash, Venmo, check...)" />
      <NumberField value={g.expenses} onChange={(v) => set({ expenses: v })} label="Expenses" />
      <SectionTitle>Driving</SectionTitle>
      <NumberField value={g.miles} onChange={(v) => set({ miles: v })} label="Miles" prefix={null} />
      <Toggle label="Round trip" checked={roundTrip} onChange={setRoundTrip} />
      <button type="button" class="text-btn" disabled={working || !hasPlace(g) || !home} onClick={() => void workOutMiles()}>
        Work out the drive from home {working && <Spinner small />}
      </button>
      <Footnote>{!home ? "Set your home address in Gigs → Money → Settings to work out miles."
        : !hasPlace(g) ? "Choose the venue from Google Maps to work out miles."
          : milesError ?? `Deduction at $${rate.toFixed(3)}/mile (IRS rate on this date): ${money(g.miles * rate)}.`}</Footnote>
      <SectionTitle>Setlist</SectionTitle>
      <Field value={g.setlist} onInput={(v) => set({ setlist: v })} label="Setlist" multiline rows={4} />
      <SectionTitle>Notes</SectionTitle>
      <Field value={g.notes} onInput={(v) => set({ notes: v })} label="Notes" multiline rows={2} />
      {!isNew && (
        <>
          <Button kind="secondary" icon={<Share2 size={18} />} onClick={() => void share(GigPlan.daySheet(g), gigTitle(g))}>Share day sheet</Button>
          <Footnote>Where, when, the contact, setlist and notes, for your bandmates. Pay isn't included.</Footnote>
          <button type="button" class="text-btn danger" onClick={() => { GigStore.delete(g); nav.pop(); }}>Delete gig</button>
        </>
      )}
    </>
  );
  if (isNew) return <FormScreen title="New gig" confirm="Save" onConfirm={() => { GigStore.upsert(g); nav.pop(); }}>{body}</FormScreen>;
  return <Screen title={gigTitle(g)}><div class="form">{body}</div></Screen>;
}

/** The year's money, the tax export, and settings. */
function MoneyScreen() {
  const nav = useNav();
  const gigs = useStore(GigStore.gigs);
  const now = new Date().getFullYear();
  const years = [...new Set([...gigs.map(yearOf), now])].sort((a, b) => b - a);
  const [year, setYear] = useState(now);
  const [homeName, setHomeName] = useState(GigStore.homeName);
  const [rate, setRate] = useState(GigStore.rateOverride);
  const [reminders, setReminders] = useState(Reminders.enabled);
  const yearGigs = gigs.filter((g) => yearOf(g) === year);
  const override = rate > 0 ? rate : null;
  const t = GigMath.totals(yearGigs, override);
  return (
    <Screen title="Money">
      <div class="form">
        <Picker label="Year" options={years} selected={year} text={String} onSelect={setYear} />
        <Card>
          <LabeledRow label="Gigs" value={String(t.count)} />
          <LabeledRow label="Income" value={money(t.income)} />
          <LabeledRow label="Received" value={money(t.received)} />
          <LabeledRow label="Still owed" value={money(t.owed)} />
          <LabeledRow label="Expenses" value={money(t.expenses)} />
          <LabeledRow label="Miles driven" value={t.miles.toFixed(1)} />
          <LabeledRow label="Mileage deduction" value={money(t.mileageDeduction)} />
          <LabeledRow label="Net after deductions" value={money(t.net)} bold />
        </Card>
        <Footnote>Mileage uses the IRS business rate for each gig's date ({(MileageRate.irs(new Date()) * 100).toFixed(1)}¢ a mile now) unless you set your own below. Not tax advice: check with your tax preparer.</Footnote>
        <Button kind="secondary" icon={<Sheet size={18} />} disabled={yearGigs.length === 0}
          onClick={() => download(`Gigs ${year}.csv`, GigMath.csv(yearGigs, override), "text/csv")}>Export {year} as a spreadsheet</Button>
        <Footnote>A CSV file that opens in Excel, Google Sheets or Numbers, ready for Schedule C. It saves to your Downloads folder.</Footnote>
        <SectionTitle>Settings</SectionTitle>
        <LabeledRow label="Home" value={homeName || "Not set"} onClick={() => nav.push(() => (
          <PlacePicker prompt="Your home address" picked={(p) => {
            const n = p.address || p.name;
            setHomeName(n);
            GigStore.homeName = n;
            GigStore.home = [p.latitude, p.longitude];
          }} />
        ))} />
        <Toggle label="Gig and payment reminders" checked={reminders} onChange={(v) => { setReminders(v); Reminders.enabled = v; }} />
        <Footnote>Reminders show as notifications while Artist Sphere is open (in a tab or as the installed app). Allow notifications when your browser asks.</Footnote>
        <NumberField value={rate} onChange={(v) => { setRate(v); GigStore.rateOverride = v; }} label="Own mileage rate (blank: IRS)" />
      </div>
    </Screen>
  );
}

/** Every venue you've played or will play, each opening in Google Maps. */
export function YourVenues() {
  const gigs = useStore(GigStore.gigs);
  const placed = gigs.filter(hasPlace).sort((a, b) => b.date - a.date);
  const now = Date.now();
  return (
    <Screen title="Your venues">
      {placed.length === 0 && <Empty title="No venues yet" icon={<MapIcon size={40} />} detail="Pick a venue from Google Maps on a gig and it shows up here." />}
      <div class="list">
        {placed.map((g) => (
          <a class="list-row" href={mapsURL({ latitude: g.latitude!, longitude: g.longitude! })} target="_blank" rel="noopener noreferrer">
            <MapPin size={20} class={g.date > now ? "accent" : "muted"} />
            <span class="grow"><b>{gigTitle(g)}</b><small class="muted block">{fmt.date(new Date(g.date))} · {g.venueAddress}</small></span>
          </a>
        ))}
      </div>
    </Screen>
  );
}
