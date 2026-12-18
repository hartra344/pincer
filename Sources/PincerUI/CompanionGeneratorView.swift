import PincerKit
import SwiftUI

/// Settings → Avatars (and the agent's page) → Generate companion. Asks the agent's `image_generate`
/// for a 4×2 sheet, previews it animated exactly as it will sync, and on Use stores it in `users.prefs`.

/// The per-agent row under the character picker.
struct CompanionGenerateRow: View {
    let agent: AgentSummary
    let gateway: GatewayStore
    @State private var presenting = false

    var body: some View {
        HStack {
            Button(self.gateway.companion(for: self.agent.id) == nil ? L("Generate a companion…") : L("Generate a new companion…")) {
                self.presenting = true
            }
            .disabled(!self.gateway.state.isConnected)
            if self.gateway.companion(for: self.agent.id) != nil {
                Spacer()
                Button(L("Use built-in"), role: .destructive) { self.gateway.removeCompanion(for: self.agent.id) }
                    .accessibilityIdentifier("companion-remove-\(self.agent.id)")
            }
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("companion-generate-\(self.agent.id)")
        .sheet(isPresented: self.$presenting) {
            CompanionGeneratorView(agent: self.agent, gateway: self.gateway)
        }
    }
}

struct CompanionGeneratorView: View {
    let agent: AgentSummary
    let gateway: GatewayStore
    @State private var generator: CompanionGenerator
    @State private var description = ""
    @State private var task: Task<Void, Never>?
    @AppStorage(AvatarSettings.renderStyleKey) private var renderStyle = AvatarRenderStyle.pixel.rawValue
    @Environment(\.dismiss) private var dismiss

    init(agent: AgentSummary, gateway: GatewayStore) {
        self.agent = agent
        self.gateway = gateway
        self._generator = State(initialValue: CompanionGenerator(agentId: agent.id, gateway: gateway))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text("Generate a companion for \(self.agent.name)", bundle: .module).font(.headline)
            Text("Your agent draws it with its image generation tool, in a hidden chat. It can take a minute and uses your image provider. The companion is saved in your Gateway preferences and shows on all your devices.", bundle: .module)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField(L("Describe it, e.g. a sleepy teal octopus with a tiny scarf"), text: self.$description, axis: .vertical)
                .lineLimit(2...4)
                .disabled(self.generator.isBusy)
                .accessibilityIdentifier("companion-description")
            self.status
            if self.generator.phase == .ready, let digest = self.generator.previewDigest { self.preview(digest) }
            if let error = self.generator.saveError {
                Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Button(L("Cancel")) {
                    self.task?.cancel()
                    self.dismiss()
                }
                Spacer()
                Button(self.generator.encoded == nil ? L("Generate") : L("Regenerate")) { self.generate() }
                    .disabled(self.generator.isBusy || self.generator.isSaving)
                    .accessibilityIdentifier("companion-generate")
                Button(L("Use")) {
                    Task { if await self.generator.use() { self.dismiss() } }
                }
                .disabled(self.generator.phase != .ready || self.generator.isSaving)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("companion-use")
            }
        }
        .padding()
        .frame(minWidth: 420)
        .onDisappear { self.task?.cancel() }
    }

    @ViewBuilder private var status: some View {
        switch self.generator.phase {
        case .idle, .ready: EmptyView()
        case .sending: ProgressView(L("Asking \(self.agent.name)…")).controlSize(.small)
        case .waiting: ProgressView(L("Waiting for the image…")).controlSize(.small)
        case .slicing: ProgressView(L("Slicing the sheet…")).controlSize(.small)
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func preview(_ digest: String) -> some View {
        let style = AvatarStyle(creature: .blob).with(companionSheet: digest)
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(alignment: .bottom, spacing: Theme.Spacing.lg) {
                TimelineView(.periodic(from: .now, by: 1.6)) { context in
                    let states = AvatarState.gallery
                    let state = states[Int(context.date.timeIntervalSinceReferenceDate / 1.6) % states.count]
                    VStack {
                        AgentAvatarView(state: state, style: style, size: 64, seed: self.agent.id)
                        Text(state.accessibilityPhrase).font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(width: 120)
                }
                AgentAvatarView(state: .idle, style: style, size: 32, seed: self.agent.id)
                AgentAvatarView(state: .idle, style: style, size: 18, animated: false)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Preview of the new companion"))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(48)), count: CompanionSheetLayout.columns), spacing: Theme.Spacing.xs) {
                ForEach(Array(self.generator.frames.enumerated()), id: \.offset) { index, frame in
                    Image(decorative: frame, scale: 1.5)
                        .resizable().interpolation(.high).frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
                        .help(CompanionFrame(rawValue: index).map { "\($0)" } ?? "")
                }
            }
            ForEach(Array((self.generator.sheet?.issues ?? []).enumerated()), id: \.offset) { _, issue in
                Label(issue.detail, systemImage: issue.blocking ? "xmark.octagon" : "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(issue.blocking ? .red : .orange)
            }
        }
    }

    private func generate() {
        let style = AvatarRenderStyle(rawValue: self.renderStyle) ?? .pixel
        let description = self.description
        self.task?.cancel()
        self.task = Task { await self.generator.generate(description: description, renderStyle: style) }
    }
}
