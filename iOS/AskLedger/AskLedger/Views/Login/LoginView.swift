import SwiftUI

struct LoginView: View {
    @State private var viewModel: LoginViewModel
    
    init(viewModel: LoginViewModel) {
        _viewModel = State(initialValue: viewModel)
    }
    
    var body: some View {
        VStack {
            Text("Ask Ledger").font(.largeTitle).bold()
            CredentialFields(email: $viewModel.email, password: $viewModel.password)
            LoginStatus(state: viewModel.state)
            LoginButton(state: viewModel.state, isEnabled: viewModel.canSubmit) {
                Task { await viewModel.login() }
            }
        }.padding()
    }
}

private struct CredentialFields: View {
    @Binding var email: String
    @Binding var password: String
    
    var body: some View {
        VStack(spacing: 16) {
            TextField("Email", text: $email)
                .textInputAutocapitalization(.never)
                .keyboardType(.emailAddress)
                .textFieldStyle(.roundedBorder)
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
        }
    }
}

private struct LoginButton: View {
    let state: RequestState
    let isEnabled: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            switch state {
            case .failed, .idle, .succeeded:
                Text("Log in")
                    .frame(maxWidth: .infinity)
            case .inProgress:
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(!isEnabled)
    }
}

private struct LoginStatus: View {
    let state: RequestState
    
    var body: some View {
        switch state {
        case .failed(let message):
            ErrorMessageText(message: message)
        case .idle, .succeeded:
            EmptyView()
        case .inProgress:
            Text("Logging in...")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

#if DEBUG
private struct PreviewLoginService: LoginService {
    func logIn(email: String, password: String) async throws -> String { "preview-token" }
}

#Preview("Login screen") {
    LoginView(viewModel: LoginViewModel(loginService: PreviewLoginService(), onLoggedIn: { _ in }))
}

#Preview("Credential fields") {
    CredentialFields(email: .constant("maya.patel@example.com"), password: .constant("demo1234"))
        .padding()
}

#Preview("Status: failed") {
    LoginStatus(state: .failed(message: "Wrong email or password"))
}

#Preview("Status: logging in") {
    LoginStatus(state: .inProgress)
}

#Preview("Button: ready") {
    LoginButton(state: .idle, isEnabled: true) {}
        .padding()
}

#Preview("Button: logging in") {
    LoginButton(state: .inProgress, isEnabled: false) {}
        .padding()
}
#endif
