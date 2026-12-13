import Foundation

@MainActor
public final class FavoritesStore {
    public static let defaultStorageKey = "SiloFavoriteFolderPaths"
    public static let didChangeNotification = Notification.Name("SiloFavoritesDidChange")

    private let defaults: UserDefaults
    private let storageKey: String
    public private(set) var urls: [URL]

    public init(defaults: UserDefaults = .standard, storageKey: String = FavoritesStore.defaultStorageKey) {
        self.defaults = defaults
        self.storageKey = storageKey

        if let savedPaths = defaults.stringArray(forKey: storageKey) {
            self.urls = savedPaths
                .map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
                .filter { Self.directoryExists(at: $0) }
        } else {
            self.urls = Self.defaultFavorites()
        }
    }

    public static func defaultFavorites() -> [URL] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.standardizedFileURL
        var result: [URL] = [home]

        for subdir in ["Desktop", "Documents", "Downloads"] {
            let url = home.appendingPathComponent(subdir, isDirectory: true).standardizedFileURL
            if directoryExists(at: url) {
                result.append(url)
            }
        }

        let apps = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if directoryExists(at: apps) {
            result.append(apps)
        }
        return result
    }

    public func contains(_ url: URL) -> Bool {
        let target = url.standardizedFileURL
        return urls.contains { $0.standardizedFileURL == target }
    }

    @discardableResult
    public func add(_ url: URL, at index: Int? = nil) -> Bool {
        let std = url.standardizedFileURL
        guard Self.directoryExists(at: std), !contains(std) else {
            return false
        }
        if let index, index >= 0, index <= urls.count {
            urls.insert(std, at: index)
        } else {
            urls.append(std)
        }
        save()
        return true
    }

    @discardableResult
    public func remove(_ url: URL) -> Bool {
        let target = url.standardizedFileURL
        let before = urls.count
        urls.removeAll { $0.standardizedFileURL == target }
        if urls.count != before {
            save()
            return true
        }
        return false
    }

    @discardableResult
    public func toggle(_ url: URL) -> Bool {
        if contains(url) {
            remove(url)
            return false
        } else {
            add(url)
            return true
        }
    }

    public func move(_ url: URL, to index: Int) {
        let target = url.standardizedFileURL
        guard let oldIndex = urls.firstIndex(where: { $0.standardizedFileURL == target }) else {
            return
        }
        let item = urls.remove(at: oldIndex)
        let clamped = max(0, min(index > oldIndex ? index - 1 : index, urls.count))
        urls.insert(item, at: clamped)
        save()
    }

    private func save() {
        defaults.set(urls.map(\.path), forKey: storageKey)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    private static func directoryExists(at url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}
