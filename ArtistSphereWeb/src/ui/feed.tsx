// The feed (Home tab), one post with its comments, and writing a post. The web version of ui/Feed.kt.

import { useEffect, useState } from "preact/hooks";
import {
  ArrowUpRight, AudioLines, Bell, Camera, CircleArrowUp, CirclePlay, Disc3, Heart, ImagePlus, Link as LinkIcon, MapPin,
  Megaphone, MessageCircle, Music, Search, Share2, Users, X,
} from "lucide-preact";
import { Links, Portfolio, hasProfile } from "../logic/market";
import { money } from "../logic/payments";
import { GigPlan, nextShowTime } from "../logic/gigs";
import {
  type Comment, type FeedScope, type Post, type PostKind, type PostPlace, COMMENT_MAX, FEED_SCOPES, Feed, POST_MAX_MEDIA,
  POST_MAX_TEXT, allowedKinds, feedScopeLabel, isCurrent, isDated, isTagged, mapsURL, mediaItems, newPost,
  placeLabel, placeOfVenue, postKindLabel, postProblems, tagList,
} from "../logic/social";
import { friendly, quietly } from "../data/backend";
import { ConnectModel } from "../data/connect";
import { Market } from "../data/market";
import { Session, blockedStore } from "../data/session";
import { Social, SocialModel } from "../data/social";
import { useStore, useStores } from "../data/store";
import { type DraftMedia, isVideoFile, videoSeconds, videoStill, shrinkPhoto } from "../data/uploads";
import { pushAvailable, pushPermission, Push } from "../data/push";
import {
  Avatar, Badge, Button, DateTimeRow, Empty, FormScreen, Field, Footnote, GenrePicker, GenreTags, LabeledRow, Loading,
  Menu, MinutesStepper, NumberField, Progress, Screen, SectionTitle, Segmented, Spinner, confirmDialog, fmt, notice, pickFiles,
  promptDialog, share, showError, useBusy, useNav,
} from "./kit";
import { PlaceCard, PlaceLine, PlacePicker, PostMediaView, TagLine, TagPicker, placeFrom } from "./media";
import { ProfileScreen, PitchForm } from "./profiles";
import { BookingRequestForm, ActivityScreen, FindArtistsScreen } from "./bookings";
import { prefs } from "../data/backend";

// MARK: The feed (Home tab)

export function FeedScreen() {
  const nav = useNav();
  const role = Session.role;
  const me = useStore(SocialModel.me);
  const following = useStore(SocialModel.following);
  const blocked = useStore(blockedStore);
  useStores(ConnectModel.chats, ConnectModel.activity, ConnectModel.seen, pushAvailable, pushPermission);
  const [scope, setScope] = useState<FeedScope>("everyone");
  const [posts, setPosts] = useState<Post[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [pickedDefault, setPickedDefault] = useState(false);
  const [pushHidden, setPushHidden] = useState(prefs.get("pushAsked") === "1");

  async function load(s = scope) {
    setLoading(true);
    try {
      let list = Feed.visible(await Social.feed(s, role, [...following]), blocked);
      if (s === "gigs") list = Feed.gigsFirst(list, me?.city ?? "");
      setPosts(list);
      setError(null);
      void quietly(() => SocialModel.loadLikes(list));
    } catch (e) {
      setError(friendly(e));
    }
    setLoading(false);
  }

  useEffect(() => { void load(scope); }, [scope]);
  // Open on Following once there's someone followed; reload it when that changes.
  useEffect(() => {
    if (!pickedDefault && following.size > 0) {
      setPickedDefault(true);
      setScope("following");
    } else if (scope === "following") void load();
  }, [following]);

  // Fans read and like posts; they don't post or follow (no public profile), and gig openings are
  // for artists and venues, so they see everyone's posts.
  const fan = role === "fan";
  return (
    <Screen
      title="Artist Sphere"
      left={fan ? undefined : (
        <div class="bar-icons">
          <button class="icon-btn" aria-label="Activity" onClick={() => nav.push(() => <ActivityScreen />)}>
            <Bell size={22} /><Badge count={ConnectModel.newActivity(blocked)} />
          </button>
        </div>
      )}
      // Artists and fans have a Discover tab; venues find artists from here. Posting is on your own
      // profile; messages are their own tab.
      actions={role === "venue" ? (
        <button class="icon-btn" aria-label="Find artists" title="Find artists"
          onClick={() => nav.push(() => <FindArtistsScreen />)}><Search size={22} /></button>
      ) : undefined}
    >
      {!fan && (
        <div class="pad">
          <Segmented options={FEED_SCOPES} selected={scope} text={(s) => feedScopeLabel(s, role)} onSelect={setScope} />
        </div>
      )}
      {pushAvailable.get() && pushPermission.get() === "default" && !pushHidden && (
        <div class="callout">
          <span class="grow">Get a notification when someone messages you, books you or pays you.</span>
          <Button kind="secondary" small full={false} onClick={() => void Push.enable().finally(() => { prefs.set("pushAsked", "1"); setPushHidden(true); })}>Turn on</Button>
          <button class="icon-btn" aria-label="Not now" onClick={() => { prefs.set("pushAsked", "1"); setPushHidden(true); }}><X size={16} /></button>
        </div>
      )}
      {!me && !loading && !fan && (
        <div class="callout">
          {role === "artist" ? "Set up your artist profile in the Profile tab to post, comment and follow."
            : role === "label" ? "Set up your label's page in the Profile tab to post, follow artists and book them."
            : "Set up your venue profile in the Profile tab to post gig openings and follow artists."}
        </div>
      )}
      {posts.length === 0 && (loading ? <Loading /> : scope === "following" ? (
        <Empty title="Nobody followed yet" icon={<Users size={40} />}
          detail={role === "artist" ? "Follow venues you'd like to play, labels you'd like to sign with and artists you rate. Their posts and gig openings show up here."
            : "Follow artists you like. Their new clips and open dates show up here."}>
          <Button kind="text" onClick={() => setScope("everyone")}>See everyone</Button>
        </Empty>
      ) : scope === "everyone" ? (
        <Empty title="No posts yet" icon={<MessageCircle size={40} />} detail={error ?? (fan ? "Artists and venues post their shows and clips here. Click the magnifying glass to find some." : "Be the first: click New post on your profile.")} />
      ) : (
        <Empty title={role === "artist" ? "No gig openings right now" : "No open dates right now"} icon={<Megaphone size={40} />}
          detail={error ?? (role === "artist" ? "Venues post here when they need an act. You can also pitch any venue from Discover."
            : role === "label" ? "Artists post the dates they're free. Click one to book them for your night."
            : "Artists post the dates they're free. Post a gig opening and artists can tell you they're interested.")} />
      ))}
      {loading && posts.length > 0 && <Progress value={null} />}
      {posts.map((p) => <PostCard key={p.id} post={p} onGone={() => setPosts((l) => l.filter((x) => x.id !== p.id))} />)}
      {posts.length > 0 && <div class="pad center"><Button kind="text" onClick={() => void load()}>Refresh</Button></div>}
    </Screen>
  );
}

// MARK: One post

export function PostCard({ post, detail, onGone = () => {} }: { post: Post; detail?: boolean; onGone?: () => void }) {
  const nav = useNav();
  const liked = useStore(SocialModel.liked).has(post.id);
  const [delta, setDelta] = useState(0);
  const [opening, setOpening] = useState(false);
  useEffect(() => setDelta(0), [post.likeCount]);
  const mine = post.authorId === Session.me;
  const profile = () => nav.push(() => <ProfileScreen uid={post.authorId} role={post.authorRole} />);
  const media = mediaItems(post);
  const link = Links.url(post.link);
  const act = !mine && isCurrent(post) &&
    ((post.kind === "opening" && Session.role === "artist") || (post.kind === "available" && (Session.role === "venue" || Session.role === "label")));

  async function like() {
    try {
      const now = await SocialModel.toggleLike(post);
      if (now !== liked) setDelta((d) => d + (now ? 1 : -1));
    } catch (e) {
      await notice(`Couldn't save the like: ${friendly(e)}`);
    }
  }

  async function answer() {
    setOpening(true);
    if (post.kind === "opening") {
      const v = await quietly(() => Market.venue(post.authorId));
      if (!v) await notice("This venue isn't on Artist Sphere anymore.");
      else nav.push(() => <PitchForm venue={v} opening={post} />);
    } else {
      const a = await quietly(() => Market.artist(post.authorId));
      if (!a) await notice("This artist's profile is hidden right now.");
      else nav.push(() => <BookingRequestForm artist={a} service={a.services[0] ?? null} date={post.gigDate} />);
    }
    setOpening(false);
  }

  return (
    <article class="post">
      <header class="post-head">
        <button class="plain" onClick={profile}><Avatar url={post.authorPhotoURL} name={post.authorName} size={40} /></button>
        <div class="grow">
          <button class="plain left" onClick={profile}>
            <b>{post.authorName}</b>
            <small class="muted block">{[post.authorRole === "artist" ? "Artist" : "Venue", post.authorCity || null, fmt.relative(post.createdAt)].filter(Boolean).join(" · ")}</small>
          </button>
          {post.place && <PlaceLine place={post.place} />}
        </div>
        <Menu items={mine ? [
          { label: "Delete post", danger: true, onClick: async () => {
            if (await confirmDialog("Delete this post?", null, "Delete post")) {
              try { await Social.delete(post); onGone(); } catch (e) { await showError(e); }
            }
          } },
        ] : [
          isTagged(post, Session.me) && { label: "Remove me from this post", onClick: async () => {
            try {
              await Social.untag(post.id, Session.me);
              await notice("You're no longer tagged in this post. It won't show on your profile.");
            } catch (e) { await notice(`Couldn't remove the tag: ${friendly(e)}`); }
          } },
          { label: "Report post", onClick: async () => {
            const reason = await promptDialog("Report this post", "What's wrong?", "Send report");
            if (reason == null) return;
            await quietly(() => Market.report(post.authorId, `post:${post.id}`, reason, Session.me));
            await notice("Thanks. The report is reviewed within 24 hours.");
          } },
          { label: `Block ${post.authorName}`, danger: true, onClick: async () => { await quietly(() => Session.block(post.authorId)); onGone(); } },
        ]} />
      </header>
      {isDated(post) && <GigBox post={post} />}
      {media.length > 0 && <PostMediaView items={media} />}
      {post.text && <p class="post-text">{post.text}</p>}
      {tagList(post).length > 0 && <TagLine tags={tagList(post)} />}
      {link && <LinkCard url={link} />}
      {detail && post.place && <PlaceCard place={post.place} />}
      <footer class="post-actions">
        <button class={"action" + (liked ? " liked" : "")} aria-label="Like" aria-pressed={liked} onClick={like}>
          <Heart size={20} fill={liked ? "currentColor" : "none"} /> {Math.max(0, post.likeCount + delta)}
        </button>
        <button class="action" aria-label="Comments" onClick={() => !detail && nav.push(() => <PostDetail post={post} onGone={onGone} />)}>
          <MessageCircle size={20} /> {post.commentCount}
        </button>
        <button class="action" aria-label="Share" onClick={() => void share(shareText(post))}><Share2 size={19} /></button>
        <span class="grow" />
        {act && (
          <Button small full={false} busy={opening} onClick={answer}>{post.kind === "opening" ? "I'm interested" : "Book"}</Button>
        )}
      </footer>
    </article>
  );
}

function GigBox({ post }: { post: Post }) {
  const details = [
    post.pay > 0 ? (post.kind === "opening" ? `Pays ${money(post.pay)}` : `Asks ${money(post.pay)}`) : "",
    post.setMinutes > 0 ? GigPlan.setLength(post.setMinutes) : "",
  ].filter(Boolean);
  return (
    <div class="gig-box">
      <span class="eyebrow">{postKindLabel[post.kind].toUpperCase()}</span>
      {post.gigDate && <b>{post.kind === "opening" ? fmt.fullDateTime(post.gigDate) : fmt.fullDate(post.gigDate)}</b>}
      {details.length > 0 && <span>{details.join(" · ")}</span>}
      {post.genres.length > 0 && <GenreTags genres={post.genres} />}
    </div>
  );
}

function shareText(p: Post): string {
  let s = `${p.authorName} on Artist Sphere`;
  if (p.gigDate) s += ` · ${postKindLabel[p.kind]}: ${fmt.date(p.gigDate)}`;
  if (p.place) s += `\n📍 ${placeLabel(p.place)}`;
  if (p.text) s += `\n\n${p.text}`;
  if (tagList(p).length) s += "\nWith " + tagList(p).map((t) => t.name).join(", ");
  if (p.link) s += `\n${p.link}`;
  if (p.place) s += `\n${mapsURL(p.place)}`;
  return s;
}

/** A clickable preview of a link: the site's icon and address. */
export function LinkCard({ url }: { url: string }) {
  let host = "";
  try { host = new URL(url).hostname.toLowerCase(); } catch { /* shown bare */ }
  const [name, icon] =
    host.includes("soundcloud") ? ["SoundCloud", <AudioLines />] :
    host.includes("youtube") || host.includes("youtu.be") ? ["YouTube", <CirclePlay />] :
    host.includes("spotify") ? ["Spotify", <Music />] :
    host.includes("instagram") ? ["Instagram", <Camera />] :
    host.includes("tiktok") ? ["TikTok", <CirclePlay />] :
    host.includes("mixcloud") ? ["Mixcloud", <AudioLines />] :
    host.includes("bandcamp") ? ["Bandcamp", <Disc3 />] :
    [host.replace(/^www\./, ""), <LinkIcon />];
  return (
    <a class="link-card" href={url} target="_blank" rel="noopener noreferrer">
      <span class="link-icon">{icon}</span>
      <span class="grow"><b>{name}</b><small class="muted block ellipsis">{url}</small></span>
      <ArrowUpRight size={16} />
    </a>
  );
}

// MARK: A post and its comments

export function PostDetail({ post, onGone = () => {} }: { post: Post; onGone?: () => void }) {
  const nav = useNav();
  const blocked = useStore(blockedStore);
  const [comments, setComments] = useState<Comment[]>([]);
  const [draft, setDraft] = useState("");
  const [busy, run] = useBusy();
  useEffect(() => Social.listenComments(post.id, setComments), [post.id]);
  const shown = comments.filter((c) => !blocked.has(c.from));
  const send = () => {
    const text = draft;
    void run(async () => { await Social.comment(text, post, Session.me, Session.role); setDraft(""); });
  };
  return (
    // Fans read comments; commenting needs a profile, so people know who's talking.
    <Screen title="Post" bottom={!hasProfile(Session.role) ? undefined :
      <form class="composer" onSubmit={(e) => { e.preventDefault(); if (draft.trim() && !busy) send(); }}>
        <textarea rows={1} placeholder="Add a comment" value={draft} maxLength={COMMENT_MAX}
          onInput={(e) => setDraft(e.currentTarget.value)}
          onKeyDown={(e) => { if (e.key === "Enter" && !e.shiftKey) { e.preventDefault(); if (draft.trim() && !busy) send(); } }} />
        <button class="icon-btn accent" aria-label="Send" disabled={!draft.trim() || busy}><CircleArrowUp size={30} /></button>
      </form>
    }>
      <PostCard post={post} detail onGone={() => { onGone(); nav.pop(); }} />
      {shown.length === 0 && <div class="pad"><Footnote>No comments yet.</Footnote></div>}
      {shown.map((c) => <CommentRow comment={c} canDelete={c.from === Session.me || post.authorId === Session.me}
        onDelete={() => void run(() => Social.deleteComment(c, post.id))} />)}
    </Screen>
  );
}

function CommentRow({ comment, canDelete, onDelete }: { comment: Comment; canDelete: boolean; onDelete: () => void }) {
  const nav = useNav();
  const profile = () => nav.push(() => <ProfileScreen uid={comment.from} role={comment.fromRole} />);
  return (
    <div class="comment">
      <button class="plain" onClick={profile}><Avatar url={comment.fromPhotoURL} name={comment.fromName} size={32} /></button>
      <div class="grow">
        <b>{comment.fromName}</b> <small class="muted">{fmt.relative(comment.at)}</small>
        <p class="pre">{comment.text}</p>
      </div>
      <Menu items={[
        canDelete && { label: "Delete comment", danger: true, onClick: onDelete },
        comment.from !== Session.me && { label: "Report comment", onClick: async () => {
          const reason = await promptDialog("Report this comment", "What's wrong?", "Send report");
          if (reason != null) {
            await quietly(() => Market.report(comment.from, `comment:${comment.id}`, reason, Session.me));
            await notice("Thanks. The report is reviewed within 24 hours.");
          }
        } },
        comment.from !== Session.me && { label: `Block ${comment.fromName}`, danger: true, onClick: () => void quietly(() => Session.block(comment.from)) },
      ]} />
    </div>
  );
}

/** Loads a post by ID, for links from the activity list. */
export function PostLoader({ id }: { id: string }) {
  const [post, setPost] = useState<Post | null>(null);
  const [loaded, setLoaded] = useState(false);
  useEffect(() => { void quietly(() => Social.post(id)).then((p) => { setPost(p ?? null); setLoaded(true); }); }, [id]);
  if (post) return <PostDetail post={post} />;
  return (
    <Screen title="Post">
      {loaded ? <Empty title="Post not available" icon={<MessageCircle size={40} />} detail="It may have been deleted." /> : <Loading />}
    </Screen>
  );
}

// MARK: Writing a post

export function ComposeScreen({ onPosted }: { onPosted: (p: Post) => void }) {
  const nav = useNav();
  const role = Session.role;
  const [draft, setDraft] = useState<Post>(newPost(role));
  const [date, setDate] = useState(nextShowTime());
  const [media, setMedia] = useState<DraftMedia[]>([]);
  const [loadingMedia, setLoadingMedia] = useState(false);
  const [suggested, setSuggested] = useState<PostPlace[]>([]);
  const [posting, setPosting] = useState(false);
  const [status, setStatus] = useState<string | null>(null);
  const [progress, setProgress] = useState<number | null>(null);
  const set = (p: Partial<Post>) => setDraft((d) => ({ ...d, ...p }));

  // A venue can put its own address on a post in one click.
  useEffect(() => {
    if (role === "venue") void quietly(() => Market.venue(Session.me)).then((v) => { const p = v && placeOfVenue(v); if (p) setSuggested([p]); });
  }, []);

  async function addMedia() {
    const files = await pickFiles("image/*,video/*", true);
    if (!files.length) return;
    setLoadingMedia(true);
    const problems: string[] = [];
    let list = media;
    for (const f of files) {
      if (list.length >= POST_MAX_MEDIA) break;
      try {
        if (isVideoFile(f)) {
          // Videos over a minute are turned away here, before anything uploads.
          const seconds = await videoSeconds(f);
          const problem = Portfolio.videoProblem(seconds);
          if (problem) { problems.push(problem); continue; }
          const still = await videoStill(f, 240);
          list = [...list, { id: crypto.randomUUID(), file: f, isVideo: true, thumb: still ? URL.createObjectURL(still) : "", seconds: Math.round(seconds) }];
        } else {
          const thumb = await shrinkPhoto(f, 240);
          list = [...list, { id: crypto.randomUUID(), file: f, isVideo: false, thumb: URL.createObjectURL(thumb), seconds: 0 }];
        }
        setMedia(list);
      } catch (e) {
        problems.push(friendly(e));
      }
    }
    setLoadingMedia(false);
    if (problems.length) await notice(problems.join("\n\n"), "Almost there");
  }

  const prompt: Record<PostKind, string> = {
    update: role === "artist" ? "New mix, a clip, how last night went..." : "What's on, what the room's like, who killed it last weekend...",
    opening: "What you're looking for: the night, the crowd, the sound.",
    available: "Where you'll be, what kind of set, anything a venue should know.",
  };
  const help: Record<PostKind, string> = {
    update: "Shows on your profile and in your followers' feeds.",
    opening: "Artists see this under Gig openings and can click I'm interested to send you a request.",
    available: "Venues see this under Open dates and can click Book to send you a request.",
  };

  async function post() {
    const p = { ...draft, authorRole: role, gigDate: isDated(draft) ? date : null };
    const problems = postProblems(p, media.length > 0);
    if (problems.length) { await notice(problems.join("\n"), "Almost there"); return; }
    setPosting(true);
    try {
      const posted = await Social.publish(p, media, Session.me, role, (line, f) => { setStatus(line); setProgress(f); });
      onPosted(posted);
      nav.pop();
    } catch (e) {
      await notice(friendly(e), "Almost there");
    }
    setPosting(false);
    setStatus(null);
    setProgress(null);
  }

  return (
    <FormScreen title="New post" confirm="Post" busy={posting} confirmEnabled={!loadingMedia} onConfirm={post}>
      {status && <><p>{status}</p><Progress value={progress} /></>}
      {/* Labels only post updates, so they get no choice to make. */}
      {allowedKinds(role).length > 1 && <Segmented options={allowedKinds(role)} selected={draft.kind} text={(k) => postKindLabel[k]} onSelect={(k) => set({ kind: k })} />}
      <Field value={draft.text} onInput={(v) => set({ text: v })} label={prompt[draft.kind]} multiline rows={4} max={POST_MAX_TEXT} />
      <Footnote>{help[draft.kind]}</Footnote>

      {media.length > 0 && (
        <div class="strip">
          {media.map((m) => (
            <span class="thumb draft" style={{ width: "84px", height: "84px" }}>
              {m.thumb && <img src={m.thumb} alt="" />}
              {m.isVideo && <span class="duration">▶ {Portfolio.durationLabel(m.seconds)}</span>}
              <button type="button" class="remove-x" aria-label={m.isVideo ? "Remove video" : "Remove photo"}
                onClick={() => setMedia((l) => l.filter((x) => x.id !== m.id))}><X size={14} /></button>
            </span>
          ))}
        </div>
      )}
      {loadingMedia ? <p><Spinner small /> Adding…</p> : media.length < POST_MAX_MEDIA && (
        <button type="button" class="text-btn icon" onClick={addMedia}><ImagePlus size={18} />{media.length ? "Add more" : "Add photos or videos"}</button>
      )}
      <Footnote>Up to {POST_MAX_MEDIA}. Swipe through them on the post. Videos can be up to {Portfolio.MAX_VIDEO_SECONDS} seconds and are shrunk to 720p.</Footnote>

      <LabeledRow label="Tag people" value={tagList(draft).map((t) => t.name).join(", ")} onClick={() => nav.push(() => (
        <TagPicker start={tagList(draft)} onChange={(t) => set({ tags: t.length ? t : null })}
          onVenue={(v) => { const p = placeOfVenue(v); if (p) setSuggested((s) => (s.some((x) => x.name === p.name) ? s : [...s, p])); }} />
      ))} />
      {draft.place ? (
        <div class="row">
          <MapPin size={18} class="accent" />
          <span class="grow"><span>{draft.place.name}</span>{draft.place.address && <small class="muted block">{draft.place.address}</small>}</span>
          <button type="button" class="icon-btn" aria-label="Remove location" onClick={() => set({ place: null })}><X size={16} /></button>
        </div>
      ) : (
        <div class="wrap">
          <button type="button" class="text-btn icon" onClick={() => nav.push(() => <PlacePicker prompt="Add a location" picked={(p) => set({ place: placeFrom(p) })} />)}>
            <MapPin size={18} />Add location
          </button>
          {suggested.map((p) => <button type="button" class="text-btn" onClick={() => set({ place: p })}>At {p.name}</button>)}
        </div>
      )}
      <Footnote>Tagged artists and venues are told, and the post shows on their profile under Tagged. You pick the location on the map; Artist Sphere never reads your location.</Footnote>

      {isDated(draft) && (
        <>
          <SectionTitle>{draft.kind === "opening" ? "The gig" : "The date"}</SectionTitle>
          {draft.kind === "opening" ? (
            <>
              <DateTimeRow label="Set starts" value={date} onChange={setDate} notBefore={new Date()} />
              <MinutesStepper label="Set length" minutes={draft.setMinutes} onChange={(m) => set({ setMinutes: m })} />
            </>
          ) : <DateTimeRow label="Free on" value={date} onChange={setDate} withTime={false} notBefore={new Date()} />}
          <NumberField value={draft.pay} onChange={(v) => set({ pay: v })} label={draft.kind === "opening" ? "Pays" : "Asking"} />
          <GenrePicker genres={draft.genres} onChange={(g) => set({ genres: g })} />
        </>
      )}
      <Field value={draft.link} onInput={(v) => set({ link: v })} label="Link to a mix, clip or event (optional)" type="url" />
    </FormScreen>
  );
}
