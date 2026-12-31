// Discover's filter: narrows the venue and artist lists (and the venue map) by price, rating, genre,
// type and size, and sorts them. Same rules as the iPhone DiscoverFilter.swift and Android DiscoverFilter.kt.
// Copyright (c) 2026 Logan Travis Scott. All rights reserved.
import { type ArtistKind, type ArtistProfile, type VenueKind, type VenueProfile, genresMatching, rolesOf, searchKey } from "./market";

export type Sort = "recommended" | "rating" | "priceLow" | "priceHigh";
export const SORTS: Sort[] = ["recommended", "rating", "priceLow", "priceHigh"];
export const sortLabel = (s: Sort, artists: boolean): string =>
  s === "recommended" ? "Recommended" : s === "rating" ? "Highest rated"
    : s === "priceLow" ? (artists ? "Price: low to high" : "Pay: low to high")
      : artists ? "Price: high to low" : "Pay: high to low";

export interface Rating { count: number; average: number }

export interface DiscoverFilter {
  /** Minimum average stars (0 = any). Profiles with no reviews yet are hidden when this is set. */
  minRating: number;
  /** A group's broad genre ("House") matches every genre in the group. */
  genre: string | null;
  /** Artists: starting price at most this (0 = any). Artists who price on request still show. */
  maxPrice: number;
  /** Venues: typical pay at least this (0 = any). */
  minPay: number;
  /** Artists: the type of act or service needed (DJ, photographer, security...). */
  artistKind: ArtistKind | null;
  /** Artists: words that have to appear in one of their services ("wedding", "2 hours"). */
  service: string;
  venueKind: VenueKind | null;
  /** Venues: capacity at least this (0 = any). */
  minCapacity: number;
  sort: Sort;
}

export const newFilter = (): DiscoverFilter => ({
  minRating: 0, genre: null, maxPrice: 0, minPay: 0, artistKind: null, service: "", venueKind: null, minCapacity: 0, sort: "recommended",
});

export const RATING_CHOICES = [0, 3, 4, 4.5];
export const PRICE_CHOICES = [0, 100, 200, 300, 500, 750, 1000, 2000];
export const PAY_CHOICES = [0, 100, 200, 300, 500, 1000];
export const CAPACITY_CHOICES = [0, 50, 100, 250, 500, 1000];

/** How many filters are on, for the badge on the filter button. Sort doesn't count. */
export function activeCount(f: DiscoverFilter, artists: boolean): number {
  let n = (f.minRating > 0 ? 1 : 0) + (f.genre ? 1 : 0);
  if (artists) n += (f.maxPrice > 0 ? 1 : 0) + (f.artistKind ? 1 : 0) + (f.service.trim() ? 1 : 0);
  else n += (f.minPay > 0 ? 1 : 0) + (f.venueKind ? 1 : 0) + (f.minCapacity > 0 ? 1 : 0);
  return n;
}

export const needsRatings = (f: DiscoverFilter) => f.minRating > 0 || f.sort === "rating";

function genreMatches(f: DiscoverFilter, genres: string[]) {
  if (!f.genre) return true;
  const wanted = new Set(genresMatching(f.genre));
  return genres.some((g) => wanted.has(g));
}

function ratingOK(f: DiscoverFilter, id: string, ratings: Record<string, Rating>) {
  if (f.minRating <= 0) return true;
  const r = ratings[id];
  return !!r && r.count > 0 && r.average + 0.0001 >= f.minRating;
}

/** Average stars, with unrated profiles last; ties go to the one with more reviews. */
function rank(id: string, ratings: Record<string, Rating>) {
  const r = ratings[id];
  return r && r.count > 0 ? r.average + Math.min(r.count, 999) / 1_000_000 : -1;
}

// Array.prototype.sort is stable, so equal items keep their search order.
const sorted = <T>(list: T[], key: (x: T) => number, descending: boolean) =>
  [...list].sort((a, b) => (descending ? key(b) - key(a) : key(a) - key(b)));

/** `artists` already searched and ordered (filterArtists); keeps that order for Recommended. */
export function applyToArtists(f: DiscoverFilter, artists: ArtistProfile[], ratings: Record<string, Rating> = {}): ArtistProfile[] {
  const words = searchKey(f.service).split(" ").filter(Boolean);
  const kept = artists.filter((a) => {
    if (f.artistKind && !rolesOf(a).includes(f.artistKind)) return false;
    if (f.maxPrice > 0 && a.minPrice > f.maxPrice) return false;
    if (!genreMatches(f, a.genres)) return false;
    if (words.length) {
      const services = searchKey(a.services.map((s) => `${s.name} ${s.details}`).join(" "));
      if (!words.every((w) => services.includes(w))) return false;
    }
    return ratingOK(f, a.id, ratings);
  });
  switch (f.sort) {
    case "rating": return sorted(kept, (a) => rank(a.id, ratings), true);
    // "Ask for price" (0) goes last either way.
    case "priceLow": return sorted(kept, (a) => (a.minPrice === 0 ? Infinity : a.minPrice), false);
    case "priceHigh": return sorted(kept, (a) => a.minPrice, true);
    default: return kept;
  }
}

export function applyToVenues(f: DiscoverFilter, venues: VenueProfile[], ratings: Record<string, Rating> = {}): VenueProfile[] {
  const kept = venues.filter((v) => {
    if (f.venueKind && v.kind !== f.venueKind) return false;
    if (f.minCapacity > 0 && v.capacity < f.minCapacity) return false;
    if (f.minPay > 0 && (payOf(v.typicalPay) ?? 0) < f.minPay) return false;
    if (!genreMatches(f, v.genres)) return false;
    return ratingOK(f, v.id, ratings);
  });
  switch (f.sort) {
    case "rating": return sorted(kept, (v) => rank(v.id, ratings), true);
    case "priceLow": return sorted(kept, (v) => payOf(v.typicalPay) ?? Infinity, false);
    case "priceHigh": return sorted(kept, (v) => payOf(v.typicalPay) ?? 0, true);
    default: return kept;
  }
}

/** The most a venue's free-text "typical pay" mentions, in dollars: "$200-400 + bar tab" -> 400,
 * "$1.5k" -> 1500. Null when it has no number. */
export function payOf(text: string): number | null {
  let best: number | null = null;
  for (const m of text.toLowerCase().replace(/,/g, "").matchAll(/(\d[\d.]*)(k?)/g)) {
    const value = (parseFloat(m[1]) || 0) * (m[2] ? 1000 : 1);
    best = Math.max(best ?? 0, value);
  }
  return best;
}
