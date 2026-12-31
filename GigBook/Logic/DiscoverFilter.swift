import Foundation

// Discover's filter: narrows the venue and artist lists (and the venue map) by price, rating,
// genre, type and size, and sorts them. Plain Foundation so the tests run it on macOS.
// Copyright (c) 2026 Logan Travis Scott. All rights reserved.

struct DiscoverFilter: Equatable {
    enum Sort: String, CaseIterable {
        case recommended, rating, priceLow, priceHigh

        var label: String {
            switch self {
            case .recommended: return "Recommended"
            case .rating: return "Highest rated"
            case .priceLow: return "Price: low to high"
            case .priceHigh: return "Price: high to low"
            }
        }
    }

    /// Minimum average stars (0 = any). Profiles with no reviews yet are hidden when this is set.
    var minRating: Double = 0
    /// A group's broad genre ("House") matches every genre in the group.
    var genre: String?
    /// Artists: starting price at most this (0 = any). Artists who price on request still show.
    var maxPrice: Double = 0
    /// Venues: typical pay at least this (0 = any).
    var minPay: Double = 0
    /// Artists: the type of act or service needed (DJ, photographer, security...).
    var artistKind: ArtistKind?
    /// Artists: words that have to appear in one of their services ("wedding", "2 hours").
    var service: String = ""
    var venueKind: VenueKind?
    /// Venues: capacity at least this (0 = any).
    var minCapacity: Int = 0
    var sort: Sort = .recommended

    static let ratingChoices: [Double] = [0, 3, 4, 4.5]
    static let priceChoices: [Double] = [0, 100, 200, 300, 500, 750, 1000, 2000]
    static let payChoices: [Double] = [0, 100, 200, 300, 500, 1000]
    static let capacityChoices: [Int] = [0, 50, 100, 250, 500, 1000]

    /// How many filters are on, for the badge on the filter button. Sort doesn't count.
    func activeCount(artists: Bool) -> Int {
        var n = (minRating > 0 ? 1 : 0) + (genre != nil ? 1 : 0)
        if artists {
            n += (maxPrice > 0 ? 1 : 0) + (artistKind != nil ? 1 : 0) + (service.trimmed.isEmpty ? 0 : 1)
        } else {
            n += (minPay > 0 ? 1 : 0) + (venueKind != nil ? 1 : 0) + (minCapacity > 0 ? 1 : 0)
        }
        return n
    }

    var needsRatings: Bool { minRating > 0 || sort == .rating }

    private func genreMatches(_ genres: [String]) -> Bool {
        guard let genre else { return true }
        let wanted = Set(Genres.matching(genre))
        return genres.contains { wanted.contains($0) }
    }

    private func ratingOK(_ id: String, _ ratings: [String: RatingSummary]) -> Bool {
        guard minRating > 0 else { return true }
        guard let r = ratings[id], r.count > 0 else { return false }
        return r.average + 0.0001 >= minRating
    }

    /// `artists` already searched and ordered (ArtistSearch.filter); keeps that order for Recommended.
    func apply(artists: [ArtistProfile], ratings: [String: RatingSummary] = [:]) -> [ArtistProfile] {
        let words = service.searchKey.split(separator: " ").map(String.init)
        let kept = artists.filter { a in
            if let artistKind, !a.roles.contains(artistKind) { return false }
            if maxPrice > 0, a.minPrice > maxPrice { return false }
            if !genreMatches(a.genres) { return false }
            if !words.isEmpty {
                let services = a.services.map { "\($0.name) \($0.details)" }.joined(separator: " ").searchKey
                if !words.allSatisfy({ services.contains($0) }) { return false }
            }
            return ratingOK(a.id, ratings)
        }
        switch sort {
        case .recommended: return kept
        case .rating: return kept.sortedStable { rank($0.id, ratings) > rank($1.id, ratings) }
        // "Ask for price" (0) goes last either way.
        case .priceLow: return kept.sortedStable { ($0.minPrice == 0 ? .infinity : $0.minPrice) < ($1.minPrice == 0 ? .infinity : $1.minPrice) }
        case .priceHigh: return kept.sortedStable { $0.minPrice > $1.minPrice }
        }
    }

    func apply(venues: [VenueProfile], ratings: [String: RatingSummary] = [:]) -> [VenueProfile] {
        let kept = venues.filter { v in
            if let venueKind, v.kind != venueKind { return false }
            if minCapacity > 0, v.capacity < minCapacity { return false }
            if minPay > 0, (Self.pay(v.typicalPay) ?? 0) < minPay { return false }
            if !genreMatches(v.genres) { return false }
            return ratingOK(v.id, ratings)
        }
        switch sort {
        case .recommended: return kept
        case .rating: return kept.sortedStable { rank($0.id, ratings) > rank($1.id, ratings) }
        case .priceLow: return kept.sortedStable { (Self.pay($0.typicalPay) ?? .infinity) < (Self.pay($1.typicalPay) ?? .infinity) }
        case .priceHigh: return kept.sortedStable { (Self.pay($0.typicalPay) ?? 0) > (Self.pay($1.typicalPay) ?? 0) }
        }
    }

    /// Average stars, with unrated profiles last; ties go to the one with more reviews.
    private func rank(_ id: String, _ ratings: [String: RatingSummary]) -> Double {
        guard let r = ratings[id], r.count > 0 else { return -1 }
        return r.average + Double(min(r.count, 999)) / 1_000_000
    }

    /// The most a venue's free-text "typical pay" mentions, in dollars: "$200-400 + bar tab" -> 400,
    /// "$1.5k" -> 1500. Nil when it has no number.
    static func pay(_ text: String) -> Double? {
        let s = text.lowercased().replacingOccurrences(of: ",", with: "")
        var best: Double?
        var i = s.startIndex
        while i < s.endIndex {
            guard s[i].isNumber else { i = s.index(after: i); continue }
            var j = i
            while j < s.endIndex, s[j].isNumber || s[j] == "." { j = s.index(after: j) }
            var value = Double(s[i..<j]) ?? 0
            if j < s.endIndex, s[j] == "k" { value *= 1000 }
            best = max(best ?? 0, value)
            i = j
        }
        return best
    }
}

/// Average rating of every profile that has reviews, from a batch of reviews.
enum Ratings {
    static func bySubject(_ reviews: [Review]) -> [String: RatingSummary] {
        Dictionary(grouping: reviews, by: \.subject).mapValues { RatingSummary($0) }
    }
}

extension Array {
    /// Sorted, keeping the original order of equal elements.
    func sortedStable(by less: (Element, Element) -> Bool) -> [Element] {
        enumerated().sorted { a, b in
            if less(a.element, b.element) { return true }
            if less(b.element, a.element) { return false }
            return a.offset < b.offset
        }.map(\.element)
    }
}
