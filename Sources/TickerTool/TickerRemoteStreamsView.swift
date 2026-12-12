import AppKit
import MiniBoxCore
import SwiftUI

// MARK: - Closed Remote Streams (Active Defense)

/// List, connect, opt in per channel, share and remove the private HTTPS streams.
/// This is the only place where a remote stream is configured.
@MainActor
struct TickerRemoteStreamsSection: View {
    @Bindable var streamManager: TickerRemoteStreamManager

    @State private var showAddStreamSheet = false
    @State private var showProtocolSpec = false

    init(streamManager: TickerRemoteStreamManager = .shared) {
        self.streamManager = streamManager
    }

    var body: some View {
        privateStreamsSection
            .sheet(isPresented: $showAddStreamSheet) {
                AddRemoteStreamSheet(
                    streamManager: streamManager,
                    initialInvite: streamManager.pendingInvite
                ) {
                    streamManager.pendingInvite = nil
                    showAddStreamSheet = false
                }
            }
            .onAppear {
                if streamManager.pendingInvite != nil { showAddStreamSheet = true }
            }
            .onChange(of: streamManager.pendingInvite) { _, invite in
                if invite != nil { showAddStreamSheet = true }
            }
    }

    private var privateStreamsSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader(
                "Closed Remote Streams",
                count: streamManager.streams.isEmpty ? nil : streamManager.streams.count
            ) {
                Button {
                    withAnimation(MiniBoxTheme.hoverAnimation) {
                        showProtocolSpec.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: showProtocolSpec ? "chevron.up" : "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(showProtocolSpec ? "Hide Server API" : "Backend Endpoints")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(TickerTheme.accent)
                }
                .buttonStyle(.plain)
                MiniAppActionButton("Connect Server", symbolName: "lock.shield", variant: .primary, size: .compact) {
                    showAddStreamSheet = true
                }
            }

            if showProtocolSpec {
                backendIntegrationCard
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if streamManager.streams.isEmpty {
                MiniAppSurface(cornerRadius: MiniBoxTheme.radiusLG, padding: 16, elevated: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ZStack {
                            Circle().fill(MiniBoxTheme.subtleFill)
                            Image(systemName: "lock.rotation")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 30, height: 30)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("No private server connected yet")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("Use Connect Server for a private HTTPS stream. Read-only token storage · \(TickerSecretStorage.displayName).")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineSpacing(1.5)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                }
            } else {
                VStack(spacing: 10) {
                    ForEach(streamManager.streams) { stream in
                        remoteStreamCard(stream)
                    }
                }
            }
        }
    }

    private func remoteStreamCard(_ stream: TickerRemoteStream) -> some View {
        let state = streamManager.connectionState(for: stream.id)
        let received = streamManager.receivedCountByStream[stream.id] ?? 0
        let statusColor: Color = {
            switch state {
            case .connected: return MiniBoxTheme.signalGreen
            case .connecting, .reconnecting: return MiniBoxTheme.signalAmber
            case .authError, .configError: return TickerTheme.breaking
            case .disconnected: return .secondary
            }
        }()
        let channelIDs = Array(Set(stream.availableChannels.map(\.id)).union(stream.subscribedChannels)).sorted()

        return MiniAppSurface(cornerRadius: MiniBoxTheme.radiusLG, padding: 14, elevated: true) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    ZStack {
                        Circle().fill(statusColor.opacity(0.18)).frame(width: 14, height: 14)
                        Circle().fill(statusColor).frame(width: 7, height: 7)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(stream.name)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                            Text(state.label)
                                .font(.system(size: 9.5, weight: .semibold))
                                .tracking(0.4)
                                .foregroundStyle(statusColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(statusColor.opacity(0.13)))

                            if stream.baseURL.hasPrefix("https://") {
                                streamMetaChip("TLS", symbol: "lock.fill")
                            }
                            if streamManager.hasToken(for: stream.id) {
                                streamMetaChip(TickerSecretStorage.displayName, symbol: "key.fill")
                            }
                        }
                        HStack(spacing: 6) {
                            Text(stream.baseURL)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Text("\(received) events")
                                .font(.system(size: 10.5))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 2) {
                        StreamIconButton(symbol: "person.badge.plus", help: "Copy token-free team invite link") {
                            let uri = TickerRemoteStreamInvite.shareSetupURI(for: stream)
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(uri, forType: .string)
                            ToastHUD.shared.show(
                                title: "Team Invite Link Copied",
                                subtitle: "Safe to share in Slack — your personal token is excluded",
                                symbolName: "person.badge.plus",
                                accent: MiniBoxTheme.signalGreen
                            )
                        }
                        StreamIconButton(symbol: "arrow.clockwise", help: "Reconnect stream") {
                            streamManager.connect(streamID: stream.id)
                        }
                        StreamIconButton(symbol: "trash", help: "Disconnect & remove server", destructive: true) {
                            streamManager.removeStream(id: stream.id)
                        }
                    }
                }

                if let err = state.detailMessage {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                        Text(err)
                            .font(.system(size: 11))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(TickerTheme.breaking)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .fill(TickerTheme.breaking.opacity(0.08))
                    )
                }

                // Per-engineer opt-in channel toggles
                if !channelIDs.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("CHANNELS")
                            .font(.system(size: 9.5, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(.secondary)
                        TickerFlowLayout(spacing: 6, lineSpacing: 6) {
                            ForEach(channelIDs, id: \.self) { ch in
                                let optedIn = stream.subscribeAllChannels || stream.subscribedChannels.contains(ch)
                                Button {
                                    streamManager.setChannelOptIn(streamID: stream.id, channel: ch, optedIn: !optedIn)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: optedIn ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 10))
                                        Text("#\(ch)")
                                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    }
                                    .foregroundStyle(optedIn ? TickerTheme.accent : Color.secondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule().fill(optedIn ? TickerTheme.accent.opacity(0.12) : MiniBoxTheme.subtleFill)
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(
                                            optedIn ? TickerTheme.accent.opacity(0.28) : MiniBoxTheme.hairline,
                                            lineWidth: 0.75
                                        )
                                    )
                                    .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .help(optedIn ? "Opt out of #\(ch)" : "Opt into #\(ch)")
                            }
                        }
                    }
                }
            }
        }
    }

    private func streamMetaChip(_ title: String, symbol: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .semibold))
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(MiniBoxTheme.subtleFill))
    }

    private var backendIntegrationCard: some View {
        MiniAppSurface(cornerRadius: MiniBoxTheme.radiusLG, padding: 14, elevated: false) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Drop-In Backend Endpoints · MiniBox Secure Stream Protocol v1")
                    .font(.system(size: 12, weight: .semibold))
                Text("""
                GET  <base>/channels                  → { "channels": [{ "id": "waf-attacks", "name": "WAF Attacks" }] }
                GET  <base>/events?channels=a,b       → { "events": [ { text, channel, priority, status, dedupe_key, details, visual } ] }
                GET  <base>/stream?channels=a,b       → text/event-stream (event: item | dismiss | heartbeat, supports Last-Event-ID)
                Auth: Authorization: Bearer <read-only-subscriber-token> (HTTPS required · \(TickerSecretStorage.displayName))
                """)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.88))
                .lineSpacing(2)
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                        .fill(MiniBoxTheme.subtleFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                        .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.75)
                )
                Text("Full FastAPI & Node/Express reference snippets are in docs/SECURE_STREAM_PROTOCOL.md.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Building blocks

private struct StreamIconButton: View {
    let symbol: String
    let help: String
    var destructive = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(
                    isHovered
                        ? (destructive ? TickerTheme.breaking : Color.primary)
                        : Color.secondary
                )
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            isHovered
                                ? (destructive ? TickerTheme.breaking.opacity(0.12) : MiniBoxTheme.subtleHover)
                                : Color.clear
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) { isHovered = hovering }
        }
    }
}

private struct TickerFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxWidth), height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += lineHeight + lineSpacing
                x = bounds.minX
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

// MARK: - Connect Closed Defense Server Sheet

private struct AddRemoteStreamSheet: View {
    @Bindable var streamManager: TickerRemoteStreamManager
    var initialInvite: TickerRemoteStreamInvite? = nil
    let onDismiss: () -> Void

    @State private var name = "SOC Stream"
    @State private var baseURL = "https://"
    @State private var subscriberToken = ""
    @State private var allowInsecureLocalhost = false
    @State private var subscribeAllChannels = true
    @State private var discoveredChannels: [TickerRemoteChannelInfo] = []
    @State private var selectedChannels: Set<String> = []
    @State private var minPriority: TickerPriority = .normal
    @State private var isProbing = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    // Optional 1-click AWS Secrets Manager helper (uses local AWS CLI; nothing hardcoded)
    @State private var showAWSImport = false
    @State private var awsSecretID = ""
    @State private var awsRegion = "us-east-1"
    @State private var awsSubscriberName = NSUserName()
    @State private var isFetchingAWSToken = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(TickerTheme.accent)
                Text("Connect Closed Defense Stream")
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                Button("Cancel") { onDismiss() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }

            // 1-Click Quick-Connect Bar for easy team onboarding
            HStack(spacing: 8) {
                Button {
                    pasteInviteFromClipboard()
                } label: {
                    Label("Paste Invite / Link", systemImage: "doc.on.clipboard")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showAWSImport.toggle()
                    }
                } label: {
                    Label("Fetch from AWS Secret", systemImage: "key.icloud")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()
            }

            if showAWSImport {
                VStack(alignment: .leading, spacing: 8) {
                    Text("AWS SECRETS MANAGER (USES YOUR LOCAL AWS CLI SESSION)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)

                    TextField("Secret ID (e.g. prod/active-defense/minibox-feed-subscriber-tokens)", text: $awsSecretID)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))

                    HStack(spacing: 8) {
                        TextField("Region (us-east-1)", text: $awsRegion)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(width: 120)

                        TextField("Your subscriber name (e.g. tiago)", text: $awsSubscriberName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))

                        Button(isFetchingAWSToken ? "Fetching…" : "Fetch Token") {
                            Task { await fetchTokenFromAWS() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isFetchingAWSToken || awsSecretID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(MiniBoxTheme.subtleFill)
                )
            }

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("STREAM NAME")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    TextField("e.g. Company SOC Stream", text: $name)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("SERVER BASE URL (HTTPS REQUIRED)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    TextField("https://soc.internal.company.com/minibox-feed", text: $baseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("READ-ONLY SUBSCRIBER TOKEN (STORED IN MACOS KEYCHAIN)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        SecureField("Bearer token (read-only scope)", text: $subscriberToken)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                        Button("Paste") {
                            if let clip = NSPasteboard.general.string(forType: .string)?
                                .trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                                let clean = clip.hasPrefix("Bearer ")
                                    ? String(clip.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
                                    : clip
                                subscriberToken = clean
                            }
                        }
                        .controlSize(.small)
                    }
                }

                HStack {
                    Toggle("Allow HTTP for localhost dev (127.0.0.1 only)", isOn: $allowInsecureLocalhost)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))

                    Spacer()

                    Button(isProbing ? "Testing…" : "Test & Discover Channels") {
                        Task { await probeChannels() }
                    }
                    .disabled(isProbing || baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Picker("Minimum Severity", selection: $minPriority) {
                    ForEach(TickerPriority.allCases) { p in
                        Text(p.rawValue.capitalized).tag(p)
                    }
                }
                .pickerStyle(.segmented)

                if !discoveredChannels.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Subscribe to all channels", isOn: $subscribeAllChannels)
                            .font(.system(size: 11.5, weight: .medium))

                        if !subscribeAllChannels {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(discoveredChannels) { ch in
                                        Toggle(isOn: Binding(
                                            get: { selectedChannels.contains(ch.id) },
                                            set: { on in
                                                if on { selectedChannels.insert(ch.id) } else { selectedChannels.remove(ch.id) }
                                            }
                                        )) {
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text("#\(ch.id) — \(ch.name)")
                                                    .font(.system(size: 11.5, weight: .medium))
                                                if let desc = ch.description {
                                                    Text(desc)
                                                        .font(.system(size: 10))
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                        }
                                        .toggleStyle(.checkbox)
                                    }
                                }
                            }
                            .frame(maxHeight: 110)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(MiniBoxTheme.subtleFill))
                        }
                    }
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(MiniBoxTheme.signalGreen)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(TickerTheme.breaking)
                }
            }

            HStack {
                Spacer()
                Button("Connect & Subscribe") {
                    connectStream()
                }
                .buttonStyle(.borderedProminent)
                .disabled(baseURL.trimmingCharacters(in: .whitespacesAndNewlines).count < 9)
            }
        }
        .padding(18)
        .frame(width: 500)
        .onAppear {
            if let initialInvite {
                applyInvite(initialInvite)
            }
        }
    }

    private func applyInvite(_ invite: TickerRemoteStreamInvite) {
        if let n = invite.name, !n.isEmpty { name = n }
        if let u = invite.baseURL, !u.isEmpty { baseURL = u }
        if let t = invite.token, !t.isEmpty { subscriberToken = t }
        if let p = invite.minPriority { minPriority = p }
        if let chs = invite.channels, !chs.isEmpty {
            subscribeAllChannels = false
            selectedChannels = Set(chs)
        }
        if invite.allowInsecureLocalhost {
            allowInsecureLocalhost = true
        }
        if let sec = invite.awsSecretID, !sec.isEmpty {
            awsSecretID = sec
            showAWSImport = true
        }
        if let reg = invite.awsRegion, !reg.isEmpty {
            awsRegion = reg
        }
        if let sub = invite.subscriberName, !sub.isEmpty {
            awsSubscriberName = sub
        }
        statusMessage = "Invite loaded — review settings and click Connect & Subscribe."
        if baseURL.count > 10 && !subscriberToken.isEmpty {
            Task { await probeChannels() }
        }
    }

    private func pasteInviteFromClipboard() {
        errorMessage = nil
        guard let clip = NSPasteboard.general.string(forType: .string),
              let invite = TickerRemoteStreamInvite.parse(clip) else {
            errorMessage = "Clipboard does not contain a MiniBox invite link, JSON snippet, HTTPS URL, or Bearer token."
            return
        }
        applyInvite(invite)
    }

    private func fetchTokenFromAWS() async {
        isFetchingAWSToken = true
        errorMessage = nil
        statusMessage = nil
        defer { isFetchingAWSToken = false }

        do {
            let tok = try await TickerRemoteStreamInvite.fetchTokenFromAWSSecretsManager(
                secretID: awsSecretID,
                region: awsRegion,
                subscriberName: awsSubscriberName.isEmpty ? nil : awsSubscriberName
            )
            subscriberToken = tok
            statusMessage = "Fetched read-only token from AWS Secrets Manager. Storage on save · \(TickerSecretStorage.displayName)."
            if baseURL.count > 10 {
                await probeChannels()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func probeChannels() async {
        isProbing = true
        errorMessage = nil
        statusMessage = nil
        defer { isProbing = false }

        do {
            let channels = try await streamManager.discoverChannels(
                baseURL: baseURL,
                token: subscriberToken,
                allowInsecureLocalhost: allowInsecureLocalhost
            )
            discoveredChannels = channels
            selectedChannels = Set(channels.map(\.id))
            statusMessage = channels.isEmpty
                ? "Authenticated cleanly (no channels listed yet — will listen to all)."
                : "Connected! Discovered \(channels.count) opt-in channels."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func connectStream() {
        errorMessage = nil
        do {
            var created = try streamManager.addStream(
                name: name,
                baseURL: baseURL,
                subscriberToken: subscriberToken,
                subscribeAllChannels: subscribeAllChannels,
                subscribedChannels: Array(selectedChannels),
                minPriority: minPriority,
                allowInsecureLocalhost: allowInsecureLocalhost
            )
            if !discoveredChannels.isEmpty {
                created.availableChannels = discoveredChannels
                try? streamManager.updateStream(created)
            }
            onDismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
