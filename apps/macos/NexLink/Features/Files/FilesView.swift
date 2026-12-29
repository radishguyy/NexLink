import AppKit
import SwiftUI
import UniformTypeIdentifiers
import NexLinkCore

public struct FilesView: View {
    @Bindable public var manager: ConnectionManager
    public let onConnectPhone: (() -> Void)?

    @State private var selectedPeerId: String = ""
    @State private var isDropTargeted = false

    public init(
        manager: ConnectionManager,
        onConnectPhone: (() -> Void)? = nil
    ) {
        self.manager = manager
        self.onConnectPhone = onConnectPhone
    }

    private var authenticatedPeers: [(id: String, name: String)] {
        manager.authenticatedDevices.compactMap { device in
            guard let id = device.companionDeviceId else { return nil }
            return (id, device.name)
        }
    }

    private var selectedPeerName: String {
        authenticatedPeers.first(where: { $0.id == selectedPeerId })?.name ?? "Android Phone"
    }

    public var body: some View {
        let hasActiveTransfer = manager.fileTransfer.transfers.contains(where: { $0.state.isActive })

        VStack(spacing: 0) {
            // Top utility bar
            HStack(spacing: 8) {
                if authenticatedPeers.count > 1 {
                    ForEach(authenticatedPeers, id: \.id) { peer in
                        HeroPillButton(peer.name, symbol: "iphone", isSelected: selectedPeerId == peer.id) {
                            selectedPeerId = peer.id
                        }
                    }
                }

                Spacer()

                if manager.fileTransfer.transfers.contains(where: { !$0.state.isActive }) {
                    HeroPillButton("Clear Recent", symbol: "xmark") {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            manager.fileTransfer.clearCompleted()
                        }
                    }
                }

                HeroPillButton("Downloads", symbol: "folder") {
                    try? FileManager.default.createDirectory(
                        at: manager.fileTransfer.downloadsDirectory,
                        withIntermediateDirectories: true
                    )
                    NSWorkspace.shared.open(manager.fileTransfer.downloadsDirectory)
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 16)

            Spacer(minLength: 14)

            HeroGlyphBadge(
                symbol: isDropTargeted ? "arrow.down.doc" : "arrow.up.doc",
                isConnected: !authenticatedPeers.isEmpty,
                isPulsing: hasActiveTransfer || isDropTargeted
            )
            .scaleEffect(isDropTargeted ? 1.05 : 1.0)
            .animation(.easeOut(duration: 0.16), value: isDropTargeted)
            .padding(.bottom, 16)

            Text(heroTitle)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(NotionPalette.ink)
                .padding(.bottom, 6)

            Text(heroSubtitle)
                .font(.callout)
                .foregroundStyle(NotionPalette.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 430)

            if !manager.fileTransfer.transfers.isEmpty {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(manager.fileTransfer.transfers) { item in
                            transferRow(item)
                        }
                    }
                }
                .frame(maxWidth: 480, maxHeight: 165)
                .padding(.top, 18)
            }

            Spacer(minLength: 16)

            if authenticatedPeers.isEmpty, let onConnectPhone {
                HeroActionButton(
                    title: "Connect",
                    isActiveStop: false,
                    isDisabled: false,
                    action: onConnectPhone
                )
                .padding(.bottom, 26)
            } else {
                HeroActionButton(
                    title: "Send",
                    isActiveStop: false,
                    isDisabled: authenticatedPeers.isEmpty || selectedPeerId.isEmpty
                ) {
                    openFilePicker()
                }
                .padding(.bottom, 26)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                NotionPalette.canvas
                if isDropTargeted && !authenticatedPeers.isEmpty {
                    RoundedRectangle(cornerRadius: MonochromeTheme.floatingRadius, style: .continuous)
                        .strokeBorder(NotionPalette.ink, style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                        .padding(14)
                }
            }
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
        .onAppear { syncSelection() }
        .onChange(of: authenticatedPeers.map(\.id)) { _, _ in syncSelection() }
    }

    private var heroTitle: String {
        if authenticatedPeers.isEmpty {
            return "Wireless File Transfer"
        }
        return isDropTargeted ? "Release to Send" : "Send to \(selectedPeerName)"
    }

    private var heroSubtitle: String {
        if authenticatedPeers.isEmpty {
            return "Pair and connect your phone from Home to send and receive files directly."
        }
        return "Drop files anywhere here, or click Send below. Incoming files save to ~/Downloads/NexLink."
    }

    private func transferRow(_ item: FileTransferItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: item.direction.sfSymbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(NotionPalette.ink)

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.fileName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(NotionPalette.ink)
                        .lineLimit(1)
                    Text("\(item.direction.displayName) · \(formattedBytes(item.sizeBytes)) · \(item.state.displayName)")
                        .font(.caption2)
                        .foregroundStyle(NotionPalette.muted)
                }

                Spacer()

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
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                .fill(NotionPalette.surface)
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
