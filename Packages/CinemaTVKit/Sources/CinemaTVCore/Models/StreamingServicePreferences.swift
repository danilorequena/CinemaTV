import Foundation

public struct StreamingServicePreferences: Sendable {
    public static let storageKey = "preferredStreamingServiceIDsByRegion"

    private var selections: [String: [Int]]

    public init(data: Data) {
        selections = (try? JSONDecoder().decode([String: [Int]].self, from: data)) ?? [:]
    }

    public var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(selections)) ?? Data()
    }

    /// Lê as preferências de um UserDefaults (no app: o do App Group, para
    /// que App Intents e widget vejam os mesmos serviços que a UI).
    public static func load(from defaults: UserDefaults) -> StreamingServicePreferences {
        StreamingServicePreferences(data: defaults.data(forKey: storageKey) ?? Data())
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(data, forKey: Self.storageKey)
    }

    /// Migração única: versões antigas gravavam no UserDefaults.standard.
    /// Copia para o destino só se ele ainda não tiver valor, e limpa a origem.
    @discardableResult
    public static func migrateLegacyValue(from legacy: UserDefaults, to destination: UserDefaults) -> Bool {
        guard legacy !== destination,
              let legacyData = legacy.data(forKey: storageKey) else { return false }
        legacy.removeObject(forKey: storageKey)
        guard destination.data(forKey: storageKey) == nil else { return false }
        destination.set(legacyData, forKey: storageKey)
        return true
    }

    public func providerIDs(for region: String) -> Set<Int> {
        Set(selections[region.uppercased()] ?? [])
    }

    public mutating func setProviderIDs(_ ids: Set<Int>, for region: String) {
        selections[region.uppercased()] = ids.isEmpty ? nil : ids.sorted()
    }

    public func groupedProviders(
        _ providers: [WatchProvider],
        for region: String
    ) -> (preferred: [WatchProvider], other: [WatchProvider]) {
        let ids = providerIDs(for: region)
        return (
            preferred: providers.filter { ids.contains($0.id) },
            other: providers.filter { !ids.contains($0.id) }
        )
    }
}
