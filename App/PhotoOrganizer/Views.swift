import Photos
import PhotoOrganizerCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject var store: OrganizerStore

    var body: some View {
        switch store.authorization {
        case .authorized, .limited:
            TabView {
                DuplicatesView().tabItem { Label("Duplicates", systemImage: "square.on.square") }
                AlbumsView().tabItem { Label("Albums", systemImage: "rectangle.stack") }
            }
            .overlay(alignment: .top) { ScanBanner() }
            .alert("Something went wrong", isPresented: .constant(store.lastError != nil)) {
                Button("OK") { store.lastError = nil }
            } message: { Text(store.lastError ?? "") }
        case .notDetermined:
            ProgressView("Asking for access to Photos…")
        default:
            ContentUnavailableView("No access to Photos",
                                   systemImage: "photo.badge.exclamationmark",
                                   description: Text("Allow full access in Settings › Privacy › Photos to find duplicates and organise albums."))
        }
    }
}

struct ScanBanner: View {
    @EnvironmentObject var store: OrganizerStore
    var body: some View {
        if store.isScanning, store.progress.total > 0 {
            ProgressView(value: Double(store.progress.done), total: Double(store.progress.total)) {
                Text("Scanning \(store.progress.done) of \(store.progress.total)").font(.caption)
            }
            .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal)
        }
    }
}

// MARK: Duplicates

struct DuplicatesView: View {
    @EnvironmentObject var store: OrganizerStore
    /// Items the user marked for deletion; starts from the engine's proposals.
    @State private var selected: Set<String> = []
    @State private var seededGroups: Set<Int> = []

    private var decisions: [GroupDecision] { store.queue?.decisions ?? [] }

    var body: some View {
        NavigationStack {
            List {
                let review = decisions.filter(\.needsReview)
                if !review.isEmpty {
                    Section("Needs a look (\(review.count))") { ForEach(review, id: \.groupID) { GroupRow(decision: $0, selected: $selected) } }
                }
                let rest = decisions.filter { !$0.needsReview }
                Section("Duplicates and similar (\(rest.count))") {
                    ForEach(rest, id: \.groupID) { GroupRow(decision: $0, selected: $selected) }
                }
            }
            .navigationTitle("Duplicates")
            .toolbar {
                ToolbarItem(placement: .bottomBar) {
                    Button(role: .destructive) {
                        Task { await store.delete(Array(selected)); selected.removeAll() }
                    } label: { Text("Clean up \(selected.count) items") }
                    .disabled(selected.isEmpty)
                }
            }
            .onChange(of: store.queue?.decisions.map(\.groupID) ?? []) { _, _ in seedSelection() }
            .onAppear(perform: seedSelection)
        }
    }

    /// New groups start with the engine's proposals pre-selected; groups the user already touched are left alone.
    private func seedSelection() {
        for d in decisions where !seededGroups.contains(d.groupID) {
            selected.formUnion(d.proposeDelete)
            seededGroups.insert(d.groupID)
        }
        let live = Set(decisions.flatMap { $0.keep + $0.proposeDelete })
        selected.formIntersection(live)
    }
}

struct GroupRow: View {
    let decision: GroupDecision
    @Binding var selected: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(decision.keep.count + decision.proposeDelete.count) similar")
                if decision.flags.contains(.largeGroup) { Label("Large group", systemImage: "flag").foregroundStyle(.orange) }
                if decision.flags.contains(.closeCall) { Label("Close call", systemImage: "questionmark.circle").foregroundStyle(.orange) }
            }.font(.caption)
            ScrollView(.horizontal) {
                HStack {
                    ForEach(decision.keep + decision.proposeDelete, id: \.self) { id in
                        AssetThumb(id: id, marked: selected.contains(id))
                            .onTapGesture { if selected.contains(id) { selected.remove(id) } else { selected.insert(id) } }
                            .contextMenu {
                                Text(String(format: "Quality score %.2f", decision.scores[id] ?? 0))
                            }
                    }
                }
            }
        }
    }
}

struct AssetThumb: View {
    let id: String
    let marked: Bool
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { Color.gray.opacity(0.2) }
            }
            .frame(width: 96, height: 96).clipped().clipShape(RoundedRectangle(cornerRadius: 8))
            .opacity(marked ? 0.45 : 1)
            Image(systemName: marked ? "trash.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(marked ? .red : .green).padding(4)
        }
        .task(id: id) {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return }
            let o = PHImageRequestOptions()
            o.deliveryMode = .opportunistic
            o.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 192, height: 192),
                                                  contentMode: .aspectFill, options: o) { img, _ in image = img }
        }
    }
}

// MARK: Albums

struct AlbumsView: View {
    @EnvironmentObject var store: OrganizerStore
    @State private var renaming: NewAlbumSuggestion?
    @State private var title = ""

    var body: some View {
        NavigationStack {
            List {
                let filing = store.queue?.filingSuggestions ?? []
                if !filing.isEmpty {
                    Section("Add to your albums") {
                        Text("\(filing.count) new items look like they belong in existing albums.")
                        Button("Add them") { Task { await store.file(filing) } }
                    }
                }
                Section("Suggested albums") {
                    ForEach(store.albumSuggestions, id: \.key) { s in
                        HStack {
                            if let first = s.itemIDs.first { AssetThumb(id: first, marked: false).frame(width: 60, height: 60).scaleEffect(0.625) }
                            VStack(alignment: .leading) {
                                Text(s.title).font(.headline)
                                Text("\(s.itemIDs.count) items").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Create") { renaming = s; title = s.title }.buttonStyle(.borderedProminent)
                        }
                        .swipeActions { Button("Dismiss", role: .destructive) { store.dismiss(s) } }
                    }
                }
            }
            .navigationTitle("Albums")
            .alert("Name the album", isPresented: .constant(renaming != nil)) {
                TextField("Title", text: $title)
                Button("Create") { if let s = renaming { Task { await store.accept(s, title: title) } }; renaming = nil }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
        }
    }
}
