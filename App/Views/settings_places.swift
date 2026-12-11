import SwiftUI
import Charts
import MapKit
import ProductiumCore

// MARK: - Settings → Places

struct PlacesSettings: View {
    @Environment(AppModel.self) private var model
    @State private var renaming: UUID?
    @State private var newName = ""
    @State private var merging: Place?

    var body: some View {
        List {
            WhereSection()
            Section("School Commute") {
                Menu {
                    ForEach(model.state.placeBook.places.sorted { $0.visits > $1.visits }) { place in
                        Button(place.title) { model.setSchoolLocation(place) }
                    }
                    if model.state.placeBook.places.isEmpty { Text("Visit school first so it appears here.") }
                } label: {
                    LabeledContent("School", value: model.state.places.first { $0.id == "school" }?.name ?? "Not Set")
                }
                TimePicker(label: "Earliest Departure", time: leaveTime(\.from))
                TimePicker(label: "Latest Departure", time: leaveTime(\.to))
                if model.state.prefs.schoolLeaveWindow != nil {
                    Button("Use Planned Leave Time") { model.state.prefs.schoolLeaveWindow = nil; model.save() }
                }
            }
            Section {
                ForEach(model.state.placeBook.places.sorted { $0.visits > $1.visits }) { p in
                    Button { newName = p.name ?? ""; renaming = p.id } label: {
                        LabeledContent {
                            Image(systemName: "pencil").foregroundStyle(.tint)
                        } label: {
                            Text(p.title).foregroundStyle(.primary)
                            if let a = p.address, a != p.title { Text(a).foregroundStyle(.secondary) }
                            Text(source(p)).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions { Button("Merge") { merging = p }.tint(.orange) }
                    .contextMenu { Button("Merge Into…", systemImage: "arrow.triangle.merge") { merging = p } }
                }
            } header: { Text("Your Places") } footer: { Text("Tap a place to rename it. Swipe to merge two that are the same spot.") }
        }
        .listStyle(.insetGrouped)
        .alert("Rename Place", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if let id = renaming, !name.isEmpty { model.renamePlace(id, name) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .navigationTitle("Places")
        .confirmationDialog("Merge \(merging?.title ?? "") into…", isPresented: Binding(get: { merging != nil }, set: { if !$0 { merging = nil } }),
                            titleVisibility: .visible) {
            if let m = merging {
                ForEach(model.state.placeBook.places.filter { $0.id != m.id }.sorted { $0.visits > $1.visits }.prefix(8)) { p in
                    Button(p.title) { model.mergePlace(m.id, into: p.id); merging = nil }
                }
            }
        }
    }

    private func leaveTime(_ key: WritableKeyPath<SchoolLeaveWindow, TimeOfDay>) -> Binding<TimeOfDay> {
        Binding(get: { (model.state.prefs.schoolLeaveWindow ?? SchoolLeaveWindow())[keyPath: key] }, set: { time in
            var window = model.state.prefs.schoolLeaveWindow ?? SchoolLeaveWindow()
            window[keyPath: key] = time
            if window.from.minutesFromMidnight > window.to.minutesFromMidnight {
                if key == \.from { window.to = time } else { window.from = time }
            }
            model.state.prefs.schoolLeaveWindow = window
            model.save()
        })
    }

    private func source(_ p: Place) -> String {
        let visits = p.visits == 1 ? "1 visit" : "\(p.visits) visits"
        switch p.named {
        case .you: return "Named by you · \(visits)"
        case .entries: return "From what you did there · \(visits)"
        case .map: return "From the address · \(visits)"
        case nil: return visits
        }
    }
}

// MARK: - Where the time went, ranked, with a map

struct WhereSection: View {
    @Environment(AppModel.self) private var model
    @State private var period: MetricPeriod = .week

    var body: some View {
        let now = Date()
        let range = period.range(now: now, cal: model.cal)
        let rows = Where.rows(visits: model.state.trace.visits, book: model.state.placeBook, entries: model.state.entries,
                              range: range, now: now)
        let places = model.state.placeBook.places
        Section {
            Picker("Period", selection: $period) {
                Text("Day").tag(MetricPeriod.day)
                Text("Week").tag(MetricPeriod.week)
                Text("Month").tag(MetricPeriod.month)
            }
            .pickerStyle(.segmented)
            if !places.isEmpty {
                Map(initialPosition: .automatic, interactionModes: [.pan, .zoom]) {
                    ForEach(places) { p in
                        Marker(p.title, systemImage: "mappin", coordinate: CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude))
                            .tint(rows.contains { $0.id == p.id } ? .red : .gray)
                    }
                }
                .frame(height: 200)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            }
            if rows.isEmpty {
                Text("No time at a place yet in this period.").foregroundStyle(.secondary)
            }
            ForEach(Array(rows.prefix(12).enumerated()), id: \.element.id) { i, r in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("\(i + 1)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 20, alignment: .leading)
                        Text(r.name).lineLimit(1)
                        Spacer()
                        Text(minutesLabel(r.minutes, .long)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    if !r.top.isEmpty {
                        Text(r.top.map { "\(model.state.categories.node($0.0)?.name ?? $0.0) \(minutesLabel($0.1, .long))" }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary).padding(.leading, 20)
                    }
                }
            }
        } header: { Text("Where Your Time Went") } footer: {
            Text("Name a place here, or by telling the box where you are (“this is the library”).")
        }
    }
}
