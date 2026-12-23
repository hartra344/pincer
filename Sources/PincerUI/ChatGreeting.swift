import PincerKit
import SwiftUI

/// An empty chat: the agent, large, says hello. Its pet is only here until the first message, when
/// the chat's header takes it over. The mini chat's header always has the pet, so there only the words
/// are shown.
struct ChatGreeting: View {
    let chat: ChatStore
    let agent: AgentSummary
    /// What the composer covers.
    let bottomInset: CGFloat
    @Environment(\.miniChat) private var miniChat
    @State private var available: CGFloat = 0
    @State private var textHeight: CGFloat = 0

    var body: some View {
        let petSize = CGFloat(ChatGreetingLayout.petSize(available: Double(self.available), text: Double(self.textHeight)))
        // Scrolls when large text or the keyboard leaves too little room.
        ScrollView {
            VStack(spacing: CGFloat(ChatGreetingLayout.spacing)) {
                if self.miniChat == nil {
                    ZStack {
                        ChatAgentAvatar(chat: self.chat, agent: self.agent, size: petSize, announces: true)
                            .id(self.chat.sessionKey)
                    }
                    .accessibilityIdentifier("chat-greeting-avatar")
                }
                self.words
            }
            .padding(.horizontal, Theme.Spacing.hero)
            .padding(.vertical, CGFloat(ChatGreetingLayout.margin))
            .frame(maxWidth: .infinity, minHeight: self.available)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { self.available = $0 }
        .padding(.bottom, self.bottomInset)
    }

    private var words: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Text(L("Hi, I'm \(self.agent.name)"))
                .font(.largeTitle.bold())
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Text("What can I help you with?", bundle: .module)
                .font(.title3)
                .foregroundStyle(.secondary)
            Text("Messages you send here go straight to your Gateway as the owner.", bundle: .module)
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .padding(.top, Theme.Spacing.lg)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { self.textHeight = $0 }
    }
}
