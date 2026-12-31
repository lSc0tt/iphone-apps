// The Pay tab: set up payouts (to get paid), pay someone you've booked or messaged, tickets, and every
// payment. Plus the Stripe payment window. The web version of ui/Pay.kt.

import { useEffect, useRef, useState } from "preact/hooks";
import type { Stripe, StripeElements } from "@stripe/stripe-js";
import { loadStripe } from "@stripe/stripe-js";
import {
  ArrowDownLeft, ArrowUpRight, BadgeCheck, ChevronRight, CircleAlert, CreditCard, ExternalLink, Inbox, Landmark, Send, Users,
} from "lucide-preact";
import {
  type Payment, type PayMethod, type PayPerson, PAYMENT_NOTE_LENGTH, PayMath, PayRules, PaymentList, payMethodLabel, payPeople,
  paymentOther, paymentOtherName, paymentStatusLabel,
} from "../logic/payments";
import { canBuyTickets, canSellTickets } from "../logic/tickets";
import { quietly } from "../data/backend";
import { ConnectModel } from "../data/connect";
import { BookingsModel } from "../data/market";
import { Pay, PayModel, type StripeRequest, type StripeResult, stripeDialog } from "../data/pay";
import { Session, blockedStore } from "../data/session";
import { useStore, useStores } from "../data/store";
import {
  Badge, Button, Card, Empty, Field, Footnote, LabeledRow, NumberField, Progress, Screen, SectionTitle, Spinner, fmt, notice,
  openURL, useBusy, useNav,
} from "./kit";
import { PersonRow } from "./media";
import { EventsScreen, MyTicketsScreen } from "./tickets";
import { GigButtons, GigSections } from "./gigs";
import { BookingsList } from "./bookings";
import { otherParty, waitingOn } from "../logic/market";

/**
 * The artists' Pay tab: one page you scroll, the gig tracker (with booking requests) first and
 * payments under it. Your venues and + are in the top bar; the waiting booking requests count is on
 * the tab. Venues get PayScreen on its own.
 */
export function PayTabScreen() {
  const { left, actions } = GigButtons();
  return (
    <Screen title="Gigs & Pay" back={false} tabRoot left={left} actions={actions}>
      {/* The v2 design boards' look (board 5): the afterglow behind, cards and ticket stubs on it. */}
      <div class="pad column afterglow">
        <GigSections />
        <h2 class="page-heading later">Pay</h2>
        <PaySections />
      </div>
    </Screen>
  );
}

/**
 * The Pay tab: set up payouts (to get paid), pay someone you've booked or messaged, tickets, and every
 * payment. Venues' has their booking requests at the top (`showsRequests`), as artists have on Gigs & Pay.
 */
export function PayScreen({ showsRequests = false }: { showsRequests?: boolean }) {
  const nav = useNav();
  const blocked = useStore(blockedStore);
  const bookings = useStore(BookingsModel.all);
  const waiting = bookings.filter((b) => !blocked.has(otherParty(b, Session.me)) && waitingOn(b, Session.me)).length;
  return (
    <Screen title="Pay" back={false} tabRoot>
      <div class="pad column afterglow">
        {showsRequests && (
          <Card>
            <button class="row tappable" onClick={() => nav.push(() => <BookingsList />)}>
              <Inbox size={18} /><span class="row-label">Booking requests</span><Badge count={waiting} /><ChevronRight size={18} />
            </button>
          </Card>
        )}
        <PaySections />
      </div>
    </Screen>
  );
}

/** Payouts, paying someone, tickets and every payment: the Pay screen, or the bottom of Gigs & Pay. */
function PaySections() {
  const nav = useNav();
  const blocked = useStore(blockedStore);
  const payments = useStore(PayModel.payments);
  const payout = useStore(PayModel.payout);
  const loaded = useStore(PayModel.loaded);
  const [busy, run] = useBusy();
  const me = Session.me;
  const list = PaymentList.visible(payments, me, blocked);
  const year = new Date().getFullYear();
  const [received, sent] = PaymentList.totals(payments, me, year);
  const stage = PayModel.stage();

  // Stripe may have finished checking someone's details since the last visit, or they've just come
  // back from Stripe's form in another tab.
  useEffect(() => {
    void quietly(Pay.refreshPayouts);
    const back = () => document.visibilityState === "visible" && void quietly(Pay.refreshPayouts);
    document.addEventListener("visibilitychange", back);
    return () => document.removeEventListener("visibilitychange", back);
  }, []);

  const openStripe = (link: () => Promise<string>) => run(async () => {
    // Opened before the wait, so the browser doesn't block it as a pop-up.
    const w = window.open("about:blank", "_blank");
    try {
      const url = await link();
      if (w) w.location.href = url;
      else openURL(url);
    } catch (e) {
      w?.close();
      throw e;
    }
  });

  return (
    <>
        <SectionTitle>Getting paid</SectionTitle>
        <Card>
          {stage === "none" && <button class="text-btn icon" disabled={busy} onClick={() => openStripe(Pay.setupLink)}><Landmark size={18} />Set up payouts</button>}
          {stage === "unfinished" && (
            <button class="text-btn icon" disabled={busy} onClick={() => openStripe(Pay.setupLink)}>
              <CircleAlert size={18} />{payout?.detailsSubmitted ? "Stripe is checking your details" : "Finish setting up payouts"}
            </button>
          )}
          {stage === "ready" && (
            <>
              <span class="good row-plain"><BadgeCheck size={18} /> You can get paid</span>
              <button class="text-btn icon" disabled={busy} onClick={() => openStripe(Pay.dashboardLink)}><ExternalLink size={18} />Balance, payouts and bank</button>
            </>
          )}
          {busy && <Progress value={null} />}
        </Card>
        <Footnote>{stage === "none"
          ? "Payments go through Stripe. You'll give Stripe your name, the last four of your SSN (or your business's EIN) and a bank account, once. Artist Sphere never sees them. Stripe's form opens in a new tab; come back here when you're done."
          : stage === "unfinished"
            ? (payout?.detailsSubmitted ? "Stripe sometimes needs a day to check. Click to see if it needs anything else." : "Stripe still needs a few details before people can pay you.")
            : "Money people send you lands in your bank, usually within 2 business days."}</Footnote>

        {/* Venues pay the artists they book; artists are the ones getting paid (PayRules). */}
        {PayRules.canPay(Session.role) && (
          <>
            <Button icon={<Send size={18} />} onClick={() => {
              const people = payPeople(BookingsModel.all.get(), ConnectModel.chats.get(), me, Session.role, blocked);
              nav.push(() => <PayPersonPicker people={people} pick={(p) => { nav.pop(); setTimeout(() => nav.push(() => <PayForm person={p} />), 0); }} />);
            }}>Pay an artist</Button>
            <Footnote>Pay an artist you've booked or messaged, from your bank account (lowest fee) or by card, Apple Pay or Google Pay. {PayMath.feeRule}</Footnote>
          </>
        )}

        <SectionTitle>Tickets</SectionTitle>
        {/* Artists sell tickets to their shows; they don't buy them in the app (canBuyTickets). */}
        <Card>
          {canBuyTickets(Session.role) && <LabeledRow label="Your tickets" onClick={() => nav.push(() => <MyTicketsScreen />)} />}
          {canSellTickets(Session.role) && <LabeledRow label="Sell tickets" onClick={() => nav.push(() => <EventsScreen />)} />}
        </Card>
        <Footnote>{canBuyTickets(Session.role)
          ? "Your tickets: shows you've bought tickets to, ready to scan at the door. Sell tickets: people buy right in the app with a card, Apple Pay or Google Pay, and you scan them in at the door."
          : "Sell tickets to your shows: fans buy from your ticket link with a card, Apple Pay or Google Pay, and you scan them in at the door."}</Footnote>

        {(received > 0 || sent > 0) && (
          <>
            <h3 class="list-heading">{year} through Artist Sphere</h3>
            <Card>
              <LabeledRow label="Received" value={<span class="mono green-text">{PayMath.format(received)}</span>} />
              <LabeledRow label="Sent" value={<span class="mono">{PayMath.format(sent)}</span>} />
            </Card>
          </>
        )}
        <h3 class="list-heading">Payments</h3>
        {loaded && list.length === 0 && <Footnote>No payments yet.</Footnote>}
        <Card class={list.length ? "" : "hidden"}>{list.map((p) => <PaymentRow p={p} me={me} onClick={() => nav.push(() => <PaymentDetail p={p} />)} />)}</Card>
    </>
  );
}

export function PaymentRow({ p, me, onClick }: { p: Payment; me: string; onClick: () => void }) {
  // The amount in mono (green for money in that's landed; v2 design boards, board 5), with a wristband
  // tag while it's still on its way. PaymentRow in PayViews.swift.
  const sent = p.from === me;
  const landed = p.status === "succeeded";
  const tone = p.status === "pending" ? "gray" : p.status === "processing" ? "cyan" : "amber";
  return (
    <button class="pay-row" onClick={onClick}>
      <span class={"pay-dir " + (sent ? "out" : "in")} aria-hidden="true">{sent ? <ArrowUpRight size={18} /> : <ArrowDownLeft size={18} />}</span>
      <span class="grow">
        <b>{sent ? "To" : "From"} {paymentOtherName(p, me)}</b>
        <small class="muted block">{p.note || fmt.dateTime(p.createdAt)}</small>
      </span>
      <span class="end column tight">
        <span class={"mono" + (!sent && landed ? " green-text" : "")}>{(sent ? "−" : "+") + PayMath.format(p.amount)}</span>
        {!landed && <span class={`tag ${tone}`}>{paymentStatusLabel[p.status]}</span>}
      </span>
    </button>
  );
}

export function PaymentDetail({ p }: { p: Payment }) {
  const me = Session.me;
  const sent = p.from === me;
  const other = paymentOtherName(p, me);
  void paymentOther;
  const help: Record<Payment["status"], string> = {
    pending: "This payment wasn't finished, so no money moved.",
    processing: sent
      ? "Sent from your bank account. It usually takes about 4 business days to clear. If your account is short, the bank sends it back and you'll see it here."
      : `${other} sent this from their bank account. It usually clears in about 4 business days, then goes to your bank on Stripe's payout schedule.`,
    failed: p.method === "bank"
      ? (sent ? "Your bank didn't send this payment (often because the account was short), so no money moved. Try again, or pay by card."
        : "Their bank didn't send this payment, so no money moved. Ask them to try again.")
      : "The card was declined, so no money moved. Try again with another card.",
    refunded: "This payment was refunded.",
    disputed: "The card holder disputed this payment with their bank. Stripe emails the recipient about what happens next.",
    canceled: "Canceled. No money moved.",
    succeeded: sent ? `Paid. To ask for a refund, message ${other}; they can refund it from their Stripe dashboard.`
      : "Paid. It goes to your bank on Stripe's payout schedule (Pay → Balance, payouts and bank).",
  };
  return (
    <Screen title={sent ? "Sent" : "Received"}>
      <div class="pad column">
        <Card>
          <LabeledRow label={sent ? "To" : "From"} value={other} />
          <LabeledRow label="Amount" value={PayMath.format(p.amount)} />
          {sent && <LabeledRow label="Service fee" value={PayMath.format(p.fee)} />}
          {sent && <LabeledRow label="You were charged" value={PayMath.format(p.total)} />}
          <LabeledRow label="Paid with" value={payMethodLabel[p.method ?? "card"]} />
          <LabeledRow label="Status" value={paymentStatusLabel[p.status]} />
          <LabeledRow label="Date" value={fmt.dateTime(p.createdAt)} />
          {p.note && <LabeledRow label="Note" value={p.note} />}
        </Card>
        <Footnote>{help[p.status]}</Footnote>
      </div>
    </Screen>
  );
}

/** Who to pay: the people you've booked or messaged. */
function PayPersonPicker({ people, pick }: { people: PayPerson[]; pick: (p: PayPerson) => void }) {
  return (
    <Screen title="Pay who?">
      {people.length === 0 && <Empty title="Nobody to pay yet" icon={<Users size={40} />} detail="You can pay anyone you've had a booking with or messaged on Artist Sphere." />}
      <div class="list">{people.map((p) => <PersonRow photo={p.photoURL} name={p.name} detail={p.role === "artist" ? "Artist" : "Venue"} onClick={() => pick(p)} />)}</div>
    </Screen>
  );
}

/** How much, and a note; then Stripe's payment window. */
export function PayForm({ person, amount = 0, bookingId = "", startNote = "" }: { person: PayPerson; amount?: number; bookingId?: string; startNote?: string }) {
  const nav = useNav();
  useStores(PayModel.payments);
  const [dollars, setDollars] = useState(amount);
  const [note, setNote] = useState(startNote);
  const [payable, setPayable] = useState<boolean | null>(null);
  // Bank first: it's far cheaper for the payer.
  const [method, setMethod] = useState<PayMethod>("bank");
  const [busy, run] = useBusy();
  useEffect(() => { void Pay.canBePaid(person.uid).then(setPayable); }, [person.uid]);
  const cents = PayMath.cents(dollars);
  const q = PayMath.quote(cents, method);
  const problem = cents > 0 ? PayMath.problem(cents, method) : null;
  const pay = () => run(async () => {
    const done = await Pay.pay(person.uid, person.name, cents, note, bookingId, method);
    if (!done) return;
    await notice(method === "bank"
      ? `${PayMath.format(cents)} is on its way to ${person.name}. Bank payments usually clear in about 4 business days; you'll both see it in Pay.`
      : `${person.name} got ${PayMath.format(cents)}.`, method === "bank" ? "Payment sent" : "Paid");
    nav.pop();
  }, "Couldn't pay");

  return (
    <Screen title="Pay" left={<button class="text-btn" onClick={() => nav.pop()}>Cancel</button>}>
      <div class="form">
        <SectionTitle>Pay {person.name}</SectionTitle>
        <NumberField value={dollars} onChange={setDollars} label="Amount" />
        <Field value={note} onInput={setNote} label="What's it for? (optional)" max={PAYMENT_NOTE_LENGTH} />
        {problem && <Footnote tone="error">{problem}</Footnote>}
        <SectionTitle>Pay with</SectionTitle>
        {(["bank", "card"] as PayMethod[]).map((m) => (
          <label class="method">
            <input type="radio" name="method" checked={method === m} onChange={() => setMethod(m)} />
            {m === "bank" ? <Landmark size={20} /> : <CreditCard size={20} />}
            <span class="grow">{payMethodLabel[m]}<small class="muted block">{m === "bank" ? "Lowest fee · arrives in about 4 business days" : "Instant · higher fee"}</small></span>
            {cents >= PayMath.MIN_CENTS && <small class="muted">+{PayMath.format(PayMath.quote(cents, m).fee)}</small>}
          </label>
        ))}
        {cents >= PayMath.MIN_CENTS && !problem && (
          <>
            <Card>
              <LabeledRow label={`${person.name} gets`} value={PayMath.format(q.amount)} />
              <LabeledRow label="Service fee" value={PayMath.format(q.fee)} />
              <LabeledRow label="You pay" value={PayMath.format(q.total)} bold />
            </Card>
            <Footnote>{method === "bank"
              ? `You'll log in to your bank in Stripe's secure window. Artist Sphere never sees your bank details. The money leaves your account now and reaches ${person.name} in about 4 business days.`
              : PayMath.feeRule}</Footnote>
          </>
        )}
        {payable === false && <Footnote tone="warn">{person.name} hasn't set up payouts yet. Ask them to open the Pay tab and click Set up payouts.</Footnote>}
        <Button busy={busy} disabled={payable === false || cents < PayMath.MIN_CENTS || !!problem} onClick={pay}>
          {cents > 0 ? `Pay ${PayMath.format(q.total)}` : "Pay"}
        </Button>
      </div>
    </Screen>
  );
}

// MARK: Stripe's payment window

const stripes = new Map<string, Promise<Stripe | null>>();
const stripeFor = (key: string) => {
  if (!stripes.has(key)) stripes.set(key, loadStripe(key));
  return stripes.get(key)!;
};

/**
 * Stripe's Payment Element in a dialog: card, Apple Pay, Google Pay, or a bank account (Stripe's
 * own bank login). Everything typed goes straight to Stripe in its own frames. The app shell mounts
 * this once; data/pay.ts asks it to show a payment.
 */
export function StripeDialog() {
  const [req, setReq] = useState<(StripeRequest & { done: (r: StripeResult) => void }) | null>(null);
  useEffect(() => {
    stripeDialog.present = (r) => new Promise((done) => setReq({ ...r, done }));
    return () => { stripeDialog.present = null; };
  }, []);
  if (!req) return null;
  return <StripeForm req={req} close={(r) => { req.done(r); setReq(null); }} />;
}

function StripeForm({ req, close }: { req: StripeRequest; close: (r: StripeResult) => void }) {
  const box = useRef<HTMLDivElement>(null);
  const [stripe, setStripe] = useState<Stripe | null>(null);
  const [elements, setElements] = useState<StripeElements | null>(null);
  const [ready, setReady] = useState(false);
  const [paying, setPaying] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let gone = false;
    void (async () => {
      const s = await stripeFor(req.publishableKey);
      if (gone) return;
      if (!s) { setError("Couldn't load Stripe. Check your connection and try again."); return; }
      const els = s.elements({
        clientSecret: req.clientSecret,
        appearance: {
          theme: "night",
          variables: { colorPrimary: "#fe0557", colorBackground: "#1c1c1e", borderRadius: "10px", fontFamily: "system-ui, sans-serif" },
        },
      });
      const el = els.create("payment", { layout: "tabs", wallets: { applePay: "auto", googlePay: "auto" } });
      el.on("ready", () => setReady(true));
      el.mount(box.current!);
      setStripe(s);
      setElements(els);
    })();
    return () => { gone = true; };
  }, []);

  async function submit(e: Event) {
    e.preventDefault();
    if (!stripe || !elements) return;
    setPaying(true);
    setError(null);
    const { error: err, paymentIntent } = await stripe.confirmPayment({
      elements,
      // Only methods that need a full-page step (some banks) leave the page; they come back here.
      confirmParams: { return_url: location.href },
      redirect: "if_required",
    });
    setPaying(false);
    if (err) {
      setError(err.message ?? "The payment didn't go through.");
      return;
    }
    const s = paymentIntent?.status;
    if (s === "succeeded" || s === "processing" || (req.delayed && s === "requires_action")) close("completed");
    else setError("The payment didn't finish. Try again.");
  }

  return (
    <div class="scrim">
      <form class="dialog pay-dialog" onSubmit={submit} aria-label="Payment">
        <div class="spread">
          <h2>{req.title}</h2>
          <b>{req.amountLabel}</b>
        </div>
        {!ready && !error && <div class="center pad"><Spinner /></div>}
        <div ref={box} />
        {error && <Footnote tone="error">{error}</Footnote>}
        <Footnote>Payments are processed by Stripe. Artist Sphere never sees card or bank details.</Footnote>
        <div class="dialog-buttons">
          <button type="button" class="text-btn" disabled={paying} onClick={() => close("canceled")}>Cancel</button>
          <Button type="submit" full={false} busy={paying} disabled={!ready}>Pay {req.amountLabel}</Button>
        </div>
      </form>
    </div>
  );
}
