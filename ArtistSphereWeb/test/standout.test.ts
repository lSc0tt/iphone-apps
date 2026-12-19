// Track record, gig agreement, show day, published fee: the same cases as CoreTests/StandOutTests.swift
// and the Android StandOutTest.

import { describe, expect, it } from "vitest";
import { PayMath } from "../src/logic/payments";
import { trackRecord, shownTabs, type Review } from "../src/logic/social";
import { GigPlan, agreementText } from "../src/logic/gigs";
import type { Booking, Role } from "../src/logic/market";

const review = (bookingId: string, reviewer: string, reviewerRole: Role): Review => ({
  id: `${bookingId}_${reviewer}`, bookingId, reviewer, reviewerRole, reviewerName: reviewer, subject: "A", stars: 5, text: "", at: new Date(),
});
const at = (h: number, m = 0) => new Date(Date.UTC(2027, 0, 8, h, m));

describe("Stand-out features", () => {
  it("track record counts gigs and repeat venues", () => {
    const r = trackRecord([review("b1", "flash", "venue"), review("b2", "flash", "venue"), review("b3", "echo", "venue"), review("b4", "other", "artist")], "artist");
    expect([r.gigs, r.partners, r.repeatPartners]).toEqual([3, 2, 1]);
    expect(r.label).toBe("3 gigs on Artist Sphere · 1 venue rebooked");
    expect(trackRecord([review("b1", "lo", "artist")], "venue").label).toBe("1 gig on Artist Sphere");
    expect(trackRecord([], "artist").label).toBe("");
  });

  it("show day window", () => {
    const on = (now: Date, s: "CONFIRMED" | "HOLD" = "CONFIRMED") => GigPlan.isShowDay(at(21), at(19), 120, s, now);
    expect(on(at(12))).toBe(false);
    expect(on(at(13))).toBe(true);
    expect(on(at(23, 59))).toBe(true);
    expect(on(new Date(at(0).getTime() + (86400 + 3600) * 1000))).toBe(false);
    expect(on(at(20), "HOLD")).toBe(false);
  });

  it("countdown", () => {
    expect(GigPlan.countdown(at(21), at(19), 60, at(17, 40))).toBe("Load-in in 1 h 20 min");
    expect(GigPlan.countdown(at(21), at(19), 60, at(20, 15))).toBe("Set in 45 min");
    expect(GigPlan.countdown(at(21), at(19), 60, at(21, 30))).toBe("On stage now");
    expect(GigPlan.countdown(at(21), at(19), 60, at(22, 30))).toBe("Set's over");
  });

  it("directions", () => {
    expect(GigPlan.directionsURL("", 38.9, -77)).toBe("https://www.google.com/maps/dir/?api=1&travelmode=driving&destination=38.9%2C-77");
    expect(GigPlan.directionsURL("1 Main St", null, null)).not.toBeNull();
    expect(GigPlan.directionsURL("  ", null, null)).toBeNull();
  });

  it("agreement has the terms and what the venue provides", () => {
    const b: Booking = {
      id: "b", venueId: "V", artistId: "A", venueName: "Flash", artistName: "DJ Lo", venueAddress: "", venueLatitude: null, venueLongitude: null,
      venueContactName: "", venuePhone: "202-555-0100", venueEmail: "", serviceName: "", date: at(21), loadIn: at(20), setMinutes: 120,
      offer: 300, status: "accepted", lastBy: "V", createdAt: at(1), updatedAt: at(1),
    };
    const text = agreementText(b, { stage: "Corner riser", soundSystem: "Funktion-One", backline: "", capacity: 200 }, (v) => `$${v}`, "en-US", "UTC");
    expect(text.startsWith("GIG AGREEMENT\nDJ Lo at Flash")).toBe(true);
    expect(text).toContain("Load-in: 8:00 PM");
    expect(text).toContain("Set: 9:00 PM-11:00 PM (2 h)");
    expect(text).toContain("Pay: $300, paid by Flash through Artist Sphere. DJ Lo keeps the full amount");
    expect(text).toContain("Sound: Funktion-One");
    expect(text).toContain("Capacity: 200");
    expect(text).not.toContain("Backline");
    expect(text).toContain("Venue contact: 202-555-0100");
    expect(text).toContain("Status: Booked");
  });

  it("fee rule matches the numbers", () => {
    expect(PayMath.feeRule).toBe("Artists keep 100%. The venue pays a service fee on top: Artist Sphere's 2.9% (at most $75.00 a gig) "
      + "plus payment processing, which is 0.8% (at most $5.00) from a bank account or 2.9% + 30¢ by card.");
  });

  it("services live inside the Events tab", () => {
    expect(shownTabs(true).map(([t]) => t)).toEqual(["about", "posts", "events", "reviews", "tagged"]);
  });
});
