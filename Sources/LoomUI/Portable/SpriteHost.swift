import Foundation
import LoomCore

protocol SpriteEmitter: AnyObject {
    var particleBirthRate: CGFloat { get set }
    var particleLifetime: CGFloat { get }
    var numParticlesToEmit: Int { get set }
    func resetSimulation()
}

struct SpriteScene {
    fileprivate var look: SpriteLook?
    fileprivate var origin = SpritePlace()
    fileprivate var playback = LoomSpritePlayback()
}

protocol SpriteHost: AnyObject {
    associatedtype Emitter: SpriteEmitter
    init(frame: CGRect)
    var frame: CGRect { get set }
    var bounds: CGRect { get }
    var isHidden: Bool { get }
    var isPaused: Bool { get set }
    var sprite: SpriteScene { get set }
    var emitterNode: Emitter? { get }
    func present(_ emitter: Emitter?, field: LoomSpriteFieldPlan?)
    func place(at point: CGPoint)
    func removeFromSuperview()
}

extension SpriteHost {
    func refreshPause(visible: Bool) {
        let paused = !visible || isHidden || bounds.isEmpty
        if isPaused != paused { isPaused = paused }
    }

    func place() {
        place(at: sprite.origin.position(in: bounds.size))
    }

    func configure(_ particles: SpriteParticles, isDark: Bool, limit: SpriteLimit,
                   color: (ColorRef?) -> [CGFloat], load: (String) -> Emitter?, draw: (SpriteParticles) -> Emitter) {
        let look = SpriteLook(options: LoomSurfaceValues.unplaced(particles.options), image: particles.image,
                              isDark: isDark, colors: particles.shownColors.map(color))
        if sprite.look != look {
            sprite.look = look
            sprite.playback = LoomSpritePlayback()
            let emitter = particles.isFile ? load(particles.image) : draw(particles)
            if let emitter {
                emitter.particleBirthRate = limit.birthRate(emitter.particleBirthRate, lifetime: emitter.particleLifetime)
                emitter.numParticlesToEmit = limit.count(emitter.numParticlesToEmit)
                sprite.playback.birthRate = emitter.particleBirthRate
            }
            present(emitter, field: emitter == nil ? nil : LoomSpriteFieldPlan(particles.options))
        }
        sprite.origin = particles.place
        place()
        guard let emitter = emitterNode,
              let change = sprite.playback.update(particles.options, particleCount: emitter.numParticlesToEmit, archived: particles.isFile)
        else { return }
        if change.reset { emitter.resetSimulation() }
        emitter.particleBirthRate = change.birthRate
    }

    static func sync(_ sprites: [ObjectIdentifier: Element], in views: inout [ObjectIdentifier: Self],
                     frame: (Element) -> CGRect?, attach: (Self) -> Void, configure: (Self, Element) -> Void) {
        var live = Set<ObjectIdentifier>()
        for (id, element) in sprites {
            guard !element.style.hidden, let rect = frame(element) else { continue }
            live.insert(id)
            let view: Self
            if let existing = views[id] {
                view = existing
            } else {
                view = Self(frame: rect)
                views[id] = view
                attach(view)
            }
            if view.frame != rect { view.frame = rect }
            configure(view, element)
        }
        for (id, view) in views where !live.contains(id) {
            view.present(nil, field: nil)
            view.removeFromSuperview()
            views[id] = nil
        }
    }
}
