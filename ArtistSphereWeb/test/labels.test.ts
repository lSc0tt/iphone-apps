// Record label accounts. The same cases as CoreTests/LabelTests.swift and the Android LabelTest.kt.

import { describe, expect, it } from "vitest";
import {
  type Booking, Demo, books, byLabel, filterLabels, hasProfile, labelProblems, newLabel, preparedLabel, profileCollection, roleOf, whereName,
} from "../src/logic/market";
import { PayRules } from "../src/logic/payments";
import { allowedKinds, makeReview } from "../src/logic/social";
import { agreementText, gigFromBooking } from "../src/logic/gigs";

const labelBooking = (): Booking => ({
  id: "b1", venueId: "L", artistId: "A", venueName: "Night Shift Records", artistName: "DJ Lo", venueAddress: "645 Florida Ave NW",
  venueLatitude: null, venueLongitude: null, venueContactName: "Sam", venuePhone: "555", venueEmail: "a@r.co", serviceName: "",
  date: new Date(Date.now() + 86400_000), loadIn: null, setMinutes: 0, offer: 400, status: "pending", lastBy: "L",
  createdAt: new Date(), updatedAt: new Date(), bookerRole: "label", placeName: "Flash",
});

describe("labels", () => {
  it("is its own account type that books artists", () => {
    expect(roleOf("label")).toBe("label");
    expect(profileCollection("label")).toBe("labels");
    expect(hasProfile("label")).toBe(true);
    expect(books("label")).toBe(true);
    expect(books("venue")).toBe(true);
    expect(books("artist")).toBe(false);
    expect(PayRules.canPay("label")).toBe(true);
    expect(PayRules.getsPaid("label")).toBe(false);
    expect(allowedKinds("label")).toEqual(["update"]);
  });

  it("checks and tidies the label page", () => {
    expect(labelProblems(newLabel())).toHaveLength(3);
    const l = { ...newLabel(), name: "Night Shift", city: "Washington", email: "demos@nightshift.co", roster: ["DJ Lo", " dj lo ", "", "Mara"] };
    expect(labelProblems(l)).toEqual([]);
    const p = preparedLabel(l, "L");
    expect(p.id).toBe("L");
    expect(p.roster).toEqual(["DJ Lo", "Mara"]);
  });

  it("writes a demo as a message", () => {
    expect(Demo.problems("not a link")).toHaveLength(1);
    expect(Demo.problems("soundcloud.com/lo/demo")).toEqual([]);
    expect(Demo.message("Night Drive", "soundcloud.com/lo/demo", "Thanks for listening"))
      .toBe("Demo: Night Drive\nhttps://soundcloud.com/lo/demo\n\nThanks for listening");
  });

  it("puts a label's booking in the tracker at the show's place", () => {
    const b = labelBooking();
    expect(byLabel(b)).toBe(true);
    expect(whereName(b)).toBe("Flash");
    expect(gigFromBooking(b).venueName).toBe("Flash (Night Shift Records)");
    expect(gigFromBooking(b).contactName).toBe("Sam");
    const text = agreementText(b, null, (v) => `$${v}`);
    expect(text).toContain("DJ Lo for Night Shift Records at Flash");
    expect(text).toContain("Where: Flash, 645 Florida Ave NW");
    expect(text).toContain("the label covers the service fee");
    expect(text).toContain("Label contact: Sam");
    expect(makeReview(b, "L", 5, "")?.reviewerRole).toBe("label");
  });

  it("leaves venue bookings as they were", () => {
    const b = { ...labelBooking(), bookerRole: null, placeName: null };
    expect(byLabel(b)).toBe(false);
    expect(whereName(b)).toBe("Night Shift Records");
    expect(gigFromBooking(b).venueName).toBe("Night Shift Records");
  });

  it("searches labels", () => {
    const a = { ...newLabel(), id: "a", name: "Night Shift", city: "Washington", genres: ["Techno"], roster: ["Mara"], acceptingDemos: false };
    const b = { ...newLabel(), id: "b", name: "Low Tide", city: "Baltimore", genres: ["House"] };
    expect(filterLabels([a, b], { text: "mara" }).map((l) => l.id)).toEqual(["a"]);
    expect(filterLabels([a, b], { demosOnly: true }).map((l) => l.id)).toEqual(["b"]);
    expect(filterLabels([b, a], { city: "Washington" })[0].id).toBe("a");
    expect(filterLabels([a, b], { blocked: new Set(["b"]) }).map((l) => l.id)).toEqual(["a"]);
  });
});
