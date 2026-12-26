// Welcome (artist or venue, then sign in) until there's an account; then that side's tabs. On a
// wide window the tabs are a sidebar, like Instagram on the web; on a narrow one, a bar along the
// bottom, like the phones. The web version of ui/Root.kt.

import type { JSX } from "preact";
import { useEffect, useMemo, useState } from "preact/hooks";
import { Bell, Building2, CircleDollarSign, CircleUser, Disc3, House, Inbox, Search, Send, Ticket as TicketIcon } from "lucide-preact";
import type { Role } from "../logic/market";
import { hasProfile, otherParty, waitingOn } from "../logic/market";
import { ConnectModel } from "../data/connect";
import { GigStore, Reminders } from "../data/gigstore";
import { BookingsModel } from "../data/market";
import { PayModel } from "../data/pay";
import { Push } from "../data/push";
import { Session, blockedStore, noticeStore, sessionState } from "../data/session";
import { SocialModel } from "../data/social";
import { useStore, useStores } from "../data/store";
import { Badge, Dialogs, Loading, NavHost, Navigator, navHistory, notice } from "./kit";
import { AccountScreen, FanAccountScreen, InstallButton, Welcome } from "./account";
import { MyTicketsScreen } from "./tickets";
import { ActivityScreen, BookingsList, DiscoverScreen, InboxScreen, LabelBookingsScreen } from "./bookings";
import { FeedScreen } from "./feed";
import { PayScreen, PayTabScreen, StripeDialog } from "./pay";

export function App() {
  const state = useStore(sessionState);
  const n = useStore(noticeStore);

  useEffect(() => {
    if (state.kind === "ready") {
      // Fans have no bookings or payments to keep live (tickets load on their own), but they do
      // have messages.
      if (hasProfile(state.role)) {
        BookingsModel.start(state.uid, state.role);
        PayModel.start(state.uid);
      }
      ConnectModel.start(state.uid);
      SocialModel.start(state.uid, state.role);
      void Push.start(state.uid);
    } else if (state.kind === "signedOut") {
      BookingsModel.stop();
      SocialModel.stop();
      ConnectModel.stop();
      PayModel.stop();
    }
  }, [state.kind === "ready" ? state.uid : state.kind]);

  useEffect(() => {
    if (n) void notice(n).then(() => noticeStore.set(null));
  }, [n]);

  return (
    <>
      {state.kind === "loading" && <div class="splash"><img src="/app/icons/icon-512.png" alt="" width={96} height={96} /><Loading /></div>}
      {state.kind === "signedOut" && <Welcome />}
      {state.kind === "ready" && <Tabs key={state.uid} role={state.role} />}
      <StripeDialog />
      <Dialogs />
    </>
  );
}

interface Tab {
  id: string;
  label: string;
  icon: JSX.Element;
  badge: () => number;
  root: () => JSX.Element;
}

/**
 * Artists: Home · Discover · Messages · Pay (Gigs & Pay on one page, with booking requests) · Profile.
 * Venues: Home · Messages · Requests · Pay · Profile (finding artists is behind Home's search button).
 * Fans: Home · Discover · Messages · Tickets · Profile.
 * Posting is on your own profile. The same as the phones.
 */
function Tabs({ role }: { role: Role }) {
  const blocked = useStore(blockedStore);
  useStores(BookingsModel.all, ConnectModel.chats, ConnectModel.activity, ConnectModel.seen);
  const me = Session.me;
  const waiting = () => BookingsModel.all.get().filter((b) => !blocked.has(otherParty(b, me)) && waitingOn(b, me)).length;
  const messages: Tab = { id: "messages", label: "Messages", icon: <Send />, badge: () => ConnectModel.unreadChats(blockedStore.get()), root: () => <InboxScreen /> };
  const home: Tab = { id: "home", label: "Home", icon: <House />, badge: () => 0, root: () => <FeedScreen /> };
  const discover: Tab = { id: "discover", label: "Discover", icon: <Search />, badge: () => 0, root: () => <DiscoverScreen /> };
  const tabs: Tab[] = useMemo(() => role === "fan" ? [
    home,
    discover,
    messages,
    { id: "tickets", label: "Tickets", icon: <TicketIcon />, badge: () => 0, root: () => <MyTicketsScreen /> },
    { id: "profile", label: "Profile", icon: <CircleUser />, badge: () => 0, root: () => <FanAccountScreen /> },
  ] : role === "artist" ? [
    home,
    discover,
    messages,
    { id: "pay", label: "Pay", icon: <CircleDollarSign />, badge: waiting, root: () => <PayTabScreen /> },
    { id: "profile", label: "Profile", icon: <CircleUser />, badge: () => 0, root: () => <AccountScreen /> },
  ] : role === "label" ? [
    home,
    discover,
    messages,
    { id: "requests", label: "Bookings", icon: <Inbox />, badge: waiting, root: () => <LabelBookingsScreen /> },
    { id: "profile", label: "Profile", icon: <Disc3 />, badge: () => 0, root: () => <AccountScreen /> },
  ] : [
    home,
    messages,
    { id: "requests", label: "Requests", icon: <Inbox />, badge: waiting, root: () => <BookingsList asTab /> },
    { id: "pay", label: "Pay", icon: <CircleDollarSign />, badge: () => 0, root: () => <PayScreen /> },
    { id: "profile", label: "Profile", icon: <Building2 />, badge: () => 0, root: () => <AccountScreen /> },
  ], [role]);
  const navs = useMemo(() => tabs.map((t) => new Navigator(t.root)), [tabs]);
  const [selected, setSelected] = useState(() => {
    // artistsphere.app/app/pay opens on Pay (Stripe's payout form sends people back there).
    const want = location.pathname.replace(/^\/app\/?/, "").split("/")[0];
    return Math.max(0, tabs.findIndex((t) => t.id === want));
  });

  // The browser's Back button goes back within the tab.
  useEffect(() => {
    const back = () => {
      if (navHistory.skip > 0) { navHistory.skip -= 1; return; }
      navs[selected].popOne();
    };
    addEventListener("popstate", back);
    return () => removeEventListener("popstate", back);
  }, [selected]);

  useEffect(() => {
    const id = tabs[selected].id;
    history.replaceState(history.state, "", id === "home" ? "/app" : `/app/${id}`);
  }, [selected]);

  // Artists: accepted bookings become gigs, and gigs paid through Artist Sphere are marked paid.
  useEffect(() => {
    if (role !== "artist") return;
    const sync = () => GigStore.sync(BookingsModel.all.get(), me);
    const paid = () => GigStore.markPaid(PayModel.payments.get(), me);
    sync();
    paid();
    const offs = [BookingsModel.all.subscribe(sync), PayModel.payments.subscribe(paid)];
    return () => offs.forEach((o) => o());
  }, [role]);
  useEffect(() => Reminders.reschedule(), []);

  const select = (i: number) => {
    if (i === selected) navs[i].popToRoot();
    else setSelected(i);
  };
  const openOnHome = (screen: () => JSX.Element) => {
    setSelected(0);
    navs[0].popToRoot();
    setTimeout(() => navs[0].push(screen), 0);
  };

  return (
    <div class="shell">
      <nav class="side" aria-label="Artist Sphere">
        <a class="brand" href="/" title="artistsphere.app"><img src="/app/mark.svg" alt="" width={32} height={32} />Artist Sphere</a>
        <ul>
          {tabs.map((t, i) => (
            <li><button class={i === selected ? "on" : ""} aria-current={i === selected ? "page" : undefined} onClick={() => select(i)}>
              <span class="tab-icon">{t.icon}<Badge count={t.badge()} /></span>{t.label}
            </button></li>
          ))}
          {/* Messages is a tab now. Fans get no activity (no public profile). */}
          {hasProfile(role) && (
            <>
              <li class="sep" />
              <li><button onClick={() => openOnHome(() => <ActivityScreen />)}><span class="tab-icon"><Bell /><Badge count={ConnectModel.newActivity(blocked)} /></span>Activity</button></li>
            </>
          )}
        </ul>
        <div class="side-foot"><InstallButton small /></div>
      </nav>
      <main class="main">
        {navs.map((nav, i) => <div class="tab" hidden={i !== selected}><NavHost nav={nav} active={i === selected} /></div>)}
      </main>
      <nav class="bottom" aria-label="Tabs">
        {tabs.map((t, i) => (
          <button class={i === selected ? "on" : ""} aria-current={i === selected ? "page" : undefined} onClick={() => select(i)}>
            <span class="tab-icon">{t.icon}<Badge count={t.badge()} /></span><span>{t.label}</span>
          </button>
        ))}
      </nav>
    </div>
  );
}
