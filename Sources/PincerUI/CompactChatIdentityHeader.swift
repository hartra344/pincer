import PincerKit
import SwiftUI

#if os(iOS)
/// Compact identity chrome stays outside the selected chat's identity boundary.
/// Only the existing avatar subtree owns an animation clock; transcript chrome does not tick.
struct CompactChatIdentityHeader: View {
    let gateway: GatewayStore
    let key: String
    let row: SessionRow?
    @AppStorage(ChatHeaderAvatarSize.defaultsKey) private var avatarSizePreference = ChatHeaderAvatarSize.standard.rawValue
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    #if DEBUG
    @Environment(\.compactChatHeaderGeometryProbe) private var geometryProbe
    #endif
    static let avatarSize: CGFloat = CGFloat(CompactChatHeaderLayout.avatarSize)
    static let reservedHeight: CGFloat = CGFloat(CompactChatHeaderLayout.minimumReservation)
    static let navigationOverlap: CGFloat = CGFloat(CompactChatHeaderLayout.navigationOverlap)
    @ScaledMetric(relativeTo: .headline) private var titleLineAllowance: CGFloat = 22
    @State private var measuredTitleHeight: CGFloat = 0
    private var selectedSize: ChatHeaderAvatarSize { ChatHeaderAvatarSize(normalizing: self.avatarSizePreference) }
    private var selectedAvatarSize: CGFloat { CGFloat(self.selectedSize.avatarSize) }

    private var reservedHeight: CGFloat {
        CGFloat(CompactChatHeaderLayout.reservation(measuredTitleHeight: Double(self.measuredTitleHeight),
                                                   scaledTitleAllowance: Double(self.titleLineAllowance), size: self.selectedSize,
                                                   isGreeting: self.chat.isBlank))
    }

    private var chat: ChatStore { self.gateway.chat(for: self.key) }

    var body: some View {
        Color.clear
            .frame(height: self.reservedHeight)
            .background {
                switch CompactChatHeaderLayout.backdrop(reduceTransparency: self.reduceTransparency) {
                case .opaque:
                    Color(uiColor: .systemBackground)
                        .ignoresSafeArea(.container, edges: .top)
                case .graduatedMaterial:
                    CompactChatGraduatedBackdrop(wash: self.theme.color(.chatBackground), dark: self.colorScheme == .dark,
                                                 reservation: Double(self.reservedHeight), size: self.selectedSize)
                        .padding(.bottom, -CGFloat(CompactChatHeaderLayout.fadeExtension))
                        .ignoresSafeArea(.container, edges: .top)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                VStack(spacing: -CGFloat(CompactChatHeaderLayout.perch)) {
                    // An empty chat's pet is in its greeting.
                    if !self.chat.isBlank {
                        self.pet
                            // Its feet rest on the names' capsule, rather than behind the glass.
                            .zIndex(1)
                            .transition(.scale(scale: 0.5, anchor: .bottom).combined(with: .opacity))
                    }
                    self.title
                }
                .frame(maxWidth: .infinity)
                .offset(y: -Self.navigationOverlap)
                .allowsHitTesting(false)
            }
            .animation(.snappy, value: self.chat.isBlank)
            // Another chat's header is shown as it is, not animated into.
            .transaction(value: self.key) {
                $0.animation = nil
                $0.disablesAnimations = true
            }
            #if DEBUG
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                self.geometryProbe?.report(.reservation, $0)
            }
            #endif
    }

    private var pet: some View {
        ChatHeaderAgent(chat: self.chat, agent: self.gateway.chatAgent(key: self.key, row: self.row),
                        size: self.selectedAvatarSize, alignment: .top)
            .id(self.key)
            .accessibilityIdentifier("compact-chat-header-avatar")
            #if DEBUG
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                self.geometryProbe?.report(.avatar, $0)
            }
            #endif
    }

    /// One line under a perched pet. On its own in an empty chat, or in very large text, the names stack.
    private var title: some View {
        let names = ChatIdentity(gateway: self.gateway, key: self.key, row: self.row)
        let isStacked = self.chat.isBlank || self.typeSize.isAccessibilitySize
        let layout = isStacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(PerchedNamesLayout(spacing: 7))
        return layout {
            Text(names.agentName)
                .font(.headline)
            if let chatName = names.chatName {
                Text(chatName)
                    .font(self.chat.isBlank ? .footnote : .subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .padding(.vertical, isStacked ? 5 : CGFloat(CompactChatHeaderLayout.titlePadding))
        .glassSurface(in: Capsule())
        // Level with the buttons, an empty chat's has less room.
        .frame(maxWidth: self.chat.isBlank ? 210 : 320)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("compact-chat-header-title")
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            if self.measuredTitleHeight != height { self.measuredTitleHeight = height }
        }
        #if DEBUG
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
            self.geometryProbe?.report(.title, $0)
        }
        #endif
    }
}

/// The agent's name then the chat's, on one line shared by `CompactChatHeaderLayout.nameWidths`.
private struct PerchedNamesLayout: Layout {
    let spacing: CGFloat

    private func widths(_ proposal: ProposedViewSize, _ subviews: Subviews) -> [CGFloat] {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width.rounded(.up) }
        guard ideal.count == 2 else { return ideal.map { min($0, proposal.width ?? $0) } }
        let available = Double(max(0, (proposal.width ?? .infinity) - self.spacing))
        let shared = CompactChatHeaderLayout.nameWidths(available: available, agent: Double(ideal[0]), chat: Double(ideal[1]))
        return [CGFloat(shared.agent), CGFloat(shared.chat)]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widths = self.widths(proposal, subviews)
        let heights = zip(subviews, widths).map { $0.sizeThatFits(.init(width: $1, height: nil)).height }
        return CGSize(width: widths.reduce(0, +) + self.spacing * CGFloat(max(0, widths.count - 1)), height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = self.widths(ProposedViewSize(width: bounds.width, height: nil), subviews)
        let sizes = zip(subviews, widths).map { ProposedViewSize(width: $1, height: $0.sizeThatFits(.init(width: $1, height: nil)).height) }
        // On one baseline, since the chat's name is smaller.
        let baselines = zip(subviews, sizes).map { $0.dimensions(in: $1)[.firstTextBaseline] }
        let baseline = baselines.max() ?? 0
        var x = bounds.minX
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: x, y: bounds.minY + baseline - baselines[index]), proposal: sizes[index])
            x += widths[index] + self.spacing
        }
    }
}

/// Static layers only (see `CompactChatHeaderLayout`): two backdrop materials and a chat-background
/// wash, each under its own eased ramp. Nothing depends on scroll offset, so scrolling costs the two
/// materials' backdrop passes and nothing is recomputed per frame (#1097).
private struct CompactChatGraduatedBackdrop: View {
    typealias Layout = CompactChatHeaderLayout
    let wash: Color
    let dark: Bool
    let reservation: Double
    let size: ChatHeaderAvatarSize
    private static let stops = Layout.defaultFadeStops

    private static func material(_ kind: Layout.FadeMaterial) -> Material {
        switch kind {
        case .ultraThin: .ultraThinMaterial
        case .regular: .regularMaterial
        }
    }

    /// Full above the ramp, eased across it, clear below it down to the backdrop's bottom edge.
    private func ramp(_ ramp: Layout.FadeRamp, color: Color) -> some View {
        let depth = Layout.backdropDepth(reservation: self.reservation)
        return VStack(spacing: 0) {
            color
            LinearGradient(stops: Self.stops.map { .init(color: color.opacity($0.opacity), location: $0.location) },
                           startPoint: .top, endPoint: .bottom)
                .frame(height: CGFloat(max(0, ramp.length)))
            Color.clear.frame(height: CGFloat(max(0, depth - ramp.end)))
        }
    }

    var body: some View {
        ZStack {
            ZStack {
                Rectangle().fill(Self.material(Layout.fadeMaterial))
                self.wash.opacity(Layout.fadeMaterialWashOpacity)
            }
            .mask { self.ramp(Layout.blurRamp(reservation: self.reservation), color: .black) }
            ZStack {
                Rectangle().fill(Self.material(Layout.progressiveMaterial))
                self.wash.opacity(Layout.progressiveWashOpacity)
            }
            .mask { self.ramp(Layout.progressiveRamp, color: .black) }
            self.ramp(Layout.washRamp(size: self.size), color: self.wash.opacity(Layout.washOpacity(dark: self.dark)))
        }
    }
}

struct CompactChatIdentityChrome: ViewModifier {
    let active: Bool
    let gateway: GatewayStore
    let key: String?
    let row: SessionRow?

    @ViewBuilder func body(content: Content) -> some View {
        if self.active, let key {
            content
                .toolbarBackground(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) {
                    CompactChatIdentityHeader(gateway: self.gateway, key: key, row: self.row)
                }
        } else { content }
    }
}
#if DEBUG
struct CompactChatHeaderGeometryProbe {
    enum Part: Hashable, Sendable { case avatar, title, reservation }
    let report: @MainActor @Sendable (Part, CGRect) -> Void
    init(report: @escaping @MainActor @Sendable (Part, CGRect) -> Void) { self.report = report }
}
extension EnvironmentValues {
    @Entry var compactChatHeaderGeometryProbe: CompactChatHeaderGeometryProbe? = nil
}
#endif
#if DEBUG
struct ChatTopChromeGeometryProbe {
    enum Part: Hashable, Sendable { case approvals, find }
    let report: @MainActor @Sendable (Part, CGRect) -> Void
    init(report: @escaping @MainActor @Sendable (Part, CGRect) -> Void) { self.report = report }
}
extension EnvironmentValues {
    @Entry var chatTopChromeGeometryProbe: ChatTopChromeGeometryProbe? = nil
}
#endif
#endif
