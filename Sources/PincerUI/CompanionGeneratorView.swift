import PincerKit
import SwiftUI

// SPIKE: Settings → Avatars → Generate companion. Asks the agent's `image_generate` for a 4×2 sheet,
// previews the sliced frames animated, and on Use syncs a small reference through `users.prefs`.

/// The per-agent row under the character picker.
struct CompanionGenerateRow: View {
    let agent: AgentSummary
    let gateway: GatewayStore
    @State private var presenting = false

    var body: some View {
        HStack {
            Button(L("Generate companion…")) { self.presenting = true }
                .disabled(!self.gateway.state.isConnected)
            if self.gateway.companionSheet(for: self.agent.id) != nil {
                Spacer()
                Button(L("Use built-in"), role: .destructive) { self.gateway.setCompanionSheet(nil, for: self.agent.id) }
            }
        }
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
    @State private var previewDigest: String?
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
            Text("Your agent draws it with its image generation tool, in a separate chat. It can take a minute and uses your image provider.", bundle: .module)
                .font(.caption).foregroundStyle(.secondary)
            TextField(L("Describe it, e.g. a sleepy teal octopus with a tiny scarf"), text: self.$description, axis: .vertical)
                .lineLimit(2...4)
                .disabled(self.generator.isBusy)
            self.status
            if let sheet = self.generator.sheet { self.preview(sheet) }
            HStack {
                Button(L("Cancel")) { self.dismiss() }
                Spacer()
                Button(self.generator.sheet == nil ? L("Generate") : L("Regenerate")) { self.generate() }
                    .disabled(self.generator.isBusy)
                Button(L("Use")) {
                    Task {
                        if await self.generator.use() { self.dismiss() }
                    }
                }
                .disabled(self.generator.phase != .ready)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(minWidth: 420)
        .onChange(of: self.generator.phase) { _, phase in
            self.previewDigest = phase == .ready ? self.generator.sheet.flatMap(CompanionSheetLibrary.shared.preview) : nil
        }
    }

    @ViewBuilder private var status: some View {
        switch self.generator.phase {
        case .idle, .ready: EmptyView()
        case .sending: ProgressView(L("Asking \(self.agent.name)…")).controlSize(.small)
        case .waiting: ProgressView(L("Waiting for the image…")).controlSize(.small)
        case .slicing: ProgressView(L("Slicing the sheet…")).controlSize(.small)
        case let .failed(message): Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
    }

    private func preview(_ sheet: SlicedCompanionSheet) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            if let digest = self.previewDigest {
                HStack(spacing: Theme.Spacing.lg) {
                    TimelineView(.periodic(from: .now, by: 1.6)) { context in
                        let states = AvatarState.gallery
                        let state = states[Int(context.date.timeIntervalSinceReferenceDate / 1.6) % states.count]
                        VStack {
                            AgentAvatarView(state: state, style: AvatarStyle(creature: .blob).with(companionSheet: digest), size: 64, seed: self.agent.id)
                            Text(state.accessibilityPhrase).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    AgentAvatarView(state: .idle, style: AvatarStyle(creature: .blob).with(companionSheet: digest), size: 24, seed: self.agent.id)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(64)), count: CompanionSheetLayout.columns), spacing: Theme.Spacing.xs) {
                ForEach(Array(sheet.frames.enumerated()), id: \.offset) { index, frame in
                    Image(decorative: frame, scale: 2)
                        .resizable().interpolation(.high).frame(width: 56, height: 56)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
                        .help(CompanionFrame(rawValue: index).map { "\($0)" } ?? "")
                }
            }
            ForEach(Array(sheet.issues.enumerated()), id: \.offset) { _, issue in
                Label(issue.detail, systemImage: issue.blocking ? "xmark.octagon" : "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(issue.blocking ? .red : .orange)
            }
            if let elapsed = self.generator.elapsed {
                Text("Took \(Int(elapsed.rounded())) s; background: \(sheet.background.rawValue).", bundle: .module)
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func generate() {
        let style = AvatarRenderStyle(rawValue: self.renderStyle) ?? .pixel
        Task { await self.generator.generate(description: self.description, renderStyle: style) }
    }
}
