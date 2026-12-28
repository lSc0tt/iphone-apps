import MapKit
import SwiftUI
import UIKit

// Photos and videos, location and tagged people on posts.

/// A photo or video picked for a post, not uploaded yet. Videos are a temporary copy of the file.
struct DraftMedia: Identifiable {
    enum Source {
        case photo(Data)
        case video(URL)
    }

    let id = UUID()
    var source: Source
    var thumb: UIImage?
    var seconds: Int = 0

    var isVideo: Bool {
        if case .video = source { return true }
        return false
    }

    /// Deletes the temporary copy of a video (after posting, or when the draft is thrown away).
    func discard() {
        if case .video(let file) = source { try? FileManager.default.removeItem(at: file) }
    }
}

// MARK: Showing a post's photos and videos

/// One photo or video, or several to swipe through. Tapping opens them full screen, where videos play.
struct PostMediaView: View {
    let items: [PortfolioItem]
    var height: CGFloat = 320
    @State private var page = 0
    @State private var viewing = false

    var body: some View {
        Group {
            if items.count == 1 {
                tile(items[0])
            } else {
                TabView(selection: $page) {
                    ForEach(items.indices, id: \.self) { i in tile(items[i]).tag(i) }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .overlay(alignment: .topTrailing) {
                    Text("\(page + 1)/\(items.count)")
                        .font(.ui(.caption).bold().monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(8)
                }
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .fullScreenCover(isPresented: $viewing) {
            PortfolioViewer(items: items, index: min(page, items.count - 1))
        }
    }

    private func tile(_ item: PortfolioItem) -> some View {
        Button {
            viewing = true
        } label: {
            Color.brand.opacity(0.08)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .overlay {
                    AsyncImage(url: URL(string: item.previewURL)) { img in
                        img.resizable().scaledToFill()
                    } placeholder: {
                        ProgressView()
                    }
                }
                .clipped()
                .overlay {
                    if item.kind == .video {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 54))
                            .foregroundStyle(.white.opacity(0.92))
                            .shadow(radius: 6)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if item.kind == .video && item.seconds > 0 {
                        Text(Portfolio.durationLabel(item.seconds))
                            .font(.ui(.caption2).bold().monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.6), in: Capsule())
                            .padding(8)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.kind == .video ? "Video, \(Portfolio.durationLabel(item.seconds)). Double-tap to play." : "Photo")
    }
}

// MARK: Location

extension PostPlace {
    init(_ p: Place) {
        self.init(name: p.name, address: p.address, city: p.city, latitude: p.latitude, longitude: p.longitude)
    }

    init?(venue v: VenueProfile) {
        guard let lat = v.latitude, let lon = v.longitude else { return nil }
        self.init(name: v.name, address: v.address, city: v.city, latitude: lat, longitude: lon)
        if !isValid { return nil }
    }

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    /// Opens Apple Maps on the place (works without the Maps app's permission or any API key).
    var mapsURL: URL? {
        var c = URLComponents(string: "https://maps.apple.com/")
        c?.queryItems = [URLQueryItem(name: "ll", value: "\(latitude),\(longitude)"), URLQueryItem(name: "q", value: name)]
        return c?.url
    }
}

/// The location line under the poster's name. Tapping shows it on a map.
struct PlaceLine: View {
    let place: PostPlace
    var tappable = true
    @State private var showing = false

    var body: some View {
        let label = Label(place.label, systemImage: "mappin.and.ellipse")
            .font(.ui(.caption))
            .lineLimit(1)
        if tappable {
            Button { showing = true } label: { label.foregroundStyle(.primary) }
                .buttonStyle(.plain)
                .accessibilityHint("Shows the location on a map")
                .sheet(isPresented: $showing) { PlaceSheet(place: place) }
        } else {
            label.foregroundStyle(Color.textSecondary)
        }
    }
}

/// A small map of the post's location, on the post's own page.
struct PlaceMapCard: View {
    let place: PostPlace
    @State private var showing = false

    var body: some View {
        Button {
            showing = true
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Map(initialPosition: .region(MKCoordinateRegion(center: place.coordinate, latitudinalMeters: 1200, longitudinalMeters: 1200)),
                    interactionModes: []) {
                    Marker(place.name, coordinate: place.coordinate).tint(Color.brand)
                }
                .frame(height: 130)
                .allowsHitTesting(false)
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(place.name).font(.ui(.subheadline).bold()).foregroundStyle(.primary)
                        if !place.address.isEmpty {
                            Text(place.address).font(.ui(.caption)).foregroundStyle(Color.textSecondary).lineLimit(1)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                }
                .padding(10)
            }
            .background(Color.textSecondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showing) { PlaceSheet(place: place) }
    }
}

struct PlaceSheet: View {
    let place: PostPlace
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Map(initialPosition: .region(MKCoordinateRegion(center: place.coordinate, latitudinalMeters: 1500, longitudinalMeters: 1500))) {
                    Marker(place.name, coordinate: place.coordinate).tint(Color.brand)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(place.name).font(.ui(.title3).bold())
                    if !place.address.isEmpty { Text(place.address).foregroundStyle(Color.textSecondary) }
                    if let url = place.mapsURL {
                        Link(destination: url) {
                            Label("Open in Apple Maps", systemImage: "map").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.brand)
                        .foregroundStyle(Color.onBrand)
                        .padding(.top, 6)
                    }
                }
                .padding()
            }
            .navigationTitle("Location")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: Tagged people

/// "With DJ Lo, Flash": each name opens that profile.
struct TagLine: View {
    let tags: [PostTag]
    var linked = true

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Image(systemName: "person.crop.square").font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                ForEach(tags) { t in
                    if linked {
                        NavigationLink {
                            ProfileScreen(uid: t.uid, role: t.role)
                        } label: {
                            chip(t)
                        }
                        .buttonStyle(.plain)
                    } else {
                        chip(t)
                    }
                }
            }
        }
    }

    private func chip(_ t: PostTag) -> some View {
        HStack(spacing: 4) {
            Avatar(url: t.photoURL, name: t.name, size: 18)
            Text(t.name).font(.ui(.caption).bold()).lineLimit(1)
        }
        .padding(.leading, 3)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
        .background(Color.textSecondary.opacity(0.12), in: Capsule())
    }
}

/// Search artists and venues and pick who's in the post (up to `Post.maxTags`).
struct TagPicker: View {
    @Binding var tags: [PostTag]
    /// A venue was tagged: the composer offers its address as the location.
    var onVenue: (VenueProfile) -> Void = { _ in }
    @EnvironmentObject private var session: Session
    @State private var text = ""
    @State private var artists: [ArtistProfile] = []
    @State private var venues: [VenueProfile] = []
    @State private var labels: [LabelProfile] = []
    @State private var loading = true
    @State private var error: String?
    @State private var full = false

    var body: some View {
        let found = Tagging.candidates(artists: artists, venues: venues, labels: labels, text: text, me: session.uid ?? "", blocked: session.blocked)
            .filter { t in !tags.contains { $0.uid == t.uid } }
        List { Group {
            if !tags.isEmpty {
                Section("In this post") {
                    ForEach(tags) { row($0, on: true) }
                }
            }
            Section {
                ForEach(found) { row($0, on: false) }
            } header: {
                Text(text.isEmpty ? "Artists, venues and labels" : "Results")
            } footer: {
                Text("They're told they were tagged, and the post shows on their profile under Tagged. They can remove themselves.")
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .overlay {
            if loading && artists.isEmpty && venues.isEmpty {
                ProgressView()
            } else if found.isEmpty && tags.isEmpty {
                ContentUnavailableView(text.isEmpty ? "Nobody to tag yet" : "No one called \"\(text)\"", systemImage: "person.crop.square",
                                       description: Text(error ?? "Only artists, venues and labels on Artist Sphere can be tagged."))
            }
        }
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search artists, venues and labels")
        .navigationTitle(tags.isEmpty ? "Tag people" : "Tagged \(tags.count)")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .alert("That's the most", isPresented: $full) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("A post can tag up to \(Post.maxTags) people.")
        }
    }

    private func row(_ t: PostTag, on: Bool) -> some View {
        Button {
            if !Tagging.toggle(t, in: &tags) {
                full = true
            } else if !on, t.role == .venue, let v = venues.first(where: { $0.id == t.uid }) {
                onVenue(v)
            }
        } label: {
            HStack(spacing: 12) {
                Avatar(url: t.photoURL, name: t.name, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.name).font(.ui(.headline)).foregroundStyle(.primary)
                    Text(t.role.label).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                }
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "plus.circle")
                    .font(.ui(.title3))
                    .foregroundStyle(on ? Color.brand : Color.textSecondary)
            }
        }
        .accessibilityLabel("\(t.name), \(t.role.label)")
        .accessibilityValue(on ? "Tagged" : "Not tagged")
    }

    private func load() async {
        loading = true
        defer { loading = false }
        async let a = Market.artists(genre: nil)
        async let v = Social.venues()
        do {
            artists = try await a
            venues = try await v
            labels = (try? await Social.labels()) ?? []
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
