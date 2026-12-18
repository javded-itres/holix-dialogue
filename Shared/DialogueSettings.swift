import Foundation

final class DialogueSettings: ObservableObject {
    @Published var gateway: String
    @Published var profile: String
    @Published var apiKey: String
    @Published var revision = 0

    private let defaults = UserDefaults.standard

    init() {
        #if os(macOS)
        let local = defaults.object(forKey: "holix.local.enabled") as? Bool ?? true
        if local {
            gateway = "http://127.0.0.1:8765"
            profile = "dialogue"
            apiKey = ""
            return
        }
        #endif
        let stored = defaults.string(forKey: "holix.dialogue.gateway") ?? ""
        gateway = Self.retiredDefault(stored) ? "https://messengers.holix-agent.ru" : Self.normalizedGateway(stored)
        profile = defaults.string(forKey: "holix.dialogue.profile") ?? "default"
        apiKey = defaults.string(forKey: "holix.dialogue.apiKey") ?? ""
    }

    func save() {
        gateway = Self.normalizedGateway(gateway)
        profile = Self.normalizedProfile(profile)
        defaults.set(gateway, forKey: "holix.dialogue.gateway")
        defaults.set(profile, forKey: "holix.dialogue.profile")
        defaults.set(apiKey, forKey: "holix.dialogue.apiKey")
        revision += 1
    }

    static func normalizedGateway(_ raw: String) -> String {
        var address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while address.hasSuffix("/") { address.removeLast() }
        if address.isEmpty || Self.retiredDefault(address) { return "https://messengers.holix-agent.ru" }
        if address.range(of: #"^[a-z][a-z0-9+.-]*://"#, options: [.regularExpression, .caseInsensitive]) == nil {
            address = "http://" + address
        }
        return address
    }

    private static func retiredDefault(_ raw: String) -> Bool {
        let address = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return [
            "http://localhost:8001",
            "http://127.0.0.1:8001",
            "http://127.0.0.1:8000",
            "http://localhost:8000",
        ].contains(address)
    }

    static func normalizedProfile(_ raw: String) -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.contains("..") || name.contains("/") || name.contains("\\") {
            return "default"
        }
        if name.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$"#, options: .regularExpression) != nil {
            return name
        }
        return "default"
    }

    static func isLoopback(_ raw: String) -> Bool {
        guard let host = URL(string: normalizedGateway(raw))?.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }

    func applyLink(gateway: String, profile: String, apiKey: String) {
        let nextGateway = Self.normalizedGateway(gateway)
        let nextProfile = Self.normalizedProfile(profile)
        if nextGateway == self.gateway && nextProfile == self.profile && apiKey == self.apiKey {
            return
        }
        self.gateway = nextGateway
        self.profile = nextProfile
        self.apiKey = apiKey
        save()
    }
}
