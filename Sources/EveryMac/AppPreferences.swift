import EveryMacCore
import Foundation

public final class AppPreferences: ObservableObject {
    public static let shared = AppPreferences()

    private let defaults = UserDefaults.standard
    private let configKey = "EveryMac.IndexConfiguration.v1"
    private let configMigrationKey = "EveryMac.ConfigMigration.v1_0_3"
    private let pinnedKey = "EveryMac.IsPinned"
    private let dockIconKey = "EveryMac.ShowDockIcon"
    private let hotKeyKey = "EveryMac.HotKeyEnabled"

    @Published public var isPinned: Bool {
        didSet { defaults.set(isPinned, forKey: pinnedKey) }
    }

    @Published public var showDockIcon: Bool {
        didSet { defaults.set(showDockIcon, forKey: dockIconKey) }
    }

    @Published public var hotKeyEnabled: Bool {
        didSet { defaults.set(hotKeyEnabled, forKey: hotKeyKey) }
    }

    @Published public var indexConfiguration: IndexConfiguration {
        didSet { saveConfiguration() }
    }

    private init() {
        self.isPinned = defaults.object(forKey: pinnedKey) as? Bool ?? true
        self.showDockIcon = defaults.object(forKey: dockIconKey) as? Bool ?? true
        self.hotKeyEnabled = defaults.object(forKey: hotKeyKey) as? Bool ?? true

        if let data = defaults.data(forKey: configKey),
           var decoded = try? JSONDecoder().decode(IndexConfiguration.self, from: data) {
            if !defaults.bool(forKey: configMigrationKey) {
                var existingPrefixes = Set(decoded.excludedPathPrefixes)
                for prefix in IndexConfiguration.defaultExcludedPathPrefixes() where existingPrefixes.insert(prefix).inserted {
                    decoded.excludedPathPrefixes.append(prefix)
                }
                var existingNames = Set(decoded.excludedDirectoryNames)
                for name in IndexConfiguration.defaultExcludedDirectoryNames where existingNames.insert(name).inserted {
                    decoded.excludedDirectoryNames.append(name)
                }
                defaults.set(true, forKey: configMigrationKey)
                self.indexConfiguration = decoded
                saveConfiguration()
            } else {
                self.indexConfiguration = decoded
            }
        } else {
            defaults.set(true, forKey: configMigrationKey)
            self.indexConfiguration = IndexConfiguration.default()
        }
    }

    public func resetConfigurationToDefault() {
        indexConfiguration = IndexConfiguration.default()
    }

    private func saveConfiguration() {
        if let data = try? JSONEncoder().encode(indexConfiguration) {
            defaults.set(data, forKey: configKey)
        }
    }
}
