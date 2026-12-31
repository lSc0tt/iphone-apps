// Your music and several roles: the same cases as CoreTests/MarketTests.swift and the Android MusicRolesTest.
import { describe, expect, it } from "vitest";
import { type ArtistProfile, type Track, MAX_ROLES, Music, filterArtists, isPerformerArtist, newArtist, preparedArtist, rolesLabel, rolesOf, withRoles, ARTIST_KINDS } from "../src/logic/market";

const track = (x: Partial<Track>): Track => ({ id: "a", kind: "file", url: "", title: "", seconds: 0, ...x });

describe("music", () => {
  it("cleans up links", () => {
    expect(Music.normalizedLink(" soundcloud.com/dj/set ")).toBe("https://soundcloud.com/dj/set");
    expect(Music.normalizedLink("http://youtu.be/x")).toBe("https://youtu.be/x");
    expect(Music.normalizedLink("my track")).toBeNull();
    expect(Music.normalizedLink("nodot")).toBeNull();
    expect(Music.site("https://open.spotify.com/track/1")).toBe("Spotify");
    expect(Music.site("https://www.example.com/a")).toBe("example.com");
  });

  it("reads file types and titles", () => {
    const u = "https://firebasestorage.googleapis.com/v0/b/x/o/portfolio%2Fu%2Fabc.wav?alt=media&token=t";
    expect(Music.fileExtension(u)).toBe("wav");
    expect(Music.fileExtension("song.flac")).toBeNull();
    expect(Music.sourceLabel(track({ url: u }))).toBe("WAV");
    expect(Music.titleFromFileName("late_night_mix.mp3")).toBe("late night mix");
  });

  it("prepares tracks", () => {
    expect(Music.prepared([track({ url: "" })])).toBeNull();
    const many = Array.from({ length: 12 }, (_, i) => track({ id: `${i}`, kind: "link", url: `https://x/${i}`, title: "t".repeat(200), seconds: 5 }));
    const p = Music.prepared(many)!;
    expect(p.length).toBe(Music.MAX_TRACKS);
    expect(p[0].title.length).toBe(Music.TITLE_LENGTH);
    expect(p[0].seconds).toBe(0);
  });

  it("only removes uploaded files", () => {
    const file = track({ id: "f", url: "f.mp3" }), link = track({ id: "l", kind: "link", url: "https://x" });
    expect(Music.removed([file, link], [])).toEqual([file]);
    expect(Music.removed([file], [file])).toEqual([]);
  });
});

describe("roles", () => {
  it("lets artists have several roles", () => {
    let a: ArtistProfile = { ...newArtist(), kind: "producer" };
    expect(rolesOf(a)).toEqual(["producer"]);
    a = withRoles(a, ["producer", "dj", "producer"]);
    expect(rolesOf(a)).toEqual(["producer", "dj"]);
    expect(a.kind).toBe("producer");
    expect(rolesLabel(a)).toBe("Producer, DJ");
    expect(isPerformerArtist(withRoles(newArtist(), ["photographer"]))).toBe(false);
    expect(isPerformerArtist(withRoles(newArtist(), ["photographer", "dj"]))).toBe(true);
    a = { ...a, published: true };
    expect(filterArtists([a], { kind: "dj" }).length).toBe(1);
    expect(filterArtists([a], { kind: "band" }).length).toBe(0);
    const all = preparedArtist(withRoles(newArtist(), ARTIST_KINDS.map((k) => k[0])), "u");
    expect(rolesOf(all).length).toBe(MAX_ROLES);
    expect(rolesOf(all)[0]).toBe(all.kind);
  });
});
