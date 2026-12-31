import LocalAuthentication
import Security
import SwiftUI

struct InvitationLink: Identifiable {
    let id = UUID()
    let text: String

    var code: String? {
        let prefix = "https://webeasy.cavabonga.no/assistia/invite#"
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix(prefix) else { return nil }
        let tail = String(value.dropFirst(prefix.count))
        guard tail.count == 64, tail.allSatisfy({ "0123456789abcdef".contains($0) }) else { return nil }
        return tail
    }
}

enum BiometricLogin {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "no.assistia.ios.biometric",
         kSecAttrAccount as String: "login"]
    }

    static var available: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    static func save(_ name: String, _ password: String) -> Bool {
        guard available, let access = SecAccessControlCreateWithFlags(nil,
            kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil),
              let data = try? JSONEncoder().encode([name, password]) else { return false }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessControl as String] = access
        remove()
        let saved = SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        UserDefaults.standard.set(saved, forKey: "biometricLogin")
        return saved
    }

    static func remove() {
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.set(false, forKey: "biometricLogin")
    }

    static func read() async throws -> [String] {
        let context = LAContext()
        try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                         localizedReason: "Logg inn i Assistia")
        var item = query
        item[kSecUseAuthenticationContext as String] = context
        item[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { throw LAError(.authenticationFailed) }
        return try JSONDecoder().decode([String].self, from: data)
    }
}

struct RegisterView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var link: String
    @State private var login = ""
    @State private var password = ""
    @State private var repeatPassword = ""
    @State private var remember = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if store.shared != nil {
                    Text("Logg ut før du bruker en invitasjon til en ny konto.")
                    Button("Logg ut") { Task { await store.disconnect() } }
                } else {
                    Section {
                        SecureField("Lim inn invitasjonslenke", text: $link)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    } footer: {
                        Text(InvitationLink(text: link).code == nil ? "Bruk hele lenken fra administratoren." : "Lenken kan bare brukes én gang.")
                    }
                    Section("Opprett konto") {
                        TextField("Brukernavn", text: $login)
                            .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Passord (minst 12 tegn)", text: $password).textContentType(.newPassword)
                        SecureField("Gjenta passord", text: $repeatPassword).textContentType(.newPassword)
                        if BiometricLogin.available {
                            Toggle("Logg inn med Face ID eller Touch ID neste gang", isOn: $remember)
                        }
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                    Button("Opprett konto og logg inn") {
                        guard let code = InvitationLink(text: link).code else { return }
                        Task {
                            await store.connect(login: login, password: password, code: code, remember: remember)
                            if store.shared == nil { error = store.failure; store.failure = nil }
                        }
                    }.disabled(InvitationLink(text: link).code == nil || login.isEmpty || password.count < 12 ||
                               password != repeatPassword || store.saving)
                }
            }
            .navigationTitle("Invitasjon")
            .toolbar { Button("Lukk") { dismiss() } }
        }
        .disabled(store.saving)
        .interactiveDismissDisabled(store.saving)
    }
}

struct InviteEmployee: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var employee = ""
    @State private var link: URL?
    @State private var status: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Medarbeider", selection: $employee) {
                        Text("Velg").tag("")
                        ForEach(store.plan.people, id: \.self) { Text($0).tag($0) }
                    }.onChange(of: employee) { _, _ in link = nil; status = nil }
                } footer: {
                    Text("Del bare med riktig medarbeider. Lenken gjelder én gang i sju dager. En ny lenke erstatter den forrige.")
                }
                if !employee.isEmpty {
                    Button("Opprett invitasjonslenke") { update(revoke: false) }
                    if let link {
                        ShareLink(item: link) { Label("Del lenke", systemImage: "square.and.arrow.up") }
                    }
                    Button("Trekk tilbake lenke", role: .destructive) { update(revoke: true) }
                }
                if let status { Text(status) }
            }
            .disabled(busy)
            .navigationTitle("Inviter medarbeider")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Lukk") { dismiss() } }
        }
    }

    private func update(revoke: Bool) {
        busy = true
        link = nil
        Task {
            defer { busy = false }
            do {
                link = try await store.shared?.invitation(for: employee, revoke: revoke)
                status = revoke ? "Ingen aktiv lenke." : nil
            } catch { status = error.localizedDescription }
        }
    }
}
