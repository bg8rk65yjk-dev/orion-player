import SwiftUI

struct GuangyaLoginView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var name = "光鸭云盘"
    @State private var draft = MediaSource(kind: .guangya, name: "光鸭云盘", baseURL: "https://api.guangyapan.com")
    @State private var client: GuangyaClient?
    @State private var phone = ""
    @State private var code = ""
    @State private var session: GuangyaSMSSession?
    @State private var sending = false
    @State private var signing = false
    @State private var message: String?
    @State private var countdown = 0

    private let onLogin: (MediaSource) -> Void

    init(onLogin: @escaping (MediaSource) -> Void) {
        self.onLogin = onLogin
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("账号") {
                    TextField("名称", text: $name)
                    TextField("手机号，例如 13800000000", text: $phone)
                        .keyboardType(.numberPad)
                }

                Section {
                    HStack {
                        TextField("短信验证码", text: $code)
                            .keyboardType(.numberPad)
                        Button(countdown > 0 ? "\(countdown)s" : "发送验证码") {
                            Task { await sendCode() }
                        }
                        .disabled(sending || countdown > 0 || phone.isEmpty)
                    }
                } header: {
                    Text("验证码")
                } footer: {
                    if let message {
                        Text(message).foregroundStyle(.orange)
                    } else {
                        Text("点击发送，光鸭会把 6 位短信验证码发到这个手机号上。登录成功后自动保存令牌，之后不用再验证。")
                    }
                }

                Section {
                    Button {
                        Task { await signIn() }
                    } label: {
                        HStack {
                            if signing { ProgressView().controlSize(.small) }
                            Text(signing ? "正在登录…" : "登录并添加")
                        }
                    }
                    .disabled(signing || session == nil || code.isEmpty)
                } footer: {
                    Text("令牌有效期较长，失效时会自动用刷新令牌续期；续期也失败时回来重新走一次验证码即可。")
                }
            }
            .navigationTitle("光鸭云盘登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    @MainActor
    private func makeClient() -> GuangyaClient {
        if let client { return client }
        let created = GuangyaClient(source: draftForName())
        client = created
        return created
    }

    private func draftForName() -> MediaSource {
        var value = draft
        value.name = name.isEmpty ? "光鸭云盘" : name
        return value
    }

    @MainActor
    private func sendCode() async {
        sending = true
        message = nil
        defer { sending = false }
        do {
            let result = try await makeClient().sendCode(phone: normalizedPhone)
            session = result
            message = "验证码已发送，请查看短信"
            countdown = 60
            while countdown > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                countdown -= 1
            }
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    @MainActor
    private func signIn() async {
        guard let session else { return }
        signing = true
        message = nil
        defer { signing = false }

        var source = draftForName()
        do {
            let tokens = try await makeClient().signIn(phone: normalizedPhone, code: code, session: session)
            source.accessToken = tokens.accessToken
            source.refreshToken = tokens.refreshToken
            draft = source
            onLogin(source)
            dismiss()
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private var normalizedPhone: String {
        let digits = phone.filter { $0.isNumber }
        if phone.contains("+") || digits.count > 11 {
            return "+" + digits
        }
        return "+86" + digits
    }
}
