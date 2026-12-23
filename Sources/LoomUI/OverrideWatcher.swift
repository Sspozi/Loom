import Foundation
import LoomCore

public final class LoomOverrideWatcher {
    public final class Subscription {
        fileprivate weak var watcher: LoomOverrideWatcher?
        fileprivate let id: String
        fileprivate let handler: () -> Void

        fileprivate init(watcher: LoomOverrideWatcher, id: String, handler: @escaping () -> Void) {
            self.watcher = watcher
            self.id = id
            self.handler = handler
        }

        deinit { watcher?.remove(self) }
    }

    private static let registryLock = NSLock()
    private static var registry: [String: LoomOverrideWatcher] = [:]

    public static func shared(_ directory: URL) -> LoomOverrideWatcher {
        registryLock.lock()
        defer { registryLock.unlock() }
        let key = directory.standardizedFileURL.path
        if let watcher = registry[key] { return watcher }
        let watcher = LoomOverrideWatcher(directory: directory)
        registry[key] = watcher
        return watcher
    }

    public let directory: URL
    public let cache = LoomOverrideCompileCache()
    public let userPrelude = LoomUserPrelude()
    public var coalescing: TimeInterval = LoomOverrideFileRules.defaultCoalescing

    private let queue = DispatchQueue(label: "loom.overrides", qos: .utility)
    private let lock = NSLock()
    private var subscriptions: [ObjectIdentifier: (id: String, handler: () -> Void)] = [:]
    private var started = false
    private var source: DispatchSourceFileSystemObject?
    private var fileSources: [String: (inode: UInt64, source: DispatchSourceFileSystemObject)] = [:]
    private var pending: DispatchWorkItem?
    private var snapshot = LoomOverrideSnapshotTracker()
    private var warm: ((String) -> Void)?
    private var scanCount = 0

    init(directory: URL) {
        self.directory = directory
        userPrelude.deliver = { [weak self] ids in
            guard let self else { return }
            notify(ids.intersection(subscribedIDs))
        }
        userPrelude.subscribedIDs = { [weak self] in self?.subscribedIDs ?? [] }
    }

    public var scans: Int {
        queue.sync { scanCount }
    }

    public func start(warm: @escaping (String) -> Void) {
        lock.lock()
        let first = !started
        started = true
        lock.unlock()
        guard first else { return }
        queue.async { [self] in
            self.warm = warm
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let fd = open(directory.path, O_EVTONLY)
            guard fd >= 0 else { return }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend, .attrib], queue: queue)
            source.setEventHandler { [weak self] in self?.schedule() }
            source.setCancelHandler { close(fd) }
            self.source = source
            source.resume()
            let changed = scan()
            for id in LoomOverrideSnapshotTracker.warmIDs(changed) { warm(id) }
            deliver(changed)
        }
    }

    func stop() {
        LoomOverrideWatcher.registryLock.lock()
        LoomOverrideWatcher.registry[directory.standardizedFileURL.path] = nil
        LoomOverrideWatcher.registryLock.unlock()
        queue.sync {
            pending?.cancel()
            pending = nil
            source?.cancel()
            source = nil
            for (_, file) in fileSources { file.source.cancel() }
            fileSources = [:]
        }
    }

    public func subscribe(id: String, _ handler: @escaping () -> Void) -> Subscription {
        let subscription = Subscription(watcher: self, id: id, handler: handler)
        lock.lock()
        subscriptions[ObjectIdentifier(subscription)] = (id, handler)
        lock.unlock()
        return subscription
    }

    public var subscriberCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return subscriptions.count
    }

    public var subscribedIDs: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return Set(subscriptions.values.map { $0.id })
    }

    private var revision = LoomOverrideRevisionTracker()

    public func reloadAll() {
        precondition(Thread.isMainThread)
        lock.lock()
        revision.reload()
        let targets = Array(subscriptions.values)
        lock.unlock()
        for target in targets { target.handler() }
    }

    public func observe<T>(id: String, prepare: @escaping () -> T, apply: @escaping (T) -> Void) -> Subscription {
        subscribe(id: id) { [weak self] in
            guard let self else { return }
            if Thread.isMainThread { return apply(prepare()) }
            lock.lock()
            let version = revision.current
            lock.unlock()
            let result = prepare()
            DispatchQueue.main.async { [weak self] in
                if self?.revision.isLatest(version) == true { apply(result) }
            }
        }
    }

    public func notify(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        queue.async { [self] in
            lock.lock()
            let subscribed = Set(subscriptions.values.map { $0.id })
            lock.unlock()
            let dependents = LoomScreenResolver.moduleDependents(ids, among: subscribed.subtracting(ids))
            lock.lock()
            let targets = subscriptions.values.filter { ids.contains($0.id) || dependents.contains($0.id) }
            lock.unlock()
            for target in targets { target.handler() }
        }
    }

    fileprivate func remove(_ subscription: Subscription) {
        lock.lock()
        subscriptions[ObjectIdentifier(subscription)] = nil
        lock.unlock()
    }

    public func flush() {
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            pending?.cancel()
            pending = nil
            deliver(scan())
            done.signal()
        }
        done.wait()
    }

    private func schedule() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            self.deliver(self.scan())
        }
        pending = work
        queue.asyncAfter(deadline: .now() + coalescing, execute: work)
    }

    private func scan() -> Set<String> {
        scanCount += 1
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        var next: [String: Data] = [:]
        for name in names where LoomOverrideWatcher.screenId(ofFile: name) != nil {
            if let data = FileManager.default.contents(atPath: directory.appendingPathComponent(name).path) {
                next[name] = data
            }
        }
        let changed = snapshot.changed(next: next)
        if source != nil { watchFiles(Set(next.keys)) }
        return changed
    }

    private func watchFiles(_ names: Set<String>) {
        for (name, file) in fileSources where !names.contains(name) {
            file.source.cancel()
            fileSources[name] = nil
        }
        for name in names {
            let path = directory.appendingPathComponent(name).path
            var info = stat()
            guard stat(path, &info) == 0 else { continue }
            let inode = UInt64(info.st_ino)
            if let file = fileSources[name] {
                if file.inode == inode { continue }
                file.source.cancel()
                fileSources[name] = nil
            }
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .attrib], queue: queue)
            source.setEventHandler { [weak self] in self?.schedule() }
            source.setCancelHandler { close(fd) }
            fileSources[name] = (inode, source)
            source.resume()
        }
    }

    private func deliver(_ changed: Set<String>) {
        guard !changed.isEmpty else { return }
        if changed.contains("components") { userPrelude.componentsChanged() }
        lock.lock()
        let subscribed = Set(subscriptions.values.map { $0.id })
        lock.unlock()
        let dependents = LoomScreenResolver.moduleDependents(changed, among: subscribed.subtracting(changed))
        lock.lock()
        let all = changed.contains("components")
        let targets = subscriptions.values.filter { all || changed.contains($0.id) || dependents.contains($0.id) }
        lock.unlock()
        if let warm {
            let ids = Set(targets.map { $0.id })
            for id in ids { warm(id) }
        }
        for target in targets { target.handler() }
    }
}

extension LoomOverrideWatcher {
    public static func isTemplate(_ name: String) -> Bool { LoomOverrideFileRules.isTemplate(name) }
    public static func screenId(ofFile name: String) -> String? { LoomOverrideFileRules.screenId(ofFile: name) }
}
