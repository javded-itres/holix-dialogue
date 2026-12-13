import SwiftUI

struct RootView: View {
    @StateObject private var settings = DialogueSettings()
    @State private var showLink = false
    @AppStorage("holix.dialogue.seen") private var seen = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(red: 0.02, green: 0.06, blue: 0.09).ignoresSafeArea()
            DialogueWebView(settings: settings)
        }
        .sheet(isPresented: $showLink) {
            LinkSheet(settings: settings)
        }
        .onAppear {
            #if os(iOS)
            if !seen {
                showLink = true
            }
            GatewayReachability.prepare(settings.gateway)
            #else
            if !seen {
                seen = true
                showLink = true
            }
            #endif
        }
    }
}

#if os(iOS)
private struct AccountButtons: View {
    @ObservedObject var settings: DialogueSettings

    var body: some View {
        Section("Аккаунт") {
            Button("Войти через Apple") {
                AccountSignIn.start(provider: "apple", gateway: settings.gateway, profile: settings.profile, settings: settings, webView: nil)
            }
            Button("Войти через Google") {
                AccountSignIn.start(provider: "google", gateway: settings.gateway, profile: settings.profile, settings: settings, webView: nil)
            }
        }
    }
}
#endif

private struct LinkSheet: View {
    @ObservedObject var settings: DialogueSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        #if os(macOS)
        NavigationStack {
            Form {
                TextField("Адрес шлюза", text: $settings.gateway)
                TextField("Профиль", text: $settings.profile)
                SecureField("Ключ API", text: $settings.apiKey)
                Button("Войти через Apple") {
                    MacAccountSignIn.start(
                        provider: "apple",
                        gateway: settings.gateway,
                        profile: settings.profile,
                        settings: settings,
                        webView: MacChrome.webView
                    )
                }
                Button("Войти через Google") {
                    MacAccountSignIn.start(
                        provider: "google",
                        gateway: settings.gateway,
                        profile: settings.profile,
                        settings: settings,
                        webView: MacChrome.webView
                    )
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Связь со шлюзом")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Открыть диалог") {
                        settings.save()
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .frame(width: 460, height: 340)
        #else
        NavigationStack {
            Form {
                Section {
                    Text("По умолчанию шлюз — https://messengers.holix-agent.ru. Впишите другой адрес, если шлюз на своём компьютере. Когда iPhone спросит про локальную сеть, разрешите доступ.")
                }
                TextField("Адрес шлюза", text: $settings.gateway)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("Профиль", text: $settings.profile)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Ключ API", text: $settings.apiKey)
                AccountButtons(settings: settings)
            }
            .navigationTitle("Связь со шлюзом")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Открыть диалог") {
                        settings.save()
                        GatewayReachability.prepare(settings.gateway)
                        UserDefaults.standard.set(true, forKey: "holix.dialogue.seen")
                        dismiss()
                    }
                }
            }
        }
        #endif
    }
}
