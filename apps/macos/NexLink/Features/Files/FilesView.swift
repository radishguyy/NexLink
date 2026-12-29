import AppKit
import SwiftUI
import UniformTypeIdentifiers
import NexLinkCore

public struct FilesView: View {
    @Bindable public var manager: ConnectionManager
    @State private var selectedPeerId: String = ""
    @State private var isDropTargeted = false

    public init(manager: ConnectionManager) {
        self.manager = manager
    }

    private var authenticatedPeers: [(id: String, name: String)] {
        manager.authenticatedDevices.compactMap { device in
            guard let id = device.companionDeviceId else { return nil }
            return (id, device.name)
        }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Files")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(NotionPalette.ink)
                        Text("Send and receive files directly over Wi-Fi.")
                            .font(.callout)
                            .foregroundStyle(NotionPalette.muted)
                    }
                    Spacer()
                    Button {
                        try? FileManager.default.createDirectory(
                            at: manager.fileTransfer.downloadsDirectory,
                            withIntermediateDirectories: true
                        )
                        NSWorkspace.shared.open(manager.fileTransfer.downloadsDirectory)
                    } label: {
                        Label("Downloads", systemImage: "folder")
                    }
                    .buttonStyle(NotionButtonStyle(.ghost, compact: true))
                }

                if authenticatedPeers.isEmpty {
                    MonochromeCard {
                        EmptyStateView(
                            symbol: "arrow.up.arrow.down.doc",
                            title: "No active session",
                            message: "Pair and connect your Android phone from Home to transfer files."
                        )
                    }
                } else {
                    dropzoneCard
                }

                if !manager.fileTransfer.transfers.isEmpty {
                    transfersSection
                }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .background(NotionPalette.canvas)
        .onAppear { syncSelection() }
        .onChange(of: authenticatedPeers.map(\.id)) { _, _ in syncSelection() }
    }

    private var dropzoneCard: some View {
        VStack(spacing: 14) {
            if authenticatedPeers.count > 1 {
                Picker("To", selection: $selectedPeerId) {
                    ForEach(authenticatedPeers, id: \.id) { peer in
                        Text(peer.name).tag(peer.id)
                    }
                }
            }

            VStack(spacing: 12) {
                Image(systemName: "arrow.up.doc")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(isDropTargeted ? NotionPalette.ink : NotionPalette.muted)
                    .scaleEffect(isDropTargeted ? 1.08 : 1.0)

                Text(isDropTargeted ? "Release to send" : "Drop files here to send")
                    .font(.body.weight(.medium))
                    .foregroundStyle(NotionPalette.ink)

                Button("Choose Files") {
                    openFilePicker()
                }
                .buttonStyle(NotionButtonStyle(.primary, compact: true))
                .disabled(selectedPeerId.isEmpty)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
            .background(
                RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                    .fill(isDropTargeted ? NotionPalette.hover : NotionPalette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                    .strokeBorder(
                        isDropTargeted ? NotionPalette.ink : NotionPalette.border,
                        style: StrokeStyle(lineWidth: 1, dash: [6, 5])
                    )
            )
            .scaleEffect(isDropTargeted ? 1.006 : 1.0)
            .animation(.easeOut(duration: 0.15), value: isDropTargeted)
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDroppedProviders(providers)
            }
        }
    }

    private var transfersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Recent")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(NotionPalette.muted)
                Spacer()
                if manager.fileTransfer.transfers.contains(where: { !$0.state.isActive }) {
                    Button("Clear") {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            manager.fileTransfer.clearCompleted()
                        }
                    }
                    .buttonStyle(NotionButtonStyle(.ghost, compact: true))
                }
            }

            ForEach(manager.fileTransfer.transfers) { item in
                transferRow(item)
            }
        }
    }

    private func transferRow(_ item: FileTransferItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: item.direction.sfSymbol)
                    .foregroundStyle(NotionPalette.ink)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.fileName)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(NotionPalette.ink)
                        .lineLimit(1)
                    Text("\(item.direction.displayName) · \(formattedBytes(item.sizeBytes))")
                        .font(.caption)
                        .foregroundStyle(NotionPalette.muted)
                }

                Spacer()

                Text(item.state.displayName)
                    .font(.caption)
                    .foregroundStyle(item.state == .completed ? NotionPalette.ink : NotionPalette.muted)

                if item.state.isActive {
                    Button("Cancel") {
                        manager.fileTransfer.cancel(transferId: item.id)
                    }
                    .buttonStyle(NotionButtonStyle(.secondary, compact: true))
                } else if item.direction == .incoming, item.state == .completed, let url = item.localURL {
                    Button("Reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                    .buttonStyle(NotionButtonStyle(.secondary, compact: true))
                }
            }

            if item.state.isActive {
                ProgressView(value: item.progress)
                    .progressViewStyle(.linear)
                    .tint(NotionPalette.ink)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                .fill(NotionPalette.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                .strokeBorder(NotionPalette.border, lineWidth: 1)
        )
    }

    private func syncSelection() {
        if authenticatedPeers.contains(where: { $0.id == selectedPeerId }) {
            return
        }
        selectedPeerId = authenticatedPeers.first?.id ?? ""
    }

    private func openFilePicker() {
        guard !selectedPeerId.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Send"
        if panel.runModal() == .OK {
            for url in panel.urls {
                manager.fileTransfer.sendFile(at: url, toPeerId: selectedPeerId)
            }
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        guard !selectedPeerId.isEmpty else { return false }
        let peerId = selectedPeerId
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let direct = item as? URL {
                    url = direct
                } else {
                    url = nil
                }
                guard let fileURL = url else { return }
                Task { @MainActor in
                    manager.fileTransfer.sendFile(at: fileURL, toPeerId: peerId)
                }
            }
        }
        return accepted
    }

    private func formattedBytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}
