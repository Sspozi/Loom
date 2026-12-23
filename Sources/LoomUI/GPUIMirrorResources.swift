#if (DEBUG || LOOM_BENCH) && os(macOS)
import Foundation
import LoomCore
import LoomGeometry

struct GPUIPictureWork: Equatable {
    var count = 0
    var bytes = 0
    var seconds = 0.0

    mutating func add(_ size: Int, since started: Double) {
        count += 1
        bytes += size
        seconds += LoomHostClock.now - started
    }
}

final class GPUIMirrorResources {
    struct Work: Equatable {
        var readbacks = GPUIPictureWork()
        var conversions = GPUIPictureWork()
    }

    struct Shown {
        var resource: GPUIResource
        var size: CGSize
        var opaque: Bool
    }

    private enum Key: Hashable {
        case object(ObjectIdentifier)
        case named(GPUIPictureNames.Name)

        static func of(_ image: CGImage) -> Key { GPUIPictureNames.of(image).map(Key.named) ?? .object(ObjectIdentifier(image)) }
    }

    private final class Entry {
        private(set) var owner: AnyObject?
        private weak var resting: AnyObject?
        var resource = GPUIResource(handle: 0)
        var size: CGSize
        var opaque: Bool
        var lastFrame: UInt64 = 0
        var registered = false
        var converting = false
        var firstFrame: UInt64?
        var named = false
        var animates = false
        var looped = false
        var pixels: NSData?
        var preparedAs: Key?

        init(owner: AnyObject?, size: CGSize, opaque: Bool) {
            self.owner = owner
            self.size = size
            self.opaque = opaque
        }

        var bytes: Int { Int(size.width * size.height) * 4 }
        var use: GPUIPictureUse {
            GPUIPictureUse(bytes: bytes, firstFrame: firstFrame, lastFrame: lastFrame, registered: registered, animates: animates, looped: looped, named: named)
        }
        var image: AnyObject? { owner ?? resting }

        func restsAlive() -> Bool {
            if let owner { resting = owner }
            owner = nil
            return resting != nil
        }

        func wake(for object: AnyObject) -> Bool {
            if owner === object || named { return true }
            guard owner == nil, resting === object else { return false }
            owner = object
            resting = nil
            return true
        }
    }

    private final class Conversion {
        let entry: Entry
        let resource: GPUIResource
        let image: CGImage
        private var upload: GPUIImageUpload?
        private let lock = NSLock()
        private var isClaimed = false
        fileprivate var batch: Batch?

        init(entry: Entry, image: CGImage) {
            self.entry = entry
            resource = entry.resource
            self.image = image
        }

        private func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !isClaimed else { return false }
            isClaimed = true
            return true
        }

        func run() {
            guard claim() else { return }
            upload = GPUIMirrorResources.convert(image, resource: resource)
            batch?.finished(self)
        }

        func finish() -> GPUIImageUpload? {
            run()
            batch?.wait(for: self)
            return upload
        }
    }

    private final class Batch {
        private let done = NSCondition()
        private var ended: Set<ObjectIdentifier> = []
        private var jobs: [Conversion] = []
        private var weight = 0
        var isEmpty: Bool { jobs.isEmpty }
        var isFull: Bool { weight >= GPUIMirrorResources.batchPixels }

        func add(_ job: Conversion) {
            jobs.append(job)
            weight += job.image.width * job.image.height + GPUIMirrorResources.imagePixels
        }

        func start(on queue: DispatchQueue) {
            guard !jobs.isEmpty else { return }
            let started = jobs
            jobs = []
            for job in started { job.batch = self }
            queue.async { for job in started { job.run() } }
        }

        func finished(_ job: Conversion) {
            done.lock()
            ended.insert(ObjectIdentifier(job))
            done.broadcast()
            done.unlock()
        }

        func wait(for job: Conversion) {
            done.lock()
            while !ended.contains(ObjectIdentifier(job)) { done.wait() }
            done.unlock()
        }
    }

    static let maximumSide = GPUIRasterSize.maximumSide
    static let maximumPixels = GPUIRasterSize.maximumPixels
    static let maximumCommands = 100_000
    static let spareBytes = GPUIPictureLifetime.spareBytes
    static let loopBytes = GPUIPictureLifetime.loopBytes
    static let loopFrames = GPUIPictureLifetime.loopFrames
    static let loopSweep = GPUIPictureLifetime.loopSweep
    static let quickFrames: UInt64 = 16
    static let spareGlyphs = 2048
    static let batchPixels = 16_384
    static let imagePixels = 4096
    static let gatheredFrames: UInt64 = 4
    private static let queue = DispatchQueue(label: "loom.gpui.mirror.images", qos: .userInteractive)
    private static let workers = DispatchQueue(label: "loom.gpui.mirror.conversions", qos: .userInteractive, attributes: .concurrent)
    private static var serial: UInt64 = 0
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    var asynchronousPixels = 2_000_000
    private(set) var uploads = 0
    private(set) var work = Work()
    private(set) var fallbacks: [String: Int] = [:]
    private var frame: UInt64 = 0
    private var epoch = 0
    private var images: [Key: Entry] = [:]
    private var loops: [Key: Entry] = [:]
    private var lifetime = GPUIPictureLifetime()
    private var paths: [ObjectIdentifier: Entry] = [:]
    private var prepared: [Key: Conversion] = [:]
    private var slots = GPUIHandleSlots<Entry>()
    private var conversions: [Conversion] = []
    private var needed = Batch()
    private var ahead = Batch()
    private var ready: [(Entry, GPUIImageUpload)] = []
    private var newPaths: [(GPUIResource, [GPUIPathCommand])] = []
    private var outdated: [GPUIResource] = []
    private var texts: [ObjectIdentifier: Entry] = [:]
    private var glyphs: [ObjectIdentifier: (glyph: GPUIGlyph, uses: Int)] = [:]
    private var newTexts: [(GPUIText, GPUIResource)] = []
    private var newGlyphs: [GPUIGlyph] = []

    var textCount: Int { texts.count }
    var glyphCount: Int { glyphs.count }

    var imageCount: Int { images.count + loops.count + prepared.count }
    var pathCount: Int { paths.count }
    private(set) var hasPendingWork = false

    static func makeHandle() -> GPUIResource {
        serial += 1
        return GPUIResource(handle: GPUIHandle.make(serial))
    }

    private func install(_ entry: Entry) {
        Self.serial += 1
        entry.resource.handle = slots.insert(entry, serial: Self.serial)
        entry.lastFrame = frame
    }

    private func installed(_ resource: GPUIResource) -> Entry? { slots.find(resource.handle) }

    private func remove(_ entry: Entry) { slots.remove(entry.resource.handle) }

    func reset() {
        epoch += 1
        images.removeAll()
        paths.removeAll()
        prepared.removeAll()
        slots.removeAll()
        conversions.removeAll()
        needed = Batch()
        ahead = Batch()
        ready.removeAll()
        newPaths.removeAll()
        texts.removeAll()
        glyphs.removeAll()
        newTexts.removeAll()
        newGlyphs.removeAll()
        outdated.removeAll()
        loops.removeAll()
        lifetime = GPUIPictureLifetime()
    }

    func text(_ text: GPUIText) -> GPUIResource {
        let key = ObjectIdentifier(text)
        if let entry = texts[key] {
            entry.lastFrame = frame
            return entry.resource
        }
        let entry = Entry(owner: text, size: .zero, opaque: false)
        install(entry)
        texts[key] = entry
        for glyph in text.glyphs {
            if (glyphs[ObjectIdentifier(glyph)]?.uses += 1) == nil {
                glyphs[ObjectIdentifier(glyph)] = (glyph, 1)
                newGlyphs.append(glyph)
            }
        }
        newTexts.append((text, entry.resource))
        return entry.resource
    }

    private func releaseTexts(in sink: GPUIDisplaySink) -> Bool {
        var waiting = false
        var released = false
        for (key, entry) in texts where entry.lastFrame != frame {
            if GPUIPictureLifetime.waits(since: entry.lastFrame, at: frame) {
                waiting = true
                continue
            }
            texts[key] = nil
            remove(entry)
            released = true
            sink.release(text: entry.resource)
            for glyph in (entry.owner as? GPUIText)?.glyphs ?? [] {
                let key = ObjectIdentifier(glyph)
                glyphs[key]?.uses -= 1
                if !glyph.reusable, glyphs[key]?.uses == 0 {
                    glyphs[key] = nil
                    sink.release(glyph: glyph.resource)
                }
            }
        }
        if released, glyphs.count > Self.spareGlyphs {
            for (key, entry) in glyphs where entry.uses == 0 {
                glyphs[key] = nil
                sink.release(glyph: entry.glyph.resource)
            }
        }
        return waiting
    }

    func beginFrame() { frame += 1 }

    func contents(_ contents: GPUILayerContents, of state: GPUILayerState) -> Shown? {
        guard let image = contents.image else { return raster(contents, of: state) }
        var shown = state.shownImage.flatMap(installed), pending = state.pendingImage.flatMap(installed)
        if let ended = pending, !ended.converting { (shown, pending) = (ended, nil) }
        if shown?.owner === image {
            pending = nil
        } else if let entry = entry(for: image, from: state.layer.mirrorSource, makes: pending == nil || image.width * image.height <= asynchronousPixels) {
            if let shown, shown !== entry, let first = shown.firstFrame, frame - first < Self.quickFrames { entry.animates = true }
            if entry.converting { pending = entry } else { (shown, pending) = (entry, nil) }
        }
        shown?.lastFrame = frame
        pending?.lastFrame = frame
        state.shownImage = shown?.resource
        state.pendingImage = pending?.resource
        return shown.flatMap(self.shown)
    }

    func picture(_ image: CGImage, from source: @autoclosure () -> String) -> Shown? { entry(for: image, from: source(), makes: true).flatMap(shown) }

    func keep(_ item: GPUIItem) {
        switch item {
        case let .image(image): slots.occupant(image.resource.handle)?.lastFrame = frame
        case let .path(path): slots.occupant(path.resource.handle)?.lastFrame = frame
        case let .text(text): slots.occupant(text.resource.handle)?.lastFrame = frame
        default: break
        }
    }

    private func known(_ key: Key, _ object: AnyObject) -> Entry? {
        if let entry = loops.removeValue(forKey: key) { images[key] = entry }
        guard let entry = images[key] else { return nil }
        if entry.wake(for: object) { return entry }
        images[key] = nil
        forget(entry)
        remove(entry)
        if entry.registered { outdated.append(entry.resource) }
        return nil
    }

    private func forget(_ entry: Entry) {
        guard entry.looped else { return }
        entry.looped = false
        lifetime.forgetLoop(entry.bytes)
    }

    private func sweepLoops(in sink: GPUIDisplaySink) {
        guard GPUIPictureLifetime.sweepsLoops(at: frame) else { return }
        for (key, entry) in loops where GPUIPictureLifetime.endsLoop(entry.use, at: frame, isAlive: entry.image != nil) {
            loops[key] = nil
            forget(entry)
            remove(entry)
            sink.release(image: entry.resource)
        }
    }

    private func entry(for image: CGImage, from source: @autoclosure () -> String, makes: Bool) -> Entry? {
        let key = Key.of(image)
        if let entry = known(key, image) {
            entry.lastFrame = frame
            return entry
        }
        if let conversion = prepared.removeValue(forKey: key) {
            let entry = conversion.entry
            entry.preparedAs = nil
            entry.lastFrame = frame
            images[key] = entry
            conversions.append(conversion)
            entry.firstFrame = frame
            return entry
        }
        guard makes, let entry = makeEntry(image, as: key) else { return nil }
        images[key] = entry
        entry.firstFrame = frame
        if GPUIFrameLog.enabled { fallbacks[source(), default: 0] += 1 }
        convertLater(entry, image, as: key)
        return entry
    }

    @discardableResult
    func prepare(_ image: CGImage, replacing old: GPUIResource? = nil) -> GPUIResource? {
        let key = Key.of(image)
        if let conversion = prepared[key] { return conversion.entry.resource }
        if let entry = old.flatMap(installed), let last = entry.preparedAs {
            prepared[last] = nil
            remove(entry)
        }
        guard image.width * image.height <= asynchronousPixels, known(key, image) == nil, let entry = makeEntry(image, as: key) else { return nil }
        entry.preparedAs = key
        let conversion = Conversion(entry: entry, image: image)
        prepared[key] = conversion
        ahead.add(conversion)
        if ahead.isFull { startAhead() }
        return entry.resource
    }

    private func startAhead() {
        guard !ahead.isEmpty else { return }
        ahead.start(on: Self.workers)
        ahead = Batch()
    }

    private func makeEntry(_ image: CGImage, as key: Key) -> Entry? {
        guard image.width > 0, image.height > 0 else { return nil }
        let opaque: Bool
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: opaque = !image.isMask
        default: opaque = false
        }
        let entry = Entry(owner: image, size: CGSize(width: image.width, height: image.height), opaque: opaque)
        if case .named = key { entry.named = true }
        install(entry)
        return entry
    }

    func path(_ path: CGPath) -> GPUIResource {
        let key = ObjectIdentifier(path)
        if let entry = paths[key] {
            entry.lastFrame = frame
            return entry.resource
        }
        let entry = Entry(owner: path, size: .zero, opaque: false)
        install(entry)
        paths[key] = entry
        newPaths.append((entry.resource, Self.commands(path)))
        return entry.resource
    }

    static func commands(_ path: CGPath) -> [GPUIPathCommand] {
        var commands: [GPUIPathCommand] = []
        path.applyWithBlock { element in
            guard commands.count < maximumCommands else { return }
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint: commands.append(.init(verb: .move, first: points[0]))
            case .addLineToPoint: commands.append(.init(verb: .line, first: points[0]))
            case .addQuadCurveToPoint: commands.append(.init(verb: .quadratic, first: points[0], second: points[1]))
            case .addCurveToPoint: commands.append(.init(verb: .cubic, first: points[0], second: points[1], third: points[2]))
            case .closeSubpath: commands.append(.init(verb: .close))
            @unknown default: break
            }
        }
        return commands
    }

    private func shown(_ entry: Entry) -> Shown? {
        if entry.converting { return nil }
        return Shown(resource: entry.resource, size: entry.size, opaque: entry.opaque)
    }

    private func raster(_ contents: GPUILayerContents, of state: GPUILayerState) -> Shown? {
        let layer = state.layer
        let object = contents.value, key = Key.object(ObjectIdentifier(object))
        let surface = contents.surface
        let known = known(key, object)
        let imageSize = contents.imageSize
        let redrawsInPlace = surface == nil && imageSize == nil
        let isNew = redrawsInPlace && !contents.isRastered
        let generation = surface?.generation ?? (known?.resource.generation ?? 0) + (isNew || known == nil ? 1 : 0)
        contents.isRastered = true
        if let known, known.resource.generation == generation {
            known.lastFrame = frame
            return shown(known)
        }
        let started = LoomHostClock.now
        let points = surface?.pixels ?? imageSize ?? layer.bounds.size
        guard let raster = GPUIRasterSize(readback: points, scale: surface == nil ? layer.contentsScale : 1) else { return nil }
        let width = raster.width, height = raster.height
        let size = CGSize(width: width, height: height)
        guard let context = Self.context(width, height) else { return nil }
        contents.render(in: context, size: size)
        guard let data = context.makeImage()?.dataProvider?.data as NSData? else { return nil }
        work.readbacks.add(data.length, since: started)
        let entry = known ?? Entry(owner: object, size: size, opaque: false)
        if known == nil {
            install(entry)
            images[key] = entry
        }
        entry.lastFrame = frame
        if redrawsInPlace, entry.size == size, entry.pixels == data { return shown(entry) }
        entry.resource.generation = generation
        entry.size = size
        entry.pixels = redrawsInPlace ? data : nil
        ready.append((entry, GPUIImageUpload(resource: entry.resource, width: width, height: height, bytesPerRow: width * 4, bgra: data)))
        return shown(entry)
    }

    private static func context(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: sRGB,
                  bitmapInfo: LoomBitmap.bgra)
    }

    private static func stored(_ image: CGImage) -> NSData? {
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32,
              image.bitmapInfo.rawValue == LoomBitmap.bgra || GPUIDisplayImages.isFilled(image),
              image.decode == nil, !image.isMask, image.colorSpace == sRGB,
              max(image.width, image.height) <= maximumSide, image.width * image.height <= maximumPixels,
              let data = image.dataProvider?.data as NSData?, data.length == image.bytesPerRow * image.height else { return nil }
        return data.mutableCopy() as? NSData
    }

    private static func convert(_ image: CGImage, resource: GPUIResource) -> GPUIImageUpload? {
        if let data = stored(image) {
            return GPUIImageUpload(resource: resource, width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, bgra: data)
        }
        let raster = GPUIRasterSize(width: image.width, height: image.height)
        let width = raster.width, height = raster.height
        guard let context = context(width, height) else { return nil }
        context.interpolationQuality = raster.fit < 1 ? .high : .none
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let length = width * height * 4
        guard let data = context.makeImage()?.dataProvider?.data as NSData?, data.length >= length else { return nil }
        let pixels = data.length == length ? data : data.subdata(with: NSRange(location: 0, length: length)) as NSData
        return GPUIImageUpload(resource: resource, width: width, height: height, bytesPerRow: width * 4, bgra: pixels)
    }

    private func convertLater(_ entry: Entry, _ image: CGImage, as key: Key) {
        let conversion = Conversion(entry: entry, image: image)
        guard image.width * image.height > asynchronousPixels else {
            conversions.append(conversion)
            needed.add(conversion)
            guard needed.isFull else { return }
            needed.start(on: Self.workers)
            needed = Batch()
            return
        }
        entry.converting = true
        let epoch = epoch
        Self.queue.async { [weak self] in
            let upload = conversion.finish()
            DispatchQueue.main.async {
                guard let self, self.epoch == epoch else { return }
                entry.converting = false
                guard self.images[key] === entry else { return }
                if let upload { self.ready.append((entry, upload)) }
            }
        }
    }

    func register(in sink: GPUIDisplaySink) {
        if frame % Self.gatheredFrames == 0 { startAhead() }
        if !needed.isEmpty { needed = Batch() }
        if !conversions.isEmpty {
            let started = LoomHostClock.now
            for job in conversions.reversed() { job.run() }
            var converted = 0
            for job in conversions {
                guard let upload = job.finish() else { continue }
                converted += upload.bgra.length
                ready.append((job.entry, upload))
            }
            work.conversions.count += conversions.count - 1
            conversions.removeAll(keepingCapacity: true)
            work.conversions.add(converted, since: started)
        }
        for (entry, upload) in ready {
            entry.registered = true
            uploads += 1
            sink.register(upload)
        }
        ready.removeAll(keepingCapacity: true)
        for (resource, commands) in newPaths { sink.register(path: resource, commands: commands) }
        newPaths.removeAll(keepingCapacity: true)
        for glyph in newGlyphs { sink.register(glyph: glyph) }
        newGlyphs.removeAll(keepingCapacity: true)
        for (text, resource) in newTexts { sink.register(text: text, as: resource) }
        newTexts.removeAll(keepingCapacity: true)
    }

    func release(in sink: GPUIDisplaySink) {
        var waiting = releaseTexts(in: sink)
        for resource in outdated { sink.release(image: resource) }
        outdated.removeAll(keepingCapacity: true)
        var spare: [(key: Key, use: GPUIPictureUse)] = []
        func drop(_ key: Key, _ entry: Entry) {
            images[key] = nil
            forget(entry)
            remove(entry)
            if entry.registered { sink.release(image: entry.resource) }
        }
        sweepLoops(in: sink)
        for (key, entry) in images where entry.lastFrame != frame {
            let use = entry.use
            switch lifetime.fate(of: use, at: frame, restsAlive: entry.restsAlive) {
            case .waits: waiting = true
            case .repeats:
                entry.looped = true
                images[key] = nil
                loops[key] = entry
            case .rests: spare.append((key, use))
            case .leaves: drop(key, entry)
            }
        }
        for key in GPUIPictureLifetime.surplus(spare) {
            if let entry = images[key] { drop(key, entry) }
        }
        for (key, entry) in paths where entry.lastFrame != frame {
            if GPUIPictureLifetime.waits(since: entry.lastFrame, at: frame) {
                waiting = true
                continue
            }
            paths[key] = nil
            remove(entry)
            sink.release(path: entry.resource)
        }
        if GPUIPictureLifetime.sweepsPrepared(at: frame) {
            for (key, conversion) in prepared where GPUIPictureLifetime.endsPrepared(since: conversion.entry.lastFrame, at: frame) {
                prepared[key] = nil
                remove(conversion.entry)
            }
        }
        hasPendingWork = waiting || images.values.contains { $0.converting }
    }
}
#endif
