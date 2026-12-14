import SwiftUI
import UniformTypeIdentifiers

struct IPTVView: View {
    @Environment(PlaylistLibrary.self) private var library
    var recentOnly = false
    var playerDestination: ((IPTVChannel, [IPTVChannel]) -> AnyView)?
    var recentChannels: [IPTVChannel] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !recentOnly {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 9) { importActions }
                        VStack(spacing: 9) { importActions }
                    }
                    .buttonStyle(CarStreamButton())
                }
                if let error = library.errorMessage {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(CarStreamTheme.danger)
                }
                if library.playlists.isEmpty {
                    CarStreamEmpty(title: "No playlists yet", icon: "rectangle.stack",
                                   message: "Import an M3U file or add an HTTPS playlist link.")
                } else if recentOnly {
                    playlistSection("Recent playlists", entries: library.recent)
                } else {
                    if playerDestination != nil {
                        NavigationLink("Favorite Channels") {
                            ChannelBrowser(title: "Favorite Channels", channels: library.favorites,
                                           playerDestination: playerDestination)
                        }
                        NavigationLink("Recently Watched") {
                            ChannelBrowser(title: "Recently Watched", channels: recentChannels,
                                           emptyTitle: "No recent channels", emptyMessage: "Play a channel to see it here.",
                                           preserveOrder: true, playerDestination: playerDestination)
                        }
                    }
                    playlistSection("Saved playlists", entries: library.playlists)
                    playlistSection("Recent playlists", entries: Array(library.recent.prefix(3)))
                }
            }
            .padding(CarStreamTheme.inset)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .carStreamPage(recentOnly ? "Recent Playlists" : "IPTV")
    }

    @ViewBuilder private var importActions: some View {
        NavigationLink {
            PlaylistImportView(fromFile: true)
        } label: {
            Label("Import Playlist", systemImage: "folder")
        }
        NavigationLink {
            PlaylistImportView(fromFile: false)
        } label: {
            Label("Add Playlist URL", systemImage: "link")
        }
    }

    private func playlistSection(_ title: String, entries: [SavedPlaylist]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            ForEach(entries) { entry in
                NavigationLink {
                    ChannelBrowser(title: entry.name, channels: entry.playlist.channels,
                                   skipped: entry.playlist.skippedEntries, playerDestination: playerDestination)
                        .onAppear { library.markOpened(entry.id) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "rectangle.stack.fill")
                            .font(.title3).foregroundStyle(CarStreamTheme.cyan)
                            .frame(width: 40, height: 40)
                            .background(CarStreamTheme.blue.opacity(0.16), in: RoundedRectangle(cornerRadius: 11))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.name).font(.headline)
                            Text("\(entry.playlist.channels.count) channels")
                                .font(.subheadline).foregroundStyle(CarStreamTheme.muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(CarStreamTheme.muted).accessibilityHidden(true)
                    }
                    .padding(12)
                    .modifier(GlassPanel())
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct PlaylistImportView: View {
    @Environment(PlaylistLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    let fromFile: Bool
    @State private var name = ""
    @State private var address = ""
    @State private var fileName: String?
    @State private var filePlaylist: IPTVPlaylist?
    @State private var showFiles = false
    @State private var loading = false
    @State private var importError: String?

    private static let fileTypes = ["m3u", "m3u8"].compactMap { UTType(filenameExtension: $0) } + [.plainText]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Playlist name").font(.headline)
                    TextField("My playlist", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .frame(minHeight: 44)
                        .accessibilityLabel("Playlist name")
                    if fromFile {
                        Button { showFiles = true } label: {
                            Label(fileName ?? "Choose M3U file", systemImage: "folder")
                                .frame(minHeight: 44)
                        }
                        .disabled(loading)
                    } else {
                        Text("HTTPS link").font(.headline)
                        SecureField("Playlist or HLS URL", text: $address)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                            .frame(minHeight: 44)
                            .accessibilityLabel("Playlist or HLS URL")
                    }
                }
                .padding(16)
                .modifier(GlassPanel())
                if let importError {
                    Label(importError, systemImage: "exclamationmark.circle").foregroundStyle(CarStreamTheme.danger)
                }
                if loading { ProgressView(fromFile ? "Reading playlist…" : "Downloading playlist…") }
                Button(action: submit) { Label("Import", systemImage: "arrow.down.to.line") }
                    .buttonStyle(CarStreamButton())
                    .disabled(loading || (fromFile ? filePlaylist == nil : address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
            .padding(CarStreamTheme.inset)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
        }
        .carStreamPage(fromFile ? "Import Playlist" : "Add Playlist URL")
        .fileImporter(isPresented: $showFiles, allowedContentTypes: Self.fileTypes) { result in
            guard case .success(let url) = result else {
                importError = PlaylistError.readFailed.errorDescription
                return
            }
            fileName = nil
            filePlaylist = nil
            run {
                let loaded = try await Task.detached(priority: .userInitiated) { try PlaylistLoader.local(url) }.value
                filePlaylist = loaded
                fileName = url.lastPathComponent
                if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
            }
        }
    }

    private func submit() {
        let chosenName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        run {
            let playlist: IPTVPlaylist
            if fromFile {
                guard let filePlaylist else { throw PlaylistError.readFailed }
                playlist = filePlaylist
            } else {
                playlist = try await PlaylistLoader.remote(address)
            }
            guard library.add(playlist, name: chosenName.isEmpty ? "Playlist \(library.playlists.count + 1)" : chosenName) else {
                importError = library.errorMessage
                return
            }
            address = ""
            dismiss()
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !loading else { return }
        loading = true
        importError = nil
        Task {
            defer { loading = false }
            do { try await work() } catch {
                importError = (error as? PlaylistError)?.errorDescription ?? "Couldn’t import the playlist."
            }
        }
    }
}

struct ChannelBrowser: View {
    @Environment(PlaylistLibrary.self) private var library
    let title: String
    let channels: [IPTVChannel]
    var skipped = 0
    var emptyTitle = "No favorite channels"
    var emptyMessage = "Tap the heart beside a channel to save it here."
    var preserveOrder = false
    var playerDestination: ((IPTVChannel, [IPTVChannel]) -> AnyView)?
    @State private var search = ""
    @State private var category: String?

    var body: some View {
        let list = IPTVPlaylist(channels: channels, skippedEntries: skipped)
        let available = list.categories(matching: "")
        let selected = preserveOrder
            ? [IPTVPlaylist.Category(name: "Recently watched", channels: channels.filter {
                search.isEmpty || $0.name.localizedStandardContains(search) || $0.category.localizedStandardContains(search)
            })]
            : list.categories(matching: search).filter { category == nil || $0.name == category }
        let queue = selected.flatMap(\.channels)

        List {
            if !preserveOrder, available.count > 1 {
                Picker("Category", selection: $category) {
                    Text("All Categories").tag(nil as String?)
                    ForEach(available) { group in
                        Text(group.name).tag(Optional(group.name))
                    }
                }
                .frame(minHeight: 44)
                .listRowBackground(CarStreamTheme.panel)
            }
            if let error = library.errorMessage {
                Label(error, systemImage: "exclamationmark.circle")
                    .foregroundStyle(CarStreamTheme.danger).listRowBackground(CarStreamTheme.panel)
            }
            if skipped > 0 {
                Text("Skipped \(skipped) invalid or incomplete entries.")
                    .font(.footnote).foregroundStyle(CarStreamTheme.muted)
                    .listRowBackground(Color.clear)
            }
            if queue.isEmpty {
                CarStreamEmpty(title: channels.isEmpty ? emptyTitle : "No matching channels", icon: "magnifyingglass",
                               message: channels.isEmpty ? emptyMessage : "Try another search or category.")
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            ForEach(selected) { group in
                Section {
                    ForEach(group.channels) { channel in
                        HStack(spacing: 8) {
                            NavigationLink {
                                if let playerDestination { playerDestination(channel, queue) }
                                else { YolStreamPlayerView(channel: channel, queue: queue) }
                            } label: {
                                HStack(spacing: 11) {
                                    ChannelLogo(channel: channel)
                                    Text(channel.name).font(.body.weight(.medium))
                                }
                                .frame(minHeight: 47)
                            }
                            Button {
                                library.toggleFavorite(channel)
                            } label: {
                                Image(systemName: library.isFavorite(channel) ? "heart.fill" : "heart")
                                    .foregroundStyle(CarStreamTheme.cyan)
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(library.isFavorite(channel) ? "Remove \(channel.name) from favorites" : "Add \(channel.name) to favorites")
                        }
                        .listRowBackground(CarStreamTheme.panel)
                    }
                } header: {
                    Text(group.name).foregroundStyle(CarStreamTheme.muted)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .carStreamPage(title)
        .searchable(text: $search, prompt: "Search channels")
    }
}

private struct ChannelLogo: View {
    let channel: IPTVChannel

    var body: some View {
        AsyncImage(url: channel.logoURL) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit().padding(4)
            } else {
                Image(systemName: "play.tv").foregroundStyle(CarStreamTheme.cyan)
            }
        }
        .frame(width: 38, height: 38)
        .background(CarStreamTheme.blue.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
        .clipShape(.rect(cornerRadius: 10))
        .accessibilityHidden(true)
    }
}
