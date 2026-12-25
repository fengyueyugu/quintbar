import Foundation

final class CrossScreenSettingsStore {
    private let defaults: UserDefaults
    private let key = "crossScreen.settings.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> CrossScreenSettings {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(CrossScreenSettings.self, from: data) else {
            return CrossScreenSettings()
        }
        return settings
    }

    func save(_ settings: CrossScreenSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: key)
        }
    }
}
