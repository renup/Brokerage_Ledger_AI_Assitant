import SwiftUI

struct ChatView: View {
    @State private var viewModel: ChatViewModel
    
    init(viewModel: ChatViewModel) {
        _viewModel = State(initialValue: viewModel)
    }
    var body: some View {
        VStack(spacing: 0) {
            MessagesList(messages: viewModel.messages,
                         proposalIdsBeingDecided: viewModel.proposalIdsBeingDecided,
                         onApprove: {proposal in Task { await viewModel.approve(proposal) }},
                         onReject: {proposal in Task { await viewModel.reject(proposal) }}
            ) { message, rating in
                Task { await viewModel.rate(message, as: rating)}
            }
            ChatStatus(state: viewModel.state)
            MessageInputBar(draft: $viewModel.draft, isBusy: viewModel.state.isInProgress) {
                Task { await viewModel.sendDraft() }
            }
        }
        // Runs once when the screen appears: shows the earlier messages
        .task {
            await viewModel.loadHistory()
            await viewModel.showWaitingProposals()
        }
    }
}

private struct MessagesList: View {
    let messages: [ChatMessage]
    let proposalIdsBeingDecided: Set<String>
    let onApprove: (Proposal) -> Void
    let onReject: (Proposal) -> Void
    let onRate: (ChatMessage, AnswerRating) -> Void
    
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Nothing said yet: a short invitation instead of a blank screen
                if messages.isEmpty {
                    EmptyChatPrompt()
                }
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(messages) { message in
                        MessageBubble(message: message, proposalIdsBeingDecided: proposalIdsBeingDecided, onApprove: onApprove, onReject: onReject) { onRate(message, $0) }.id(message.id)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
            }
            // Dragging the list down puts the keyboard away
            .scrollDismissesKeyboard(.interactively)
            // Follow the answer as it is written, and jump to a new message the moment it is added
            .onChange(of: messages.last?.text) { scrollToNewest(proxy) }
            .onChange(of: messages.count) { scrollToNewest(proxy) }
        }
    }
}

extension MessagesList {
    fileprivate func scrollToNewest(_ proxy: ScrollViewProxy) {
        guard let last = messages.last else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }
}

// Shown before the first message: says what the assistant can help with
private struct EmptyChatPrompt: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "bubble.left.and.text.bubble.right")
                .font(.system(size: 40))
                .foregroundStyle(.tint)
            Text("Ask Ledger")
                .font(.title3.weight(.semibold))
            Text("Ask about your balances, withdrawals, transfers or fees.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
        .padding(.horizontal, 32)
    }
}

private struct MessageBubble: View {
    let message: ChatMessage
    let proposalIdsBeingDecided: Set<String>
    let onApprove: (Proposal) -> Void
    let onReject: (Proposal) -> Void
    let onRate: (AnswerRating) -> Void
    
    private var isFromCustomer: Bool {
        message.sender == .customer
    }
    
    private var shownText: String {
        guard message.text.isEmpty else { return message.text }
        switch message.stage {
        case .lookingUp: return "Looking up..."
        case .waiting, .writing, .complete: return "Thinking..."
        }
    }
    
    // A bubble never fills the row: the other side keeps a gap, so who is speaking is clear at a glance
    var body: some View {
        HStack(spacing: 0) {
            if isFromCustomer { Spacer(minLength: 48) }
            bubbleContent
            if !isFromCustomer { Spacer(minLength: 48) }
        }
    }

    private var bubbleContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isWaitingForWords {
                TypingIndicator(label: shownText)
            } else {
                Text(shownText)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if !message.sourceArticles.isEmpty {
                Label(message.sourceArticles.joined(separator: ", "), systemImage: "doc.text")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // The changes the assistant proposed in this answer, one card each
            ForEach(message.proposals) { proposal in
                ProposalCard(proposal: proposal,
                             isBeingDecided: proposalIdsBeingDecided.contains(proposal.id),
                             onApprove: { onApprove(proposal) },
                             onReject: { onReject(proposal) } )
            }
            // Only a saved, finished assistant answer can be rated
            if !isFromCustomer, message.serverId != nil, message.stage == .complete {
                RatingButtons(rating: message.rating, onRate: onRate)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .foregroundStyle(isFromCustomer ? Color.white : Color.primary)
        .background(isFromCustomer ? Color.accentColor : Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // True until the first word arrives: a spinner and a short label instead of bare dots
    private var isWaitingForWords: Bool {
        !isFromCustomer && message.text.isEmpty && message.stage != .complete
    }
}

// A small spinner with what the assistant is doing, shown while no words have arrived
private struct TypingIndicator: View {
    let label: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

// The thumbs under an answer. The chosen thumb is drawn filled; the screen holds no state of its own.
private struct RatingButtons: View {
    let rating: AnswerRating?
    let onRate: (AnswerRating) -> Void
    
    var body: some View {
        HStack(spacing: 16) {
            Button { onRate(.up) } label: {
                Image(systemName: rating == .up ? "hand.thumbsup.fill" : "hand.thumbsup")
            }
            Button { onRate(.down) } label: {
                Image(systemName: rating == .down ? "hand.thumbsdown.fill" : "hand.thumbsdown")
            }
        }
        .buttonStyle(.borderless)
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

// One proposed change under an answer: what it would do, and what the customer can do about it.
// The card holds no state: what it shows comes from the proposal's status, which the view model keeps current.
private struct ProposalCard: View {
    let proposal: Proposal
    // True while a decision is on its way to the server: a spinner replaces the buttons (no double taps)
    let isBeingDecided: Bool
    let onApprove: () -> Void
    let onReject: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(proposal.summary)
                .font(.subheadline.weight(.semibold))
            
            switch proposal.status {
            case .proposed:
                if isBeingDecided {
                    ProgressView()
                } else {
                    HStack(spacing: 10) {
                       Button("Approve", action: onApprove)
                            .buttonStyle(.borderedProminent)
                        Button("Reject", action: onReject)
                            .buttonStyle(.bordered)
                    }
                }
            // Seen only for a moment: the server has accepted the approval and is making the change
            case .approved:
                Label("Working on it...", systemImage: "clock")
            case .rejected:
                Label("Cancelled", systemImage: "xmark.circle")
                    .foregroundStyle(.secondary)
            case .executed:
                Label("Done", systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            case .failed:
                // The server answers 200 even when the change could not run: the reason is in the proposal
                Label(proposal.failureReason ?? "Failed", systemImage:  "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            case .expired:
                Label("Expired. Ask again if you still want this.", systemImage: "clock.badge.exclamationmark")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground))
        .foregroundStyle(Color.primary)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    
}

private struct ChatStatus: View {
    let state: RequestState
    
    var body: some View {
        switch state {
        case .idle, .inProgress, .succeeded:
            EmptyView()
        case .failed(let message):
            ErrorMessageText(message: message)
        }
    }
}

private struct MessageInputBar: View {
    @Binding var draft: String
    let isBusy: Bool
    let onSend: () -> Void

    // Nothing to send, or an answer is still being written
    private var cannotSend: Bool {
        isBusy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            // Grows to four lines for a longer question
            TextField("Ask about your account", text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .onSubmit { if !cannotSend { onSend() } }
            Button(action: onSend) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 34))
            }
            .disabled(cannotSend)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

#if DEBUG
// Accepts every rating without calling a server, so the thumbs can be tried in a preview
private struct PreviewFeedbackService: FeedbackService {
    func rate(messageId: String, as rating: AnswerRating, sessionId: String, accessToken: String) async throws {}
}

// Shows the approval cards without a server: the list is empty and every decision returns the proposal unchanged
private struct PreviewActionsService: ActionsService {
    func listWaitingProposals(accessToken: String) async throws -> [Proposal] { [] }
    func approveProposal(_ proposal: Proposal, accessToken: String) async throws -> Proposal { proposal }
    func rejectProposal(_ proposal: Proposal, accessToken: String) async throws -> Proposal { proposal }
}

// Always says yes, so Approve can be tried in a preview without Face ID
private struct PreviewConfirmer: Confirmer {
    func confirmCustomerIsPresent(reason: String) async -> Bool { true }
}

// A Proposal normally comes from the server's JSON; previews build one directly (debug builds only)
private extension Proposal {
    init(actionId: String, summary: String, status: ProposalStatus, failureReason: String? = nil) {
        self.actionId = actionId
        self.summary = summary
        self.status = status
        self.failureReason = failureReason
    }
}

private struct PreviewAssistantService: AssistantService {
    func streamAnswer(for question: String, sessionId: String, accessToken: String) -> AsyncThrowingStream<AnswerUpdate, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.lookupStarted)
            continuation.yield(.words("Your balance is $4,200.50."))
            continuation.yield(.sources(["Fees and charges"]))
            continuation.finish()
        }
    }
    
    // The preview screen opens with an earlier exchange, as it would after a relaunch
    func history(sessionId: String, accessToken: String) async throws -> [ChatMessage] {
        Array(previewConversation.prefix(2))
    }
}

// Remembers nothing between runs, so previews never touch the phone's real saved data
private struct PreviewSessionStore: SessionStore {
    func savedSessionId() -> String? { nil }
    func save(sessionId: String) {}
    func clear() {}
}

private let previewConversation: [ChatMessage] = [
    ChatMessage(sender: .customer, text: "What is my balance?"),
    ChatMessage(sender: .assistant, text: "Your individual account has $4,200.50 and your Roth IRA has $900.00.", sourceArticles: ["Fees and charges"], serverId: "m1", rating: .up),
    ChatMessage(sender: .customer, text: "How long does a withdrawal take?"),
    ChatMessage(sender: .assistant, text: "", stage: .lookingUp)
]

// An answer with one card in each state the customer can see: waiting, done, and failed with the server's reason
private let previewConversationWithProposals: [ChatMessage] = [
    ChatMessage(sender: .customer, text: "Please retry my failed transfer and change my name to Jane Doe."),
    ChatMessage(sender: .assistant,
                text: "I have prepared two changes for you to approve. Nothing is done until you approve.",
                serverId: "m5",
                proposals: [
                    Proposal(actionId: "a1", summary: "Resend transfer #7", status: .proposed),
                    Proposal(actionId: "a2", summary: "Change legal name to Jane Doe", status: .executed),
                    Proposal(actionId: "a3", summary: "Cancel withdrawal #3", status: .failed, failureReason: "The withdrawal was already paid out"),
                    Proposal(actionId: "a4", summary: "Resend transfer #9", status: .rejected)
                ])
]

#Preview("Chat screen") {
    ChatView(viewModel: ChatViewModel(assistant: PreviewAssistantService(), feedbackService: PreviewFeedbackService(), actionsService: PreviewActionsService(), confirmer: PreviewConfirmer(), accessToken: "preview", sessionStore: PreviewSessionStore(), onLoginExpired: {}))
}

// One card in each state: waiting (Approve and Reject), done, failed with the server's reason, and cancelled
#Preview("Answer with proposals") {
    MessagesList(messages: previewConversationWithProposals, proposalIdsBeingDecided: [], onApprove: { _ in }, onReject: { _ in }) { _, _ in }
}

// A card whose decision is on its way to the server: a spinner instead of the buttons
#Preview("Card: deciding") {
    MessageBubble(message: previewConversationWithProposals[1], proposalIdsBeingDecided: ["a1"], onApprove: { _ in }, onReject: { _ in }) { _ in }.padding()
}

#Preview("Message list") {
    MessagesList(messages: previewConversation, proposalIdsBeingDecided: [], onApprove: { _ in }, onReject: { _ in }) { _, _ in }
}

#Preview("Bubble: customer") {
    MessageBubble(message: previewConversation[0], proposalIdsBeingDecided: [], onApprove: { _ in }, onReject: { _ in }) { _ in }.padding()
}

#Preview("Bubble: assistant with source") {
    MessageBubble(message: previewConversation[1], proposalIdsBeingDecided: [], onApprove: { _ in }, onReject: { _ in }) { _ in }.padding()
}

#Preview("Bubble: looking up") {
    MessageBubble(message: previewConversation[3], proposalIdsBeingDecided: [], onApprove: { _ in }, onReject: { _ in }) { _ in }.padding()
}

#Preview("Input bar") {
    MessageInputBar(draft: .constant("What is my balance?"), isBusy: false) {}
}

#Preview("Input bar: busy") {
    MessageInputBar(draft: .constant(""), isBusy: true) {}
}

#Preview("Status: failed") {
    ChatStatus(state: .failed(message: "Could not reach the assistant. Is it running on port 8001?"))
}
#endif
