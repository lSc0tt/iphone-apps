// Discover's filter: the same cases as CoreTests/DiscoverFilterTests.swift and the Android DiscoverFilterTest.
import { describe, expect, it } from "vitest";
import { applyToArtists, applyToVenues, activeCount, newFilter, payOf } from "../src/logic/discoverFilter";
import { newArtist, newService, newVenue, preparedArtist, type ArtistKind } from "../src/logic/market";

function artist(id: string, kind: ArtistKind, price: number, genres: string[], service = "Set") {
  return preparedArtist({ ...newArtist(), id, name: id, kind, city: "Chicago", genres, services: [{ ...newService(), name: service, price }] }, id);
}

describe("Discover filter", () => {
  it("artist filters", () => {
    const list = [artist("dj", "dj", 300, ["Tech house"]), artist("band", "band", 900, ["Rock"], "Wedding reception, 3 hours"), artist("photo", "photographer", 0, [])];
    expect(applyToArtists({ ...newFilter(), genre: "House" }, list).map((a) => a.id)).toEqual(["dj"]);
    expect(applyToArtists({ ...newFilter(), maxPrice: 500 }, list).map((a) => a.id)).toEqual(["dj", "photo"]);
    expect(applyToArtists({ ...newFilter(), service: "wedding" }, list).map((a) => a.id)).toEqual(["band"]);
    const f = { ...newFilter(), artistKind: "photographer" as const };
    expect(applyToArtists(f, list).map((a) => a.id)).toEqual(["photo"]);
    expect(activeCount(f, true)).toBe(1);
    expect(applyToArtists({ ...newFilter(), sort: "priceLow" }, list).map((a) => a.id)).toEqual(["dj", "band", "photo"]);
  });

  it("rating filter and sort", () => {
    const list = ["a", "b", "c"].map((id) => artist(id, "dj", 100, ["House"]));
    const ratings = { a: { count: 1, average: 3 }, b: { count: 2, average: 4.5 } };
    expect(applyToArtists({ ...newFilter(), minRating: 4 }, list, ratings).map((a) => a.id)).toEqual(["b"]);
    expect(applyToArtists({ ...newFilter(), sort: "rating" }, list, ratings).map((a) => a.id)).toEqual(["b", "a", "c"]);
  });

  it("venue filters", () => {
    const big = { ...newVenue(), id: "big", name: "Big", kind: "club" as const, city: "Chicago", capacity: 800, typicalPay: "$500-1.2k + drinks" };
    const small = { ...newVenue(), id: "small", name: "Small", kind: "bar" as const, city: "Chicago", capacity: 60, typicalPay: "Door split" };
    expect(applyToVenues({ ...newFilter(), minCapacity: 250 }, [big, small]).map((v) => v.id)).toEqual(["big"]);
    expect(applyToVenues({ ...newFilter(), minPay: 1000 }, [big, small]).map((v) => v.id)).toEqual(["big"]);
    expect(payOf("$200-400 + bar tab")).toBe(400);
    expect(payOf("Door split")).toBeNull();
  });
});
