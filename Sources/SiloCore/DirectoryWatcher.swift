import CoreServices
import Foundation

/// Watches a single directory for external filesystem changes using macOS FSEvents.
@MainActor
public final class DirectoryWatcher {
    nonisolated(unsafe) private var streamRef: FSEventStreamRef?
    private let queue = DispatchQueue(label: "net.joostory.silo-swift.directory-watcher", qos: .utility)
    private var onChange: (() -> Void)?
    private var debounceWorkItem: DispatchWorkItem?
    private var watchedURL: URL?

    public init() {}

    deinit {
        if let streamRef {
            FSEventStreamStop(streamRef)
            FSEventStreamInvalidate(streamRef)
            FSEventStreamRelease(streamRef)
        }
    }

    public func watch(directory: URL, onChange: @escaping @MainActor () -> Void) {
        let stdURL = directory.standardizedFileURL
        if watchedURL == stdURL, streamRef != nil {
            self.onChange = onChange
            return
        }

        stop()
        self.watchedURL = stdURL
        self.onChange = onChange

        let pathsToWatch = [stdURL.path] as CFArray
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, clientCallBackInfo, _, _, _, _ in
            guard let info = clientCallBackInfo else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            Task { @MainActor in
                watcher.scheduleNotification()
            }
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagNoDefer
        )

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.2,
            flags
        ) else {
            return
        }

        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.streamRef = stream
    }

    public func stop() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        if let streamRef {
            FSEventStreamStop(streamRef)
            FSEventStreamInvalidate(streamRef)
            FSEventStreamRelease(streamRef)
            self.streamRef = nil
        }
        watchedURL = nil
        onChange = nil
    }

    private func scheduleNotification() {
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.onChange?()
            }
        }
        debounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }
}
