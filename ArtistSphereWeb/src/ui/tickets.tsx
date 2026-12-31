// Tickets: a host's events, the editor, the sales dashboard and guest list, the door scanner (the
// computer's or phone's camera), the Events tab on profiles, buying, and Your tickets with their QR
// codes. The web version of ui/TicketsUI.kt.

import { useEffect, useRef, useState } from "preact/hooks";
import jsQR from "jsqr";
import { Ban, CircleCheck, Plus, QrCode, ScanLine, Share2, Ticket as TicketIcon, Trash2, Undo2, Users, WifiOff, Minus } from "lucide-preact";
import {
  type BoughtOrder, type BoughtTicket, type EventListing, type ScanResult, type Ticket, type TicketCart, type TicketOrder, type TicketTier,
  TicketMath, TicketRules, allIn, canBuy, canBuyTickets, canRemove, cartCount, cartFit, cartMaximum, cartQuote, cartSet, eventCapacity,
  eventStatusLabel, isCancelled, isPast, minimumCapacity, newEvent, newTier, orderNote, orderStatusLabel, orderSummary, priceLabel,
  scanDetail, scanTitle, sortOrders, ticketShort, ticketsSold, tierLeft, tierSold, webURL,
} from "../logic/tickets";
import { PayMath } from "../logic/payments";
import { placeIsValid, placeLabel, placeOfVenue } from "../logic/social";
import { searchKey } from "../logic/market";
import { friendly, quietly } from "../data/backend";
import { Market } from "../data/market";
import { PayModel } from "../data/pay";
import { Session } from "../data/session";
import { useStores } from "../data/store";
import { Tickets } from "../data/tickets";
import {
  Button, Card, DateTimeRow, Empty, FeatureCard, Field, FormScreen, Footnote, IntField, LabeledRow, Loading, NumberField, Screen, SectionTitle,
  Segmented, Spinner, confirmDialog, fmt, notice, share, useBusy, useNav,
} from "./kit";
import { PlacePicker, QRCode, placeFrom } from "./media";
import { SearchField } from "./bookings";

// MARK: Your events

export function EventsScreen() {
  const nav = useNav();
  useStores(PayModel.payout);
  const [events, setEvents] = useState<EventListing[] | null>(null);
  const [preparing, setPreparing] = useState(false);
  useEffect(() => Tickets.listenMine(Session.me, setEvents), []);
  const all = events ?? [];
  const upcoming = all.filter((e) => !isCancelled(e) && !isPast(e));
  const finished = all.filter((e) => isCancelled(e) || isPast(e)).reverse();
  const ready = PayModel.stage() === "ready";
  async function create() {
    let draft = newEvent();
    if (!ready) draft = { ...draft, status: "paused" };
    // A venue's own address is filled in to start with.
    if (Session.role === "venue") {
      setPreparing(true);
      const v = await quietly(() => Market.venue(Session.me));
      const p = v && placeOfVenue(v);
      if (p) draft = { ...draft, place: p };
      setPreparing(false);
    }
    nav.push(() => <EventEditor start={draft} />);
  }
  return (
    <Screen title="Events">
      <div class="pad column">
        {!ready && <Footnote>Set up payouts in the Pay tab before you sell tickets, so the money has somewhere to go. You can make events now and put them on sale after.</Footnote>}
        <Button icon={<Plus size={18} />} disabled={preparing} onClick={create}>New event</Button>
        <Footnote>People on Artist Sphere buy right in the app from your profile's Events tab, with a card, Apple Pay or Google Pay. Fans without the app can use your ticket link. Buyers pay a service fee on top, so you get the full ticket price. You scan their tickets at the door.</Footnote>
        {upcoming.length > 0 && <SectionTitle>Coming up</SectionTitle>}
        {upcoming.map((e) => <EventRow e={e} onClick={() => nav.push(() => <EventDashboard start={e} />)} />)}
        {finished.length > 0 && <SectionTitle>Past and cancelled</SectionTitle>}
        {finished.map((e) => <EventRow e={e} onClick={() => nav.push(() => <EventDashboard start={e} />)} />)}
        {events && all.length === 0 && <Empty title="No events yet" icon={<TicketIcon size={40} />} detail="Make one for your next show and share its ticket link." />}
        {!events && <Loading />}
      </div>
    </Screen>
  );
}

function EventRow({ e, onClick }: { e: EventListing; onClick: () => void }) {
  const sold = `${ticketsSold(e)} of ${eventCapacity(e)} sold`;
  const tone = isCancelled(e) ? "bad" : e.status === "paused" ? "warn" : "muted";
  return (
    <button class="event-row" onClick={onClick}>
      <EventDateBadge date={e.startsAt} />
      <span class="grow">
        <b>{e.title}</b>
        <small class="muted block">{e.place.name}</small>
        <small class={`block bold ${tone}`}>{isCancelled(e) ? "Cancelled" : isPast(e) ? sold : e.status === "paused" ? `Paused · ${sold}` : sold}</small>
      </span>
    </button>
  );
}

/** "MAR / 14", like a ticket stub. */
export const EventDateBadge = ({ date }: { date: Date }) => (
  <span class="date-badge">
    <span>{date.toLocaleDateString(undefined, { month: "short" }).toUpperCase()}</span>
    <b>{date.getDate()}</b>
  </span>
);

// MARK: Editing

function EventEditor({ start }: { start: EventListing }) {
  const nav = useNav();
  useStores(PayModel.payout);
  const [e, setE] = useState(start);
  const [busy, run] = useBusy();
  const isNew = !e.id;
  const set = (x: Partial<EventListing>) => setE((v) => ({ ...v, ...x }));
  const setTier = (i: number, t: TicketTier) => setE((v) => ({ ...v, tiers: v.tiers.map((x, j) => (j === i ? t : x)) }));
  return (
    <FormScreen title={isNew ? "New event" : "Edit event"} confirm="Save" busy={busy} onConfirm={() => run(async () => { await Tickets.save(e); nav.pop(); }, "Almost there")}>
      <Field value={e.title} onInput={(v) => set({ title: v })} label="Event name" max={TicketRules.TITLE_LENGTH} />
      <DateTimeRow label="Starts" value={e.startsAt} onChange={(d) => set({ startsAt: d })} notBefore={isNew ? new Date() : null} />
      <LabeledRow label={placeIsValid(e.place) ? e.place.name : "Where? Find it on Google Maps"} value={e.place.address}
        onClick={() => nav.push(() => <PlacePicker prompt="Where is it?" picked={(p) => set({ place: placeFrom(p) })} />)} />
      <SectionTitle>About the event</SectionTitle>
      <Field value={e.details} onInput={(v) => set({ details: v })} label="Details" multiline rows={4} max={TicketRules.DETAILS_LENGTH} />
      <Footnote>The lineup, door time, age limit: anything buyers should know.</Footnote>
      <SectionTitle>Tickets</SectionTitle>
      {e.tiers.map((t, i) => (
        <div class="row">
          <button type="button" class="plain left grow" onClick={() => nav.push(() => <TierEditor start={t} minimum={minimumCapacity(e, t)} onChange={(n) => setTier(i, n)} />)}>
            <span>{t.name || "New ticket"}</span>
            <small class="muted block">{t.capacity} for sale{tierSold(e, t) > 0 ? ` · ${tierSold(e, t)} sold` : ""}</small>
          </button>
          <span>{t.price > 0 ? PayMath.format(t.price) : "Set a price"}</span>
          <button type="button" class="icon-btn" aria-label="Remove" onClick={() => {
            if (canRemove(e, t)) set({ tiers: e.tiers.filter((_, j) => j !== i) });
            else void notice("Tickets that have sold can't be removed. Lower how many are for sale instead.");
          }}><Trash2 size={18} /></button>
        </div>
      ))}
      {e.tiers.length < TicketRules.MAX_TIERS && (
        <button type="button" class="text-btn icon" onClick={() => set({ tiers: [...e.tiers, newTier("", e.tiers[e.tiers.length - 1]?.price ?? 2000)] })}>
          <Plus size={18} />Add a kind of ticket
        </button>
      )}
      <Footnote>For example General admission, VIP or Early bird, each with its own price and number. Buyers pay a service fee on top, so you get the full price.</Footnote>
      <Segmented<"onSale" | "paused"> options={["onSale", "paused"]} selected={e.status === "paused" ? "paused" : "onSale"} text={(s) => (s === "onSale" ? "On sale" : "Paused")} onSelect={(s) => set({ status: s })} />
      <Footnote>{PayModel.stage() !== "ready" ? "Set up payouts in the Pay tab before putting tickets on sale. Until then, save it as Paused." : "Paused keeps the ticket page up but stops sales."}</Footnote>
    </FormScreen>
  );
}

function TierEditor({ start, minimum, onChange }: { start: TicketTier; minimum: number; onChange: (t: TicketTier) => void }) {
  const [t, setT] = useState(start);
  const set = (x: Partial<TicketTier>) => { const n = { ...t, ...x }; setT(n); onChange(n); };
  const q = PayMath.ticketQuote(t.price, 1);
  return (
    <Screen title={t.name || "Ticket"}>
      <div class="form">
        <Field value={t.name} onInput={(v) => set({ name: v })} label="Name, like General admission or VIP" max={TicketRules.TIER_NAME_LENGTH} />
        <NumberField value={PayMath.dollars(t.price)} onChange={(v) => set({ price: PayMath.cents(v) })} label="Price" />
        <IntField value={t.capacity} onChange={(v) => set({ capacity: v })} label="How many for sale" />
        {minimum > 0 && <Footnote>{minimum} already sold or being bought, so it can't go below that.</Footnote>}
        <Field value={t.details} onInput={(v) => set({ details: v })} label="Details (optional): what's included" multiline rows={2} max={TicketRules.TIER_DETAILS_LENGTH} />
        {t.price >= TicketRules.MIN_PRICE && (
          <>
            <SectionTitle>For one ticket</SectionTitle>
            <Card>
              <LabeledRow label="You get" value={PayMath.format(t.price)} />
              <LabeledRow label="Service fee" value={PayMath.format(q.fee)} />
              <LabeledRow label="Buyer pays" value={PayMath.format(q.total)} bold />
            </Card>
            <Footnote>The service fee covers card processing and Artist Sphere (5% + 99¢ a ticket). Buyers see the price with fees included.</Footnote>
          </>
        )}
      </div>
    </Screen>
  );
}

// MARK: An event's dashboard

function EventDashboard({ start }: { start: EventListing }) {
  const nav = useNav();
  const [e, setE] = useState<EventListing>(start);
  const [orders, setOrders] = useState<TicketOrder[]>([]);
  const [tickets, setTickets] = useState<Ticket[]>([]);
  const [scanning, setScanning] = useState(false);
  const [busy, run] = useBusy();
  useEffect(() => {
    const offs = [
      Tickets.listenEvent(start.id, (x) => (x ? setE(x) : nav.pop())),
      Tickets.listenOrders(start.id, start.hostId, setOrders),
      Tickets.listenTickets(start.id, setTickets),
    ];
    return () => offs.forEach((o) => o());
  }, [start.id]);
  const [soldCount, earned] = TicketMath.sales(orders);
  const admitted = TicketMath.checkedIn(tickets);
  const valid = tickets.filter((t) => t.status !== "void").length;
  const url = webURL(e);
  const tone = isCancelled(e) ? "bad" : e.status === "paused" ? "warn" : "good";
  return (
    <Screen title="Event" actions={!isCancelled(e) && <button class="text-btn" onClick={() => nav.push(() => <EventEditor start={e} />)}>Edit</button>}>
      <div class="pad column">
        <h2 class="title">{e.title}</h2>
        <span>{fmt.fullDateTime(e.startsAt)}</span>
        <Footnote>{placeLabel(e.place)}</Footnote>
        <b class={tone}>{isPast(e) && !isCancelled(e) ? "Over" : eventStatusLabel[e.status]}</b>
        {!isCancelled(e) && (
          <>
            <Button icon={<ScanLine size={18} />} onClick={() => setScanning(true)}>Scan tickets at the door</Button>
            {url && <Button kind="secondary" icon={<Share2 size={18} />} onClick={() => void share(`Tickets for ${e.title}\n${url}`)}>Share the ticket link</Button>}
            <Footnote>People with the app buy from your profile's Events tab. For everyone else, post the link, put it in your bio, or turn it into a QR code for posters.</Footnote>
          </>
        )}
        <SectionTitle>Sales</SectionTitle>
        <Card>
          {e.tiers.map((t) => <LabeledRow label={t.name} value={`${tierSold(e, t)} of ${t.capacity} · ${PayMath.format(t.price)}`} />)}
          <LabeledRow label="Tickets sold" value={String(soldCount)} />
          <LabeledRow label="You've made" value={PayMath.format(earned)} />
          <LabeledRow label="Checked in" value={`${admitted} of ${valid}`} />
        </Card>
        <Footnote>Ticket money lands in your Stripe balance, then your bank, like other payments (Pay → Balance, payouts and bank).</Footnote>
        <Card><LabeledRow label="Guest list" value={`${TicketMath.guests(orders).length} orders`} onClick={() => nav.push(() => <GuestList orders={orders} tickets={tickets} />)} /></Card>
        {!isCancelled(e) && (
          <>
            {!isPast(e) && (
              <Button kind="secondary" disabled={busy} onClick={() => run(() => Tickets.setStatus(e, e.status === "onSale" ? "paused" : "onSale"))}>
                {e.status === "onSale" ? "Pause sales" : "Put tickets on sale"}
              </Button>
            )}
            <button class="text-btn danger" disabled={busy} onClick={async () => {
              const msg = ticketsSold(e) > 0
                ? `Sales stop and the ticket page says it's cancelled. ${ticketsSold(e)} tickets have been sold, and buyers aren't refunded automatically: contact Artist Sphere (Profile → Settings → Help and contact) to refund them. This can't be undone.`
                : "Sales stop and the ticket page says it's cancelled. This can't be undone.";
              if (await confirmDialog(`Cancel ${e.title}?`, msg, "Cancel event")) await run(() => Tickets.setStatus(e, "cancelled"));
            }}>Cancel event</button>
          </>
        )}
        {orders.length === 0 && ticketsSold(e) === 0 && (
          <button class="text-btn danger" disabled={busy} onClick={async () => {
            if (await confirmDialog(`Delete ${e.title}?`, "Its ticket page stops working.", "Delete event")) await run(async () => { await Tickets.delete(e.id); nav.pop(); });
          }}>Delete event</button>
        )}
      </div>
      {scanning && <Scanner event={e} tickets={tickets} onClose={() => setScanning(false)} />}
    </Screen>
  );
}

/** Who bought tickets, A to Z, and how many of each order have come in. */
function GuestList({ orders, tickets }: { orders: TicketOrder[]; tickets: Ticket[] }) {
  const [search, setSearch] = useState("");
  const all = TicketMath.guests(orders);
  const key = searchKey(search);
  const shown = key ? all.filter((o) => searchKey(`${o.name} ${o.email}`).includes(key)) : all;
  const refunded = orders.filter((o) => o.status === "refunded" || o.status === "disputed");
  return (
    <Screen title="Guest list">
      <div class="pad column">
        <SearchField text={search} onInput={setSearch} placeholder="Name or email" />
        {all.length === 0 && <Empty title="No tickets sold yet" icon={<Users size={40} />} detail="Buyers show up here as soon as they've paid." />}
        {shown.map((o) => {
          const scanned = TicketMath.scanned(o, tickets);
          return (
            <div class="guest">
              <span class="spread"><b>{o.name || "No name"}</b><small class={"bold " + (scanned === o.count ? "good" : "muted")}>{scanned}/{o.count} in</small></span>
              <span>{orderSummary(o)}</span>
              {o.email && <small class="muted">{o.email}</small>}
            </div>
          );
        })}
        {refunded.length > 0 && <SectionTitle>Refunded or disputed</SectionTitle>}
        {refunded.map((o) => <div class="guest"><span>{o.name || "No name"}</span><small class="muted">{orderSummary(o)} · {orderStatusLabel[o.status]}</small></div>)}
      </div>
    </Screen>
  );
}

// MARK: The door

interface Detector { detect(source: CanvasImageSource): Promise<{ rawValue: string }[]> }

/** Full-screen camera that checks each ticket's QR code with the server, so a copy can't get in twice. */
function Scanner({ event, tickets, onClose }: { event: EventListing; tickets: Ticket[]; onClose: () => void }) {
  const video = useRef<HTMLVideoElement>(null);
  const [cameraError, setCameraError] = useState<string | null>(null);
  const [result, setResult] = useState<ScanResult | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [undoText, setUndoText] = useState<string | null>(null);
  const state = useRef({ busy: false, lastText: "", lastAt: 0 });

  function buzz(good: boolean) {
    navigator.vibrate?.(good ? 40 : [40, 60, 40]);
  }

  async function handle(text: string) {
    const s = state.current;
    if (s.busy) return;
    // The camera sees the same code many times a second.
    const now = Date.now();
    if (text === s.lastText && now - s.lastAt < 4000) return;
    s.lastText = text;
    s.lastAt = now;
    s.busy = true;
    setBusy(true);
    setProblem(null);
    try {
      const r = await Tickets.checkIn(event.id, text);
      setResult(r);
      setUndoText(r.kind === "admit" ? text : null);
      buzz(r.kind === "admit");
    } catch (e) {
      setProblem(friendly(e));
      s.lastText = "";
      buzz(false);
    }
    s.busy = false;
    setBusy(false);
  }

  useEffect(() => {
    let stream: MediaStream | null = null;
    let raf = 0;
    let stopped = false;
    const canvas = document.createElement("canvas");
    const g = canvas.getContext("2d", { willReadFrequently: true })!;
    const Native = (window as unknown as { BarcodeDetector?: new (o: { formats: string[] }) => Detector }).BarcodeDetector;
    const detector = Native ? new Native({ formats: ["qr_code"] }) : null;
    void (async () => {
      try {
        stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: { ideal: "environment" } }, audio: false });
      } catch {
        setCameraError("Artist Sphere needs the camera to scan tickets. Allow it in your browser's address bar (the camera icon), then try again.");
        return;
      }
      if (stopped) { stream.getTracks().forEach((t) => t.stop()); return; }
      const v = video.current!;
      v.srcObject = stream;
      await v.play().catch(() => {});
      let lastScan = 0;
      const tick = async (t: number) => {
        if (stopped) return;
        if (t - lastScan > 150 && v.videoWidth) {
          lastScan = t;
          try {
            let text: string | null = null;
            if (detector) {
              text = (await detector.detect(v))[0]?.rawValue ?? null;
            } else {
              const scale = Math.min(1, 640 / Math.max(v.videoWidth, v.videoHeight));
              canvas.width = Math.round(v.videoWidth * scale);
              canvas.height = Math.round(v.videoHeight * scale);
              g.drawImage(v, 0, 0, canvas.width, canvas.height);
              const img = g.getImageData(0, 0, canvas.width, canvas.height);
              text = jsQR(img.data, img.width, img.height, { inversionAttempts: "dontInvert" })?.data ?? null;
            }
            if (text) void handle(text);
          } catch { /* next frame */ }
        }
        raf = requestAnimationFrame(tick);
      };
      raf = requestAnimationFrame(tick);
    })();
    const esc = (e: KeyboardEvent) => e.key === "Escape" && onClose();
    document.addEventListener("keydown", esc);
    return () => {
      stopped = true;
      cancelAnimationFrame(raf);
      stream?.getTracks().forEach((t) => t.stop());
      document.removeEventListener("keydown", esc);
    };
  }, []);

  const r = result;
  const color = r?.kind === "admit" ? "#2e7d32" : r?.kind === "undone" ? "#666" : "#c62828";
  return (
    <div class="scanner" role="dialog" aria-modal="true" aria-label="Scan tickets">
      <video ref={video} playsInline muted />
      {!cameraError && <div class="scan-frame" />}
      <div class="scan-top">
        <span class="grow"><b>{event.title}</b><small class="block">Checked in {TicketMath.checkedIn(tickets)} of {tickets.filter((t) => t.status !== "void").length}</small></span>
        <Button small full={false} onClick={onClose}>Done</Button>
      </div>
      <div class="scan-bottom">
        {cameraError ? <ScanCard color="#666" icon={<Ban size={36} />} title="No camera" detail={cameraError} />
          : busy ? <Spinner />
            : problem ? <ScanCard color="#666" icon={<WifiOff size={36} />} title="Couldn't check" detail={problem} />
              : r ? (
                <>
                  <ScanCard color={color} icon={r.kind === "admit" ? <CircleCheck size={36} /> : r.kind === "undone" ? <Undo2 size={36} /> : <Ban size={36} />}
                    title={scanTitle[r.kind]} detail={scanDetail(r, fmt.time)} />
                  {r.kind === "admit" && undoText && (
                    <Button kind="secondary" full={false} onClick={async () => {
                      setBusy(true);
                      try {
                        setResult(await Tickets.checkIn(event.id, undoText, true));
                        setUndoText(null);
                        state.current.lastText = "";
                      } catch (e) { setProblem(friendly(e)); }
                      setBusy(false);
                    }}>Undo this scan</Button>
                  )}
                </>
              ) : <span class="scan-hint">Point the camera at a ticket's QR code.</span>}
      </div>
    </div>
  );
}

const ScanCard = ({ color, icon, title, detail }: { color: string; icon: preact.ComponentChildren; title: string; detail: string }) => (
  <div class="scan-card" style={{ background: color }}>{icon}<span><b>{title}</b><span class="block">{detail}</span></span></div>
);

// MARK: On profiles

/** A profile's Events tab: upcoming events with Tickets buttons. On your own, a way in to sell tickets. */
/** `compact`: shares the tab with services and prices, so no events is one quiet line, not a big empty screen. */
export function ProfileEventsTab({ events, loaded, isMine, name, compact }: { events: EventListing[]; loaded: boolean; isMine: boolean; name: string; compact?: boolean }) {
  const nav = useNav();
  return (
    <div class="pad column">
      {isMine && <Button kind="secondary" icon={<TicketIcon size={18} />} onClick={() => nav.push(() => <EventsScreen />)}>Sell tickets to your events</Button>}
      {events.length === 0 && (loaded && compact
        ? <Footnote>{isMine ? "No upcoming events. Make one and people buy tickets right here." : "No upcoming shows with tickets right now."}</Footnote>
        : loaded
        ? <Empty title="No upcoming events" icon={<TicketIcon size={40} />} detail={isMine ? "Make an event. People buy tickets right here on your profile, or from its ticket link." : `When ${name} sells tickets to a show, it shows up here.`} />
        : <Loading />)}
      {events.map((e) => <EventCard event={e} mine={isMine} />)}
    </div>
  );
}

function EventCard({ event, mine }: { event: EventListing; mine: boolean }) {
  const nav = useNav();
  const url = webURL(event);
  return (
    <div class={"event-card" + (mine ? " tappable" : "")} onClick={() => mine && nav.push(() => <EventDashboard start={event} />)}>
      <EventDateBadge date={event.startsAt} />
      <div class="grow column tight">
        <b>{event.title}</b>
        <small class="muted">{fmt.dateTime(event.startsAt)}</small>
        <small class="muted">{placeLabel(event.place)}</small>
        <div class="spread">
          <b class="small">{priceLabel(event)}</b>
          {mine ? <small class="muted">{ticketsSold(event)} of {eventCapacity(event)} sold</small>
            // Artists sell tickets rather than buy them; they can still pass a show's link along.
            : canBuy(event) && !canBuyTickets(Session.role) ? (url ? <Button small full={false} kind="secondary" icon={<Share2 size={16} />}
                onClick={() => void share(`Tickets for ${event.title}\n${url}`, event.title)}>Share</Button> : null)
            : canBuy(event) ? <Button small full={false} onClick={() => nav.push(() => <BuyTickets start={event} />)}>Tickets</Button>
              : <small class="muted">{event.status === "paused" ? "Not on sale yet" : "Sold out"}</small>}
        </div>
      </div>
    </div>
  );
}

// MARK: Buying

/** Pick tickets and pay, without leaving the app. */
function BuyTickets({ start }: { start: EventListing }) {
  const nav = useNav();
  const [e, setE] = useState(start);
  const [cart, setCart] = useState<TicketCart>({});
  const [name, setName] = useState("");
  const [bought, setBought] = useState<BoughtOrder | null>(null);
  const [busy, run] = useBusy();
  // What's left changes live as other people buy.
  useEffect(() => Tickets.listenEvent(start.id, (x) => { if (x) { setE(x); setCart((c) => cartFit(c, x)); } }), [start.id]);
  if (bought) {
    return <Screen title="Tickets" left={<button class="text-btn" onClick={() => nav.pop()}>Done</button>}><BoughtOrderBody o={bought} justBought /></Screen>;
  }
  const quote = cartQuote(cart, e);
  return (
    <Screen title="Tickets" left={<button class="text-btn" disabled={busy} onClick={() => nav.pop()}>Cancel</button>}>
      <div class="pad column">
        {/* A poster across the top (branding/redesign/board.png), then the facts in two columns. */}
        <FeatureCard title={e.title} subtitle={e.hostName ? `Hosted by ${e.hostName}` : ""} tall tagColor="var(--pink)"
          tag={e.startsAt.toLocaleDateString(undefined, { weekday: "short", month: "short", day: "numeric" }).toUpperCase()} />
        <div class="poster-facts">
          <span><small>When</small><b>{fmt.fullDateTime(e.startsAt)}</b></span>
          <span><small>Where</small><b>{placeLabel(e.place)}</b></span>
        </div>
        {e.details.trim() && <p class="pre">{e.details}</p>}
        {!canBuy(e) && <Footnote tone="error">{isCancelled(e) ? "This event was cancelled." : isPast(e) ? "This event has already happened." : e.status === "paused" ? "Tickets aren't on sale right now." : "Sold out."}</Footnote>}
        <SectionTitle>Tickets</SectionTitle>
        {e.tiers.map((t) => {
          const left = tierLeft(e, t);
          const n = cart[t.id] ?? 0;
          return (
            <div class="tier">
              <span class="grow">
                <b>{t.name}</b>
                {t.details && <small class="muted block">{t.details}</small>}
                <span class="block">{PayMath.format(allIn(t.price))} incl. fees</span>
                {left === 0 ? <small class="bad bold">Sold out</small> : left <= 10 && <small class="warn bold">Only {left} left</small>}
              </span>
              {left > 0 && canBuy(e) && (
                <span class="stepper">
                  <button aria-label={`One less ${t.name}`} disabled={n === 0} onClick={() => setCart(cartSet(cart, t, n - 1, e))}><Minus size={16} /></button>
                  <b>{n}</b>
                  <button aria-label={`One more ${t.name}`} disabled={n >= cartMaximum(cart, t, e)} onClick={() => setCart(cartSet(cart, t, n + 1, e))}><Plus size={16} /></button>
                </span>
              )}
            </div>
          );
        })}
        <Footnote>Prices include the service fee. Up to {TicketRules.MAX_PER_ORDER} tickets an order.</Footnote>
        <SectionTitle>Name for the guest list</SectionTitle>
        <Field value={name} onInput={setName} label="Your name" max={80} />
        <Footnote>Leave it blank to use your profile name.</Footnote>
        {quote && (
          <>
            <Card>
              <LabeledRow label={`Tickets (${cartCount(cart)})`} value={PayMath.format(quote.amount)} />
              <LabeledRow label="Service fee" value={PayMath.format(quote.fee)} />
              <LabeledRow label="Total" value={PayMath.format(quote.total)} bold />
            </Card>
            <Footnote>Pay with a card, Apple Pay or Google Pay, right here through Stripe. The host gets the full ticket price; the service fee covers card processing and Artist Sphere. Your tickets show up straight away.</Footnote>
            {/* The pay button stays pinned to the bottom while they scroll. */}
            <div class="buy-bar">
              <Button busy={busy} disabled={!canBuy(e)} onClick={() => run(async () => {
                const r = await Tickets.buy(e, cart, name);
                if (r.kind === "bought") setBought(r.order);
              })}>Pay {PayMath.format(quote.total)}</Button>
            </div>
          </>
        )}
      </div>
    </Screen>
  );
}

/** Every ticket you've bought (Pay → Your tickets). */
export function MyTicketsScreen() {
  const nav = useNav();
  const [orders, setOrders] = useState<BoughtOrder[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    Tickets.mine().then(setOrders).catch((e) => { setError(friendly(e)); setOrders([]); });
  }, []);
  const [upcoming, past] = sortOrders(orders ?? []);
  return (
    <Screen title="Your tickets" tabRoot>
      <div class="pad column">
        {orders == null ? <Loading /> : orders.length === 0 && (
          <Empty title="No tickets yet" icon={<TicketIcon size={40} />} detail={error ?? "Tickets you buy from an artist's or venue's Events tab show up here, ready to scan at the door."} />
        )}
        {upcoming.length > 0 && <SectionTitle>Coming up</SectionTitle>}
        {upcoming.map((o) => <BoughtRow o={o} onClick={() => nav.push(() => <Screen title="Tickets"><BoughtOrderBody o={o} /></Screen>)} />)}
        {past.length > 0 && <SectionTitle>Past, cancelled and refunded</SectionTitle>}
        {past.map((o) => <BoughtRow o={o} onClick={() => nav.push(() => <Screen title="Tickets"><BoughtOrderBody o={o} /></Screen>)} />)}
      </div>
    </Screen>
  );
}

function BoughtRow({ o, onClick }: { o: BoughtOrder; onClick: () => void }) {
  const note = orderNote(o);
  return (
    <button class="event-row" onClick={onClick}>
      {o.event && <EventDateBadge date={o.event.startsAt} />}
      <span class="grow">
        <b>{o.event?.title ?? "Event"}</b>
        <small class="muted block">{orderSummary(o)}</small>
        {note && <small class="bad bold block">{note}</small>}
      </span>
    </button>
  );
}

/** One order: the event, and each ticket's QR code to show at the door. */
function BoughtOrderBody({ o, justBought }: { o: BoughtOrder; justBought?: boolean }) {
  const note = orderNote(o);
  return (
    <div class="pad column">
      {justBought && <b class="good">You're going! Find these anytime in Your tickets.</b>}
      {o.event && (
        <div>
          <h2 class="title">{o.event.title}</h2>
          <span class="block">{fmt.fullDateTime(o.event.startsAt)}</span>
          <small class="muted block">{[o.event.placeName, o.event.placeAddress].filter(Boolean).join(", ")}</small>
          {o.event.hostName && <small class="muted block">Hosted by {o.event.hostName}</small>}
        </div>
      )}
      {note && <p class="bad">{o.status === "paid" ? `${note}. Contact the host about a refund.` : `${note}: these tickets won't scan at the door.`}</p>}
      <div class="tickets">{o.tickets.map((t) => <TicketCard t={t} voided={o.status !== "paid"} />)}</div>
      <Card>
        <LabeledRow label={orderSummary(o)} value={PayMath.format(o.subtotal)} />
        <LabeledRow label="Service fee" value={PayMath.format(o.fee)} />
        <LabeledRow label="Paid" value={PayMath.format(o.total)} bold />
      </Card>
      <Footnote><QrCode size={13} /> Show the code on your phone at the door, or print this page.</Footnote>
    </div>
  );
}

/** One ticket: a big QR code for the door scanner. */
function TicketCard({ t, voided }: { t: BoughtTicket; voided: boolean }) {
  const usable = !voided && t.status === "valid";
  return (
    <div class={"ticket" + (usable ? "" : " void")}>
      <div class="spread"><b>{t.tierName}</b>{t.of > 1 && <span>{t.n} of {t.of}</span>}</div>
      <QRCode text={t.qr} />
      <code>{ticketShort(t)}</code>
      {t.holderName && <span>{t.holderName}</span>}
      {t.status === "used" ? <b>Scanned in</b> : !usable && <b class="bad">Not valid</b>}
    </div>
  );
}
