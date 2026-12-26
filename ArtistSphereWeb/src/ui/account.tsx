// The Profile tab (your own profile), account settings, blocked accounts, the welcome and sign-in
// screens, and installing the app on this computer. The web version of ui/Account.kt and
// ui/Onboarding.kt.

import { useEffect, useState } from "preact/hooks";
import { Building2, ChevronRight, CircleCheck, Disc3, Download, Headphones, Settings, Ticket as TicketIcon, UserPlus } from "lucide-preact";
import { type ArtistProfile, type LabelProfile, type Role, type VenueProfile, newArtist, newLabel, newVenue, roleLabel } from "../logic/market";
import { LEGAL } from "../config";
import { friendly, prefs, quietly } from "../data/backend";
import { Connect } from "../data/connect";
import { Market } from "../data/market";
import { Push, pushAvailable, pushPermission } from "../data/push";
import { Session, blockedStore, cityStore } from "../data/session";
import { Social, SocialModel } from "../data/social";
import { Store, useStore } from "../data/store";
import { Tickets } from "../data/tickets";
import { Uploads } from "../data/uploads";
import {
  Button, Card, Empty, Field, Footnote, LabeledRow, Loading, NavHost, Navigator, Screen, SectionTitle, confirmDialog, notice,
  openURL, promptDialog, showError, useBusy, useNav,
} from "./kit";
import { CityRow } from "./media";
import { ArtistProfileEditor, ArtistProfileView, LabelProfileEditor, LabelProfileView, PhotoRow, VenueProfileEditor, VenueProfileView } from "./profiles";

// MARK: Installing (Chrome and Edge offer it; Safari has File → Add to Dock)

interface InstallEvent extends Event { prompt(): Promise<void>; userChoice: Promise<{ outcome: string }> }
export const installPrompt = new Store<InstallEvent | null>(null);
// The Windows desktop app (ArtistSphereDesktop, Electron) is already installed, too.
export const installed = new Store(matchMedia("(display-mode: standalone)").matches || matchMedia("(display-mode: window-controls-overlay)").matches || navigator.userAgent.includes("Electron/"));

addEventListener("beforeinstallprompt", (e) => {
  e.preventDefault();
  installPrompt.set(e as InstallEvent);
});
addEventListener("appinstalled", () => {
  installPrompt.set(null);
  installed.set(true);
});

export async function install() {
  const e = installPrompt.get();
  if (e) {
    try {
      await e.prompt();
      await e.userChoice;
      installPrompt.set(null);
      return;
    } catch {
      // The browser refused (each prompt works once). Fall through to the instructions.
    }
  }
  const safari = /^((?!chrome|android|crios|edg).)*safari/i.test(navigator.userAgent);
  await notice(safari
    ? "In Safari on a Mac: File → Add to Dock. Artist Sphere then opens in its own window, like any other app."
    : "In Chrome or Edge, click the install icon at the right end of the address bar (a screen with a down arrow), or open the browser's menu and choose Install Artist Sphere. It then opens in its own window and from your Start menu, dock or desktop.",
  "Install Artist Sphere");
}

export function InstallButton({ small }: { small?: boolean }) {
  const prompt = useStore(installPrompt);
  const done = useStore(installed);
  if (done) return null;
  return (
    <Button kind={small ? "text" : "secondary"} full={!small} icon={<Download size={18} />} onClick={() => void install()}>
      {prompt ? "Install on this computer" : "Install as an app"}
    </Button>
  );
}

// MARK: Your profile

/** The Profile tab: your own profile, laid out like Instagram, with Edit profile and New post. */
export function AccountScreen() {
  const nav = useNav();
  const uid = Session.me;
  const role = Session.role;
  const [artist, setArtist] = useState<ArtistProfile | null>(null);
  const [venue, setVenue] = useState<VenueProfile | null>(null);
  const [label, setLabel] = useState<LabelProfile | null>(null);
  const [loaded, setLoaded] = useState(false);

  const edit = (a = artist, v = venue, l = label) => nav.push(() => (role === "artist"
    ? <ArtistProfileEditor uid={uid} start={a ?? newArtist()} onSaved={(x) => { setArtist(x); void quietly(() => SocialModel.refresh()); }} />
    : role === "label"
    ? <LabelProfileEditor uid={uid} start={l ?? newLabel()} onSaved={(x) => { setLabel(x); void quietly(() => SocialModel.refresh()); }} />
    : <VenueProfileEditor uid={uid} start={v ?? newVenue()} onSaved={(x) => { setVenue(x); void quietly(() => SocialModel.refresh()); }} />));

  useEffect(() => {
    void (async () => {
      let a: ArtistProfile | null = null, v: VenueProfile | null = null, l: LabelProfile | null = null;
      try {
        if (role === "artist") setArtist((a = await Market.artist(uid)));
        else if (role === "label") setLabel((l = await Market.label(uid)));
        else setVenue((v = await Market.venue(uid)));
      } catch (e) { await showError(e); }
      setLoaded(true);
      // First time in: go straight to setting up the profile.
      const key = `askedForProfile.${uid}`;
      if (!a && !v && !l && !prefs.get(key)) {
        prefs.set(key, "1");
        edit(a, v, l);
      }
    })();
  }, [uid]);

  const gear = <button class="icon-btn" aria-label="Account settings" title="Settings" onClick={() => nav.push(() => <AccountSettings />)}><Settings size={21} /></button>;
  if (!loaded) return <Screen title="Profile" back={false} actions={gear}><Loading /></Screen>;
  if (artist) return <ArtistProfileView artist={artist} onEdit={() => edit()} extraActions={gear} />;
  if (venue) return <VenueProfileView venue={venue} onEdit={() => edit()} extraActions={gear} />;
  if (label) return <LabelProfileView label={label} onEdit={() => edit()} extraActions={gear} />;
  return (
    <Screen title="Profile" back={false} actions={gear}>
      <Empty title={role === "artist" ? "Set up your artist profile" : role === "label" ? "Set up your label's page" : "Set up your venue profile"} icon={<UserPlus size={40} />}
        detail={role === "artist" ? "Your services and prices are what venues see when they search. Your posts and the posts you're tagged in show here."
          : role === "label" ? "Your roster, your sound and whether you take demos. Artists see it in Discover and when you book them."
          : "Artists see this when you send a booking request. Your posts and the posts you're tagged in show here."}>
        <Button full={false} onClick={() => edit()}>Set up</Button>
      </Empty>
    </Screen>
  );
}

/** A fan's Profile tab: no public profile, just their city (for Discover) and the account settings. */
export function FanAccountScreen() {
  const nav = useNav();
  const gear = <button class="icon-btn" aria-label="Account settings" title="Settings" onClick={() => nav.push(() => <AccountSettings />)}><Settings size={21} /></button>;
  return (
    <Screen title="Profile" back={false} actions={gear}>
      <div class="pad column">
        <SectionTitle>Fan account</SectionTitle>
        <Card>
          {Session.email && <LabeledRow label="Signed in as" value={Session.email} />}
          <LabeledRow label="Settings" onClick={() => nav.push(() => <AccountSettings />)} />
        </Card>
        <Footnote>Find venues and artists with the magnifying glass on Home, and buy tickets from their Events tab. Your tickets are in the Tickets tab.</Footnote>
        <FanCardEditor />
        <SectionTitle>Your city</SectionTitle>
        <CityField />
        <Footnote>Discover shows venues and artists here first. Only you can see this.</Footnote>
      </div>
    </Screen>
  );
}

/**
 * How a fan appears in messages: a name (needed to message anyone) and an optional photo, saved to
 * their fan card (fans/{uid}).
 */
function FanCardEditor() {
  const me = useStore(SocialModel.me);
  const [name, setName] = useState(me?.name ?? "");
  const [photo, setPhoto] = useState(me?.photoURL ?? "");
  const [busy, run] = useBusy();
  useEffect(() => { if (!SocialModel.me.get()) void quietly(() => SocialModel.refresh()); }, []);
  useEffect(() => { setName(me?.name ?? ""); setPhoto(me?.photoURL ?? ""); }, [me]);
  const changed = name.trim() !== (me?.name ?? "") || photo !== (me?.photoURL ?? "");
  return (
    <>
      <SectionTitle>How you appear in messages</SectionTitle>
      <PhotoRow url={photo} name={name} uid={Session.me} onChange={setPhoto} />
      <Field value={name} onInput={setName} label="Your name" max={60} autoComplete="name" />
      <Button busy={busy} disabled={!name.trim() || !changed}
        onClick={() => void run(async () => { await Connect.saveFanCard(Session.me, name, photo); await SocialModel.refresh(); })}>Save</Button>
      <Footnote>Artists and venues see this name and photo when you message them. Add a name to start a conversation.</Footnote>
    </>
  );
}

/**
 * A fan's city, picked from a city search and saved straight away. On their Profile tab and at the
 * top of Discover. Only the city's name is kept, never an address.
 */
export function CityField() {
  const saved = useStore(cityStore);
  return (
    <Card>
      <CityRow label="City" city={saved} picked={(c) => void Session.setCity(c).catch(showError)} />
    </Card>
  );
}

/** The account: type, email, notifications, blocked accounts, terms, sign out and delete. */
function AccountSettings() {
  const nav = useNav();
  const blocked = useStore(blockedStore);
  const permission = useStore(pushPermission);
  const canPush = useStore(pushAvailable);

  async function deleteAccount() {
    const fan = Session.role === "fan";
    const ok = await confirmDialog("Delete your account?",
      fan ? "Your account and likes are removed for good. Tickets you've bought still work at the door, but they won't be in the app anymore, so screenshot any you still need first."
        : "Your profile, posts and photos are removed for good, and your tags come off other people's posts. Your gigs in this browser stay.",
      fan ? "Delete account" : "Delete account and profile");
    if (!ok) return;
    let password: string | null = null;
    if (!Session.isAppleAccount) {
      password = await promptDialog("Enter your password to delete the account", "Password", "Delete", true);
      if (password == null) return;
    }
    try {
      await Session.deleteAccount(password, async (uid) => {
        await Uploads.deleteAllPortfolioFiles(uid);
        // Posts, comments, likes, follows and reviews go too.
        await Social.deleteEverything(uid);
        // Messages I sent, my chats, and activity to or from me.
        await Connect.deleteEverything(uid);
        // Events: unsold ones go; ones with sales are cancelled (buyers' orders are kept for refunds).
        await Tickets.deleteAll();
        // Firestore doesn't delete subcollections with their document, so the push list goes first.
        await Push.forgetAll(uid);
      });
    } catch (e) {
      await notice(`Couldn't delete the account: ${friendly(e)}`);
    }
  }

  return (
    <Screen title="Settings">
      <div class="pad column">
        <SectionTitle>Account</SectionTitle>
        <Card>
          <LabeledRow label="Account type" value={roleLabel(Session.role)} />
          {Session.email && <LabeledRow label="Signed in as" value={Session.email} />}
          <LabeledRow label="Blocked accounts" value={String(blocked.size)} onClick={() => nav.push(() => <Blocked />)} />
          {canPush && (
            <LabeledRow label="Notifications" value={permission === "granted" ? "On" : permission === "denied" ? "Blocked in the browser" : "Off"}
              onClick={permission === "default" ? () => void Push.enable() : undefined} />
          )}
          <LabeledRow label="Terms" onClick={() => nav.push(() => <Terms />)} />
          <LabeledRow label="Privacy policy" onClick={() => openURL(LEGAL.privacy)} />
          <LabeledRow label="Help and contact" onClick={() => openURL(LEGAL.support)} />
        </Card>
        {permission === "denied" && canPush && <Footnote>To get notifications, allow them for artistsphere.app in your browser's site settings.</Footnote>}
        <InstallButton />
        <Button kind="secondary" onClick={() => void Session.signOut()}>Sign out</Button>
        <div class="spacer" />
        <Button kind="danger" onClick={() => void deleteAccount()}>Delete account</Button>
      </div>
    </Screen>
  );
}

/** People you've blocked, with Unblock. */
function Blocked() {
  const blocked = useStore(blockedStore);
  const [names, setNames] = useState<Record<string, string>>({});
  useEffect(() => {
    void (async () => {
      for (const id of blocked) {
        // Anyone can block anyone (from posts and comments), so try both kinds of profile.
        const n = (await quietly(async () => (await Market.artist(id))?.name ?? (await Market.venue(id))?.name ?? (await Market.label(id))?.name ?? (await Connect.fanCard(id))?.name))
          ?? "Artist Sphere user";
        setNames((x) => ({ ...x, [id]: n }));
      }
    })();
  }, []);
  return (
    <Screen title="Blocked">
      <div class="pad column">
        {blocked.size === 0 && <Footnote>You haven't blocked anyone.</Footnote>}
        {[...blocked].sort().map((id) => (
          <div class="row">
            <span class="row-label">{names[id] ?? "Artist Sphere user"}</span>
            <button class="text-btn" onClick={() => void quietly(() => Session.unblock(id))}>Unblock</button>
          </div>
        ))}
      </div>
    </Screen>
  );
}

/** The rules the app stores expect for apps where people post profiles and message each other. */
export function Terms() {
  return (
    <Screen title="Terms">
      <div class="pad column">
        <h2 class="title">Using Artist Sphere</h2>
        <p>Artist Sphere connects artists and venues. By making an account you agree that:</p>
        {[
          "You'll be honest about who you are, what you offer and what you pay.",
          "No hateful, harassing, sexual, violent, illegal or spam content, in profiles, posts, comments, reviews, photos or messages. There's no tolerance for it.",
          "Reviews are honest and about a gig that actually happened.",
          "Bookings are agreements between the artist and the venue; Artist Sphere isn't a party to them. Payments in the Pay tab are processed by Stripe, and Artist Sphere never sees card or bank details.",
          "You're at least 18.",
          "Anyone can report or block a profile, post, comment, review or conversation. Reports are reviewed within 24 hours, and content or accounts that break these rules are removed.",
          "Your profile, posts, comments, reviews and who you follow are public to other Artist Sphere users. Your gig tracker (gigs, money, miles) stays on your device.",
          "You can delete your account at any time in Profile → Settings. Your profile, posts, comments, likes, follows and reviews are deleted with it.",
        ].map((t) => <p class="check"><CircleCheck size={18} class="accent" />{t}</p>)}
        <hr />
        <a class="text-btn" href={LEGAL.terms} target="_blank" rel="noopener">Full terms of use</a>
        <a class="text-btn" href={LEGAL.privacy} target="_blank" rel="noopener">Privacy policy</a>
        <a class="text-btn" href={LEGAL.support} target="_blank" rel="noopener">Help and contact</a>
      </div>
    </Screen>
  );
}

// MARK: Welcome: artist or venue, then sign in

export function Welcome() {
  const [nav] = useState(() => new Navigator(() => <WelcomeHome />));
  return <div class="welcome-shell"><NavHost nav={nav} /></div>;
}

function WelcomeHome() {
  const nav = useNav();
  return (
    <div class="welcome">
      <img src="/app/icons/icon-512.png" alt="Artist Sphere logo" width={96} height={96} class="welcome-logo" />
      <h1>Artist Sphere</h1>
      <p class="muted">The network for artists, venues, labels and the fans who go to their shows.</p>
      <h2>I'm...</h2>
      <RoleCard role="artist" title="An artist" detail="DJ, band or solo act. Share your mixes, pitch venues, answer gig openings, and track every gig, payment and mile."
        onClick={() => nav.push(() => <SignIn role="artist" />)} />
      <RoleCard role="venue" title="A venue" detail="Bar, club, restaurant or event space. Post gig openings, follow artists you like, and book them."
        onClick={() => nav.push(() => <SignIn role="venue" />)} />
      <RoleCard role="label" title="A label" detail="Record label, imprint or collective. Show your roster, take demos, and book artists for your nights."
        onClick={() => nav.push(() => <SignIn role="label" />)} />
      <RoleCard role="fan" title="A fan" detail="Find venues and artists near you, see what's on, and buy tickets to shows."
        onClick={() => nav.push(() => <SignIn role="fan" />)} />
      <InstallButton small />
    </div>
  );
}

function RoleCard({ role, title, detail, onClick }: { role: Role; title: string; detail: string; onClick: () => void }) {
  return (
    <button class="role-card" onClick={onClick}>
      {role === "artist" ? <Headphones size={32} /> : role === "venue" ? <Building2 size={32} /> : role === "label" ? <Disc3 size={32} /> : <TicketIcon size={32} />}
      <span class="grow"><b>{title}</b><span class="muted block">{detail}</span></span>
      <ChevronRight size={20} class="muted" />
    </button>
  );
}

function SignIn({ role }: { role: Role }) {
  const nav = useNav();
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [creating, setCreating] = useState(true);
  const [busy, run] = useBusy();
  useEffect(() => { Session.chosenRole = role; }, []);
  const ready = email.includes("@") && password.length >= (creating ? 8 : 1);
  return (
    <Screen title={`${roleLabel(role)} sign-in`}>
      <form class="form narrow" onSubmit={(e) => { e.preventDefault(); if (ready) void run(() => Session.signIn(email, password, creating)); }}>
        <SectionTitle>{roleLabel(role)} account</SectionTitle>
        <button type="button" class="btn apple full" disabled={busy} onClick={() => void run(() => Session.signInWithApple())}>
          <svg viewBox="0 0 17 20" width="16" height="18" aria-hidden="true"><path fill="currentColor" d="M14.1 10.6c0-2.6 2.1-3.8 2.2-3.9-1.2-1.8-3.1-2-3.7-2-1.6-.2-3.1.9-3.9.9-.8 0-2-.9-3.4-.9C3.6 4.8 2 5.8 1 7.3c-1.9 3.3-.5 8.1 1.3 10.8.9 1.3 2 2.7 3.3 2.7 1.3-.1 1.8-.9 3.4-.9s2 .9 3.4.8c1.4 0 2.3-1.3 3.2-2.6 1-1.5 1.4-2.9 1.4-3-.1 0-2.9-1.1-2.9-4.5zM11.5 3c.7-.9 1.2-2 1.1-3.2-1 0-2.3.7-3 1.6-.7.8-1.2 2-1.1 3.1 1.1.1 2.3-.6 3-1.5z" /></svg>
          Continue with Apple
        </button>
        <Footnote>Artist, venue, label and fan accounts are separate. To have more than one, use a different email or Apple ID for each.</Footnote>
        <SectionTitle>{creating ? "Or make an account with email" : "Or sign in with email"}</SectionTitle>
        <Field value={email} onInput={setEmail} label="Email" type="email" autoComplete="email" />
        <Field value={password} onInput={setPassword} label="Password (8+ characters)" type="password" autoComplete={creating ? "new-password" : "current-password"} />
        <Button type="submit" busy={busy} disabled={!ready}>{creating ? "Create account" : "Sign in"}</Button>
        <button type="button" class="text-btn" onClick={() => setCreating(!creating)}>{creating ? "I already have an account" : "I'm new here"}</button>
        {!creating && (
          <button type="button" class="text-btn" disabled={!email.includes("@")} onClick={() => void run(async () => {
            await Session.resetPassword(email);
            await notice(`Check ${email.trim()} for a link to reset your password.`);
          })}>Forgot password</button>
        )}
        <button type="button" class="text-btn" onClick={() => nav.push(() => <Terms />)}>By continuing you agree to the Terms</button>
      </form>
    </Screen>
  );
}
