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
            VStack(alignment: .leading, spacing: 18) {
                header

                if authenticatedPeers.isEmpty {
                    MonochromeCard {
                        EmptyStateView(
                            symbol: "lock.slash",
                            title: "No authenticated TLS session active",
                            message: "Start NexLink on your Android device and pair or start a TLS session first. Files stream encrypted over TLS 1.3 without ADB."
                        )
                    }
                } else {
                    sendCard
                }

                transfersSection
            }
            .padding(24)
        }
        .navigationTitle("Files")
        .onAppear { syncSelection() }
        .onChange(of: authenticatedPeers.map(\.id)) { _, _ in syncSelection() }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Encrypted File Transfer")
                    .font(.title3)
                    .fontWeight(.semibold)
                Text("Streams directly over TLS 1.3 with SHA-256 verification. Incoming files save to ~/Downloads/NexLink.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Folder") {
                try? FileManager.default.createDirectory(
                    at: manager.fileTransfer.downloadsDirectory,
                    withIntermediateDirectories: true
                )
                NSWorkspace.shared.open(manager.fileTransfer.downloadsDirectory)
            }
            .controlSize(.small)
        }
    }

    private var sendCard: some View {
        MonochromeCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Picker("Target Device", selection: $selectedPeerId) {
                        ForEach(authenticatedPeers, id: \.id) { peer in
                            Text(peer.name).tag(peer.id)
                        }
                    }
                    Spacer()
                    Button {
                        openFilePicker()
                    } label: {
                        Label("Choose Files…", systemImage: "plus")
                    }
                    .controlSize(.small)
                    .disabled(selectedPeerId.isEmpty)
                }

                VStack(spacing: 6) {
                    Image(systemName: "arrow.up.doc")
                        .font(.title2)
                        .foregroundStyle(isDropTargeted ? .primary : .secondary)
                    Text("Drop files here to send over TLS 1.3")
                        .font(.callout)
                        .foregroundStyle(.primary)
                    Text("64 KiB encrypted chunks · automatic SHA-256 check")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .background(
                    RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                        .fill(Color.primary.opacity(isDropTargeted ? 0.08 : 0.02))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                        .strokeBorder(
                            Color.primary.opacity(isDropTargeted ? 0.45 : MonochromeTheme.borderOpacity),
                            style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                        )
                )
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleDroppedProviders(providers)
                }
            }
        }
    }

    private var transfersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Transfers")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Text("\(manager.fileTransfer.transfers.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if manager.fileTransfer.transfers.contains(where: { !$0.state.isActive }) {
                    Button("Clear Finished") {
                        manager.fileTransfer.clearCompleted()
                    }
                    .controlSize(.small)
                }
            }

            if manager.fileTransfer.transfers.isEmpty {
                MonochromeCard {
                    Text("No transfers yet. Send a file from Mac or tap Send File on your Android phone.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(manager.fileTransfer.transfers) { item in
                    transferRow(item)
                }
            }
        }
    }

    private func transferRow(_ item: FileTransferItem) -> some View {
        MonochromeCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: item.direction.sfSymbol)
                        .foregroundStyle(.primary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.fileName)
                            .font(.body)
                            .fontWeight(.medium)
                            .lineLimit(1)
                        Text("\(item.direction.displayName) · \(item.peerDeviceName) · \(formattedBytes(item.sizeBytes))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(item.state.displayName)
                        .font(.caption)
                        .foregroundStyle(item.state == .completed ? .primary : .secondary)

                    if item.state.isActive {
                        Button("Cancel") {
                            manager.fileTransfer.cancel(transferId: item.id)
                        }
                        .controlSize(.small)
                    } else if item.direction == .incoming, item.state == .completed, let url = item.localURL {
                        Button("Reveal") {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                        .controlSize(.small)
                    }
                }

                if item.state.isActive {
                    ProgressView(value: item.progress)
                        .progressViewStyle(.linear)
                    HStack {
                        Text("\(formattedBytes(item.bytesTransferred)) / \(formattedBytes(item.sizeBytes))")
                        Spacer()
                        if item.bytesPerSecond > 0 {
                            Text("\(formattedBytes(Int64(item.bytesPerSecond)))/s")
                        }
                    }
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                } else if let sha = item.sha256Hex, item.state == .completed {
                    Text("SHA-256: \(sha.prefix(24))…")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
        }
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
