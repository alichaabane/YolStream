import MapKit
import SwiftUI

struct NavigationPhoneView: View {
    @ObservedObject var model: NavigationModel
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var searching = false
    @State private var showSteps = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if !model.isGuiding {
                HStack {
                    Image(systemName: "magnifyingglass")
                    TextField("Place or destination address", text: $query)
                        .autocorrectionDisabled().submitLabel(.search)
                        .focused($searchFocused).onSubmit { searchFocused = false }
                        .accessibilityIdentifier("navigation.search")
                    if searching { ProgressView() }
                    if !query.isEmpty { Button("Clear", systemImage: "xmark.circle.fill") { query = ""; results = [] }.labelStyle(.iconOnly) }
                }.padding().background(.regularMaterial)
            }
            ZStack(alignment: .topLeading) {
                NavigationMap(model: model)
                if model.isGuiding {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.phase == .rerouting ? "Recalculating route…" : model.instruction).font(.headline)
                            .accessibilityIdentifier("navigation.maneuver")
                        if let progress = model.progress {
                            Text("\(Int(progress.distanceToInstruction)) m to maneuver · \(Int(progress.remaining)) m remaining")
                                .font(.subheadline).accessibilityIdentifier("navigation.guidanceProgress")
                        }
                    }.padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)).padding()
                }
            }.frame(minHeight: 200)
            if !results.isEmpty && !model.isGuiding {
                List(Array(results.enumerated()), id: \.offset) { _, item in
                    Button {
                        searchFocused = false
                        model.preview(item); results = []; query = ""
                    } label: {
                        VStack(alignment: .leading) {
                            Text(item.name ?? "Destination")
                            Text(item.placemark.title ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("navigation.destination")
                }.frame(maxHeight: 220)
            }
            if let searchError = model.searchError { Text(searchError).font(.callout).padding(8) }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(model.phase.rawValue.capitalized, systemImage: "location.fill")
                    Spacer()
                    Toggle("Spoken directions", isOn: $model.voiceEnabled).labelsHidden()
                        .accessibilityLabel("Spoken directions")
                }
                if let destination = model.destination { Text(destination.name ?? "Destination").font(.headline) }
                if let route = model.route, !model.isGuiding {
                    Text("\(Int(route.distance)) m · about \(max(1, Int(route.expectedTravelTime / 60))) min")
                        .accessibilityIdentifier("navigation.routeSummary")
                }
                TimelineView(.periodic(from: .now, by: 2)) { _ in
                    Text(model.usableLocation == nil ? "Waiting for accurate GPS · \(model.locationStatus)" : model.locationStatus)
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let error = model.errorMessage {
                    Text(error).foregroundStyle(.orange)
                    if model.destination != nil { Button("Retry route") { model.retryRoute() } }
                }
                if let error = model.speechError { Text(error).font(.caption).foregroundStyle(.orange) }
                if model.usableLocation == nil {
                    Button("Enable location", systemImage: "location") { model.requestLocationPermission() }
                }
                HStack {
                    if model.phase == .preview {
                        Button("Start navigation", systemImage: "arrow.triangle.turn.up.right.diamond.fill") { model.start() }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("navigation.start")
                    }
                    if model.phase != .idle || model.destination != nil {
                        Button(model.phase == .arrived ? "Close trip" : "Stop", role: .destructive) { model.stop() }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("navigation.stop")
                    }
                    if model.plan != nil { Button("Directions") { showSteps = true }.buttonStyle(.bordered) }
                }
            }.padding().background(.regularMaterial)
        }
        .navigationTitle("YolStream Navigation").navigationBarTitleDisplayMode(.inline)
        .task(id: query) {
            let value = query
            if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { results = []; searching = false; return }
            searching = true
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            let found = await model.search(value)
            guard !Task.isCancelled, value == query else { return }
            results = found; searching = false
        }
        .sheet(isPresented: $showSteps) {
            NavigationStack {
                List(Array((model.plan?.instructions ?? []).enumerated()), id: \.offset) { _, step in
                    VStack(alignment: .leading) {
                        Text(step.text)
                        Text("\(Int(step.distanceFromStart)) m from route start").font(.caption).foregroundStyle(.secondary)
                    }
                }.navigationTitle("Route directions")
                    .toolbar { Button("Done") { showSteps = false } }
            }
        }
    }
}
