// Shared pieces: navigation, screens, forms, dialogs and the small parts every screen uses. The web
// version of ui/Common.kt (Android) and the iPhone's SwiftUI building blocks.

import { stageBackground } from "../logic/stage";
import type { ComponentChildren, JSX } from "preact";
import { createContext } from "preact";
import { useContext, useEffect, useRef, useState } from "preact/hooks";
import { ArrowLeft, Check, Ellipsis, Minus, Plus, Star } from "lucide-preact";
import { GENRE_FAMILIES } from "../logic/market";
import { GigPlan } from "../logic/gigs";
import { friendly } from "../data/backend";
import { Store, useStore } from "../data/store";

// MARK: Navigation: each tab keeps its own stack of screens, like the phones. Forms are pushed onto
// the same stack and close with nav.pop(). The browser's Back button pops the stack too.

type Render = () => JSX.Element;
interface Entry { id: number; render: Render }

let nextId = 1;
/** popstate events App should ignore (ones from popToRoot). */
export const navHistory = { skip: 0 };

export class Navigator {
  stack: Store<Entry[]>;
  constructor(root: Render) {
    this.stack = new Store<Entry[]>([{ id: 0, render: root }]);
  }
  push(render: Render) {
    this.stack.update((s) => [...s, { id: nextId++, render }]);
    history.pushState({ as: nextId }, "");
  }
  pop() {
    if (this.stack.get().length > 1) history.back();
  }
  /** Called when the browser goes back. */
  popOne(): boolean {
    const s = this.stack.get();
    if (s.length <= 1) return false;
    this.stack.set(s.slice(0, -1));
    return true;
  }
  popToRoot() {
    const s = this.stack.get();
    const n = s.length - 1;
    if (n <= 0) return;
    // history.go(-n) sends one popstate, which App ignores; the stack resets here.
    navHistory.skip += 1;
    this.stack.set([s[0]]);
    history.go(-n);
  }
  get depth() {
    return this.stack.get().length;
  }
}

export const NavContext = createContext<Navigator>(null as unknown as Navigator);
export const useNav = () => useContext(NavContext);

/** Every screen in the stack stays mounted (so going back finds it as it was); only the top one shows. */
export function NavHost({ nav, active = true }: { nav: Navigator; active?: boolean }) {
  const stack = useStore(nav.stack);
  return (
    <NavContext.Provider value={nav}>
      {stack.map((e, i) => (
        <div key={e.id} class="page" hidden={!active || i !== stack.length - 1}>
          <DepthContext.Provider value={i}>{e.render()}</DepthContext.Provider>
        </div>
      ))}
    </NavContext.Provider>
  );
}
const DepthContext = createContext(0);

// MARK: Screens

/** A screen with a top bar; a back arrow when it isn't a tab's first screen. */
/** `header` sits just under the bar, outside the scrolling part (the artists' Pay | Gigs switch). */
export function Screen(p: {
  title: string; back?: boolean; left?: ComponentChildren; actions?: ComponentChildren; bottom?: ComponentChildren;
  children?: ComponentChildren; wide?: boolean; onBack?: () => void; header?: ComponentChildren;
  /** A main tab's first screen: no title across the top (screen readers still get it), like the iPhone's
   *  tabRootTitle. The title shows again when the same screen is opened inside another tab. */
  tabRoot?: boolean;
  /** Home: the ARTIST SPHERE wordmark instead of a title. */
  logo?: boolean;
}) {
  const nav = useNav();
  const depth = useContext(DepthContext);
  const back = p.back ?? depth > 0;
  const hideTitle = p.tabRoot && depth === 0;
  return (
    <div class={"screen" + (p.wide ? " wide" : "")}>
      <header class="bar">
        <div class="bar-left">
          {p.left ?? (back && (
            <button class="icon-btn" aria-label="Back" onClick={() => (p.onBack ? p.onBack() : nav.pop())}><ArrowLeft size={22} /></button>
          ))}
        </div>
        {p.logo ? <h1 class="bar-title wordmark" aria-label={p.title}>ARTIST SPHERE</h1>
          : <h1 class={"bar-title" + (hideTitle ? " visually-hidden" : "")}>{p.title}</h1>}
        <div class="bar-right">{p.actions}</div>
      </header>
      {p.header && <div class="screen-header">{p.header}</div>}
      <div class="screen-body">{p.children}</div>
      {p.bottom && <div class="screen-bottom">{p.bottom}</div>}
    </div>
  );
}

/** Cancel on the left, a confirm button (or a spinner while busy) on the right, like iOS sheets. */
export function FormScreen(p: {
  title: string; confirm: string | null; busy?: boolean; confirmEnabled?: boolean; onCancel?: () => void;
  onConfirm?: () => void; children?: ComponentChildren;
}) {
  const nav = useNav();
  return (
    <Screen
      title={p.title}
      left={<button class="text-btn" disabled={p.busy} onClick={() => (p.onCancel ? p.onCancel() : nav.pop())}>Cancel</button>}
      actions={p.busy ? <Spinner /> : p.confirm && (
        <button class="text-btn strong" disabled={p.confirmEnabled === false} onClick={p.onConfirm}>{p.confirm}</button>
      )}
    >
      <form class="form" onSubmit={(e) => { e.preventDefault(); if (!p.busy && p.confirmEnabled !== false) p.onConfirm?.(); }}>
        {p.children}
        <button type="submit" hidden />
      </form>
    </Screen>
  );
}

export function Column({ children, gap }: { children?: ComponentChildren; gap?: number }) {
  return <div class="column" style={gap != null ? { gap: `${gap}px` } : undefined}>{children}</div>;
}

// MARK: Pieces

/** A round profile photo, or an initial when there isn't one. */
/** A round profile picture: their photo, or their stage-light art (logic/stage.ts) with an initial. */
export function Avatar({ url, name, size = 56, square }: { url: string; name: string; size?: number; square?: boolean }) {
  return (
    <span class={"avatar" + (square ? " square" : "")}
      style={{ width: `${size}px`, height: `${size}px`, fontSize: `${Math.round(size * 0.4)}px`, background: stageBackground(name) }}>
      {url ? <img src={url} alt="" loading="lazy" /> : (name.trim()[0] ?? "").toUpperCase()}
    </span>
  );
}

/** A rounded-square picture for list rows (venues, artists, labels). */
export const Thumb = ({ url, name, size = 58 }: { url: string; name: string; size?: number }) =>
  <Avatar url={url} name={name} size={size} square />;

export const SectionTitle = ({ children }: { children: ComponentChildren }) => <h2 class="section-title">{children}</h2>;

export const Footnote = ({ children, tone }: { children: ComponentChildren; tone?: "error" | "warn" | "good" }) =>
  <p class={"footnote" + (tone ? " " + tone : "")}>{children}</p>;

/** A rounded card holding rows, like an iOS form section. */
export const Card = ({ children, class: cls }: { children: ComponentChildren; class?: string }) =>
  <div class={"card" + (cls ? " " + cls : "")}>{children}</div>;

export function LabeledRow({ label, value, bold, onClick }: { label: ComponentChildren; value?: ComponentChildren; bold?: boolean; onClick?: () => void }) {
  const body = (
    <>
      <span class={"row-label" + (bold ? " bold" : "")}>{label}</span>
      <span class={"row-value" + (bold ? " bold" : "")}>{value}</span>
    </>
  );
  return onClick ? <button type="button" class="row tappable" onClick={onClick}>{body}<span class="chev">›</span></button> : <div class="row">{body}</div>;
}

export function Field(p: {
  value: string; onInput: (v: string) => void; label: string; multiline?: boolean; rows?: number; max?: number;
  type?: string; autoComplete?: string; placeholder?: string; autoFocus?: boolean;
}) {
  const common = {
    value: p.value, maxLength: p.max, placeholder: p.placeholder ?? " ", autoFocus: p.autoFocus,
    onInput: (e: Event) => p.onInput((e.currentTarget as HTMLInputElement).value),
  };
  return (
    <label class="field">
      {p.multiline ? <textarea rows={p.rows ?? 4} {...common} /> : <input type={(p.type ?? "text") as "text"} autoComplete={p.autoComplete} {...common} />}
      <span>{p.label}</span>
    </label>
  );
}

/** A number field that keeps what's typed as text, so "12." doesn't jump. */
export function NumberField({ value, onChange, label, prefix = "$", decimals = true }: {
  value: number; onChange: (v: number) => void; label: string; prefix?: string | null; decimals?: boolean;
}) {
  const shown = (v: number) => (v === 0 ? "" : String(v));
  const [text, setText] = useState(shown(value));
  useEffect(() => {
    if ((Number(text) || 0) !== value) setText(shown(value));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [value]);
  return (
    <label class="field">
      <div class="field-row">
        {prefix && <em>{prefix}</em>}
        <input
          inputMode={decimals ? "decimal" : "numeric"} value={text} placeholder=" "
          onInput={(e) => {
            const raw = e.currentTarget.value;
            let clean = raw.replace(decimals ? /[^0-9.]/g : /[^0-9]/g, "");
            const dot = clean.indexOf(".");
            if (dot >= 0) clean = clean.slice(0, dot + 1) + clean.slice(dot + 1).replace(/\./g, "");
            setText(clean);
            if (clean !== raw) e.currentTarget.value = clean;
            onChange(Number(clean) || 0);
          }}
        />
      </div>
      <span>{label}</span>
    </label>
  );
}

export const IntField = (p: { value: number; onChange: (v: number) => void; label: string }) =>
  <NumberField value={p.value} onChange={(v) => p.onChange(Math.floor(v))} label={p.label} prefix={null} decimals={false} />;

/** "Set length 1 h 30 min" with − and +, like an iOS Stepper. */
export function Stepper({ label, value, onMinus, onPlus, minusEnabled = true, plusEnabled = true }: {
  label: string; value: string; onMinus: () => void; onPlus: () => void; minusEnabled?: boolean; plusEnabled?: boolean;
}) {
  return (
    <div class="row">
      <span class="row-label">{label}</span>
      <span class="row-value">{value}</span>
      <span class="stepper">
        <button type="button" aria-label="Less" disabled={!minusEnabled} onClick={onMinus}><Minus size={16} /></button>
        <button type="button" aria-label="More" disabled={!plusEnabled} onClick={onPlus}><Plus size={16} /></button>
      </span>
    </div>
  );
}

export const MinutesStepper = ({ label, minutes, max = 720, onChange }: { label: string; minutes: number; max?: number; onChange: (m: number) => void }) => (
  <Stepper label={label} value={minutes === 0 ? "Not set" : GigPlan.setLength(minutes)}
    onMinus={() => onChange(Math.max(0, minutes - 15))} onPlus={() => onChange(Math.min(max, minutes + 15))}
    minusEnabled={minutes > 0} plusEnabled={minutes < max} />
);

export function Toggle({ label, checked, onChange, disabled }: { label: string; checked: boolean; onChange: (v: boolean) => void; disabled?: boolean }) {
  return (
    <label class="row toggle">
      <span class="row-label">{label}</span>
      <input type="checkbox" role="switch" checked={checked} disabled={disabled} onChange={(e) => onChange(e.currentTarget.checked)} />
    </label>
  );
}

/** A dropdown, like an iOS Picker. */
export function Picker<T>({ label, options, selected, text, onSelect }: {
  label: string; options: T[]; selected: T; text: (t: T) => string; onSelect: (t: T) => void;
}) {
  const i = Math.max(0, options.findIndex((o) => o === selected));
  return (
    <label class="field select">
      <select value={String(i)} onChange={(e) => onSelect(options[Number(e.currentTarget.value)])}>
        {options.map((o, j) => <option value={String(j)}>{text(o)}</option>)}
      </select>
      <span>{label}</span>
    </label>
  );
}

export function Segmented<T>({ options, selected, text, onSelect }: { options: T[]; selected: T; text: (t: T) => string; onSelect: (t: T) => void }) {
  return (
    <div class="segmented" role="tablist">
      {options.map((o) => (
        <button type="button" role="tab" aria-selected={o === selected} class={o === selected ? "on" : ""} onClick={() => onSelect(o)}>{text(o)}</button>
      ))}
    </div>
  );
}

/** Genres as small capsules. */
export const GenreTags = ({ genres }: { genres: string[] }) =>
  <div class="chips">{genres.map((g) => <span class="chip">{g}</span>)}</div>;

/** Up to eight genres. */
export function GenrePicker({ genres, onChange }: { genres: string[]; onChange: (g: string[]) => void }) {
  const nav = useNav();
  return (
    <LabeledRow label="Genres" value={genres.length ? genres.join(", ") : "None"} onClick={() => nav.push(() => <GenreScreen start={genres} onChange={onChange} />)} />
  );
}

function GenreScreen({ start, onChange }: { start: string[]; onChange: (g: string[]) => void }) {
  const [picked, setPicked] = useState(start);
  return (
    <Screen title="Genres (up to 8)">
      {GENRE_FAMILIES.map((f) => (
        <>
          <SectionTitle>{f.name}</SectionTitle>
          <div class="list">
            {f.genres.map((g) => (
              <button class="list-row" onClick={() => {
                const next = picked.includes(g) ? picked.filter((x) => x !== g) : picked.length < 8 ? [...picked, g] : picked;
                setPicked(next);
                onChange(next);
              }}>
                <span class="grow">{g}</span>
                {picked.includes(g) && <Check size={18} class="accent" />}
              </button>
            ))}
          </div>
        </>
      ))}
    </Screen>
  );
}

export function Stars({ value, size = 14 }: { value: number; size?: number }) {
  return (
    <span class="stars" role="img" aria-label={`${value} out of 5 stars`}>
      {[1, 2, 3, 4, 5].map((i) => <Star size={size} fill={i <= value ? "currentColor" : "none"} />)}
    </span>
  );
}

/** A centred message for empty lists, like iOS's ContentUnavailableView. */
/** A big picture card with the name over it (Discover's first result, an event's poster): their
 * photo, or their stage-light art, darkening toward the bottom so the words stay readable. */
export function FeatureCard({ title, subtitle, url, tag, tagColor, tall, onClick }: {
  title: string; subtitle?: string; url?: string; tag?: string; tagColor?: string; tall?: boolean; onClick?: () => void;
}) {
  const inner = (
    <>
      {url && <img src={url} alt="" loading="lazy" />}
      <span class="feature-text">
        {tag && <span class="feature-tag" style={tagColor ? { background: tagColor } : undefined}>{tag}</span>}
        <b>{title}</b>
        {subtitle && <small>{subtitle}</small>}
      </span>
    </>
  );
  const cls = "feature" + (tall ? " tall" : "");
  const style = { background: stageBackground(title) };
  return onClick ? <button class={cls} style={style} onClick={onClick}>{inner}</button> : <div class={cls} style={style}>{inner}</div>;
}

export function Empty({ title, icon, detail, children }: { title: string; icon?: ComponentChildren; detail?: string | null; children?: ComponentChildren }) {
  return (
    <div class="empty">
      {icon && <div class="empty-icon">{icon}</div>}
      <h3>{title}</h3>
      {detail && <p>{detail}</p>}
      {children}
    </div>
  );
}

export const Spinner = ({ small }: { small?: boolean }) => <span class={"spinner" + (small ? " small" : "")} role="progressbar" aria-label="Loading" />;
export const Loading = () => <div class="loading"><Spinner /></div>;

export function Progress({ value }: { value: number | null }) {
  return <div class={"progress" + (value == null ? " indeterminate" : "")}><div style={value != null ? { width: `${Math.round(value * 100)}%` } : undefined} /></div>;
}

export function Badge({ count }: { count: number }) {
  return count > 0 ? <span class="badge">{count > 99 ? "99+" : count}</span> : null;
}

export function Button(p: {
  children: ComponentChildren; onClick?: () => void; kind?: "primary" | "secondary" | "text" | "danger"; disabled?: boolean;
  busy?: boolean; icon?: ComponentChildren; small?: boolean; full?: boolean; type?: "button" | "submit";
}) {
  const kind = p.kind ?? "primary";
  return (
    <button type={p.type ?? "button"} class={`btn ${kind}${p.small ? " small" : ""}${p.full === false ? "" : kind === "text" ? "" : " full"}`}
      disabled={p.disabled || p.busy} onClick={p.onClick}>
      {p.busy ? <Spinner small /> : <>{p.icon}{p.children}</>}
    </button>
  );
}

export function LinkRow({ title, icon, url }: { title: string; icon: ComponentChildren; url: string | null }) {
  if (!url) return null;
  return <a class="link-row" href={url} target={url.startsWith("http") ? "_blank" : undefined} rel="noopener noreferrer">{icon}<span>{title}</span></a>;
}

/** A titled card on the About tab. */
export const AboutSection = ({ title, children }: { title: string; children: ComponentChildren }) => (
  <section class="about-section"><h3>{title}</h3><Card>{children}</Card></section>
);

/** A "⋯" button with a little menu. */
export function Menu({ items, label = "More", vertical }: {
  items: ({ label: string; danger?: boolean; icon?: ComponentChildren; onClick: () => void } | null | false)[]; label?: string; vertical?: boolean;
}) {
  const [open, setOpen] = useState(false);
  const box = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!open) return;
    const close = (e: MouseEvent) => { if (!box.current?.contains(e.target as Node)) setOpen(false); };
    const esc = (e: KeyboardEvent) => e.key === "Escape" && setOpen(false);
    document.addEventListener("mousedown", close);
    document.addEventListener("keydown", esc);
    return () => { document.removeEventListener("mousedown", close); document.removeEventListener("keydown", esc); };
  }, [open]);
  const shown = items.filter((x): x is Exclude<typeof x, null | false> => !!x);
  if (!shown.length) return null;
  return (
    <div class="menu-box" ref={box}>
      <button class="icon-btn" aria-label={label} aria-expanded={open} onClick={() => setOpen(!open)}>
        <Ellipsis size={20} style={vertical ? { transform: "rotate(90deg)" } : undefined} />
      </button>
      {open && (
        <div class="menu" role="menu">
          {shown.map((x) => (
            <button role="menuitem" class={x.danger ? "danger" : ""} onClick={() => { setOpen(false); x.onClick(); }}>{x.icon}{x.label}</button>
          ))}
        </div>
      )}
    </div>
  );
}

// MARK: Dialogs: alerts, confirmations and prompts, shown over everything.

type Dialog =
  | { kind: "notice"; title: string; message: string; done: () => void }
  | { kind: "confirm"; title: string; message: string | null; confirm: string; destructive: boolean; done: (ok: boolean) => void }
  | { kind: "prompt"; title: string; label: string; confirm: string; password: boolean; done: (v: string | null) => void };

const dialogs = new Store<Dialog[]>([]);
const removeDialog = (d: Dialog) => dialogs.update((l) => l.filter((x) => x !== d));

/** An OK alert for an error or a notice. */
export function notice(message: string, title = "Artist Sphere"): Promise<void> {
  return new Promise((ok) => {
    const d: Dialog = { kind: "notice", title, message, done: () => { removeDialog(d); ok(); } };
    dialogs.update((l) => [...l, d]);
  });
}

export function confirmDialog(title: string, message: string | null, confirm: string, destructive = true): Promise<boolean> {
  return new Promise((ok) => {
    const d: Dialog = { kind: "confirm", title, message, confirm, destructive, done: (v) => { removeDialog(d); ok(v); } };
    dialogs.update((l) => [...l, d]);
  });
}

/** Asks for a line of text (a report reason, a password). */
export function promptDialog(title: string, label: string, confirm: string, password = false): Promise<string | null> {
  return new Promise((ok) => {
    const d: Dialog = { kind: "prompt", title, label, confirm, password, done: (v) => { removeDialog(d); ok(v); } };
    dialogs.update((l) => [...l, d]);
  });
}

/** Shows an error in words for people. */
export const showError = (e: unknown, title = "Artist Sphere") => notice(friendly(e), title);

export function Dialogs() {
  const list = useStore(dialogs);
  const d = list[list.length - 1];
  const [text, setText] = useState("");
  useEffect(() => setText(""), [d]);
  if (!d) return null;
  const cancel = () => (d.kind === "notice" ? d.done() : d.kind === "confirm" ? d.done(false) : d.done(null));
  return (
    <div class="scrim" onClick={(e) => e.target === e.currentTarget && cancel()} onKeyDown={(e) => e.key === "Escape" && cancel()}>
      <div class="dialog" role="alertdialog" aria-modal="true" aria-labelledby="dlg-title">
        <h2 id="dlg-title">{d.title}</h2>
        {d.kind !== "prompt" && d.message && <p class="pre">{d.message}</p>}
        {d.kind === "prompt" && (
          <form onSubmit={(e) => { e.preventDefault(); d.done(text); }}>
            <Field value={text} onInput={setText} label={d.label} type={d.password ? "password" : "text"} autoFocus />
          </form>
        )}
        <div class="dialog-buttons">
          {d.kind === "notice" && <button class="text-btn strong" autoFocus onClick={() => d.done()}>OK</button>}
          {d.kind === "confirm" && (
            <>
              <button class="text-btn" onClick={() => d.done(false)}>Cancel</button>
              <button class={"text-btn strong" + (d.destructive ? " danger" : "")} autoFocus onClick={() => d.done(true)}>{d.confirm}</button>
            </>
          )}
          {d.kind === "prompt" && (
            <>
              <button class="text-btn" onClick={() => d.done(null)}>Cancel</button>
              <button class="text-btn strong" onClick={() => d.done(text)}>{d.confirm}</button>
            </>
          )}
        </div>
      </div>
    </div>
  );
}

/** Runs an async action with a busy flag; errors become a notice. */
export function useBusy(): [boolean, (f: () => Promise<unknown>, errorTitle?: string) => Promise<void>] {
  const [busy, setBusy] = useState(false);
  const run = async (f: () => Promise<unknown>, errorTitle?: string) => {
    setBusy(true);
    try {
      await f();
    } catch (e) {
      await showError(e, errorTitle);
    } finally {
      setBusy(false);
    }
  };
  return [busy, run];
}

// MARK: Dates

export const fmt = {
  dateTime: (d: Date) => d.toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" }),
  date: (d: Date) => d.toLocaleDateString(undefined, { dateStyle: "medium" }),
  fullDate: (d: Date) => d.toLocaleDateString(undefined, { dateStyle: "full" }),
  fullDateTime: (d: Date) => `${fmt.fullDate(d)}, ${fmt.time(d)}`,
  time: (d: Date) => d.toLocaleTimeString(undefined, { hour: "numeric", minute: "2-digit" }),
  monthDay: (d: Date) => d.toLocaleDateString(undefined, { month: "short", day: "numeric" }),
  /** "5 min ago", "yesterday", "Mar 3". */
  relative(d: Date, now = new Date()) {
    const s = Math.floor((now.getTime() - d.getTime()) / 1000);
    if (s < 60) return "now";
    if (s < 3600) return `${Math.floor(s / 60)} min ago`;
    if (s < 86400) return `${Math.floor(s / 3600)} h ago`;
    if (s < 2 * 86400) return "yesterday";
    if (s < 7 * 86400) return `${Math.floor(s / 86400)} days ago`;
    return fmt.date(d);
  },
};

const pad = (n: number) => String(n).padStart(2, "0");
const localInput = (d: Date, withTime: boolean) =>
  `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}` + (withTime ? `T${pad(d.getHours())}:${pad(d.getMinutes())}` : "");

/** A date and time picker row (the browser's own picker). */
export function DateTimeRow({ label, value, onChange, withTime = true, notBefore }: {
  label: string; value: Date; onChange: (d: Date) => void; withTime?: boolean; notBefore?: Date | null;
}) {
  return (
    <label class="field">
      <input
        type={withTime ? "datetime-local" : "date"} value={localInput(value, withTime)}
        min={notBefore ? localInput(notBefore, withTime) : undefined}
        onChange={(e) => {
          const v = e.currentTarget.value;
          if (!v) return;
          if (withTime) {
            const d = new Date(v);
            if (!Number.isNaN(d.getTime())) onChange(d);
          } else {
            const [y, m, day] = v.split("-").map(Number);
            const d = new Date(value);
            d.setFullYear(y, m - 1, day);
            onChange(d);
          }
        }}
      />
      <span>{label}</span>
    </label>
  );
}

// MARK: Opening and sharing

export function openURL(url: string) {
  if (url.startsWith("http")) window.open(url, "_blank", "noopener,noreferrer");
  else location.href = url;
}

/** The system share sheet where there is one (Windows, macOS, phones), otherwise copy to the clipboard. */
export async function share(text: string, title = "Artist Sphere") {
  if (navigator.share) {
    try {
      await navigator.share({ title, text });
      return;
    } catch (e) {
      if (e instanceof DOMException && e.name === "AbortError") return;
    }
  }
  try {
    await navigator.clipboard.writeText(text);
    await notice("Copied. Paste it anywhere to share.");
  } catch {
    await notice(text, "Copy this");
  }
}

/** Saves text as a file in Downloads. */
export function download(name: string, text: string, type: string) {
  const url = URL.createObjectURL(new Blob([text], { type }));
  const a = document.createElement("a");
  a.href = url;
  a.download = name;
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 5000);
}

/** Opens the file picker. */
export function pickFiles(accept: string, multiple: boolean): Promise<File[]> {
  return new Promise((ok) => {
    const input = document.createElement("input");
    input.type = "file";
    input.accept = accept;
    input.multiple = multiple;
    input.onchange = () => ok(Array.from(input.files ?? []));
    input.addEventListener("cancel", () => ok([]));
    input.click();
  });
}
