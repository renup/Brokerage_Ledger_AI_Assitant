import SwiftUI

struct ChatView: View {
    @State private var viewModel: ChatViewModel
    
    init(viewModel: ChatViewModel) {
        _viewModel = State(initialValue: viewModel)
    }
    var body: some View {
        VStack(spacing: 0) {
            MessagesList(messages: viewModel.messages) { message, rating in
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
        }
    }
}

private struct MessagesList: View {
    let messages: [ChatMessage]
    let onRate: (ChatMessage, AnswerRating) -> Void
    
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(messages) { message in
                        MessageBubble(message: message) { onRate(message, $0) }.id(message.id)
                    }
                }
                .padding()
            }
            .onChange(of: messages.last?.text) {
                if let last = messages.last {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }
}

private struct MessageBubble: View {
    let message: ChatMessage
    let onRate: (AnswerRating) -> Void
    
    private var isFromCustomer: Bool {
        message.sender == .customer
    }
    
    private var shownText: String {
        guard message.text.isEmpty else { return message.text }
        switch message.stage {
        case .lookingUp: return "Looking up..."
        case .waiting, .writing, .complete: return "..."
        }
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(shownText)
                .font(.body)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
            if !message.sourceArticles.isEmpty {
                Text("Source: " + message.sourceArticles.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // Only a saved, finished assistant answer can be rated
            if !isFromCustomer, message.serverId != nil, message.stage == .complete {
                RatingButtons(rating: message.rating, onRate: onRate)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: isFromCustomer ? .trailing : .leading)
        .background(isFromCustomer ? Color.blue.opacity(0.15) : Color.gray.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 12))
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
    
    var body: some View {
        HStack(spacing: 10) {
            TextField("Ask about your account", text: $draft)
                .textFieldStyle(.roundedBorder)
                .onSubmit(onSend)
            Button("Send", action: onSend)
                .disabled(isBusy)
        }
        .padding()
    }
}

#if DEBUG
// Accepts every rating without calling a server, so the thumbs can be tried in a preview
private struct PreviewFeedbackService: FeedbackService {
    func rate(messageId: String, as rating: AnswerRating, sessionId: String, accessToken: String) async throws {}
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

#Preview("Chat screen") {
    ChatView(viewModel: ChatViewModel(assistant: PreviewAssistantService(), feedbackService: PreviewFeedbackService(), accessToken: "preview", sessionStore: PreviewSessionStore(), onLoginExpired: {}))
}

#Preview("Message list") {
    MessagesList(messages: previewConversation) { _, _ in }
}

#Preview("Bubble: customer") {
    MessageBubble(message: previewConversation[0]) { _ in }.padding()
}

#Preview("Bubble: assistant with source") {
    MessageBubble(message: previewConversation[1]) { _ in }.padding()
}

#Preview("Bubble: looking up") {
    MessageBubble(message: previewConversation[3]) { _ in }.padding()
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
