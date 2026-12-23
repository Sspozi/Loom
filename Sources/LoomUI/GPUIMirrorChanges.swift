#if (DEBUG || LOOM_BENCH) && os(macOS)
import LoomCoreAnimationCA
import LoomGeometry

final class GPUIMirrorChanges {
    static let shared = GPUIMirrorChanges()
    private let lock = NSLock()
    private var log = GPUIMirrorLog()
    private var installed = false
    private var retimed = 0

    var timing: Int {
        lock.lock()
        defer { lock.unlock() }
        return retimed
    }

    func retime(_ layer: CALayer) {
        lock.lock()
        retimed += 1
        lock.unlock()
        touch(layer, .motion)
    }

    func touch(_ layer: CALayer, _ parts: GPUILayerParts) {
        lock.lock()
        defer { lock.unlock() }
        log.touch(ObjectIdentifier(layer), parts)
    }

    func add(_ reader: AnyObject) {
        install()
        lock.lock()
        defer { lock.unlock() }
        log.add(ObjectIdentifier(reader))
    }

    func remove(_ reader: ObjectIdentifier) {
        lock.lock()
        defer { lock.unlock() }
        log.remove(reader)
    }

    func take(_ reader: AnyObject) -> [GPUIMirrorLog.Change]? {
        lock.lock()
        defer { lock.unlock() }
        return log.take(ObjectIdentifier(reader))
    }

    private func install() {
        guard !installed else { return }
        installed = true
        for (type, original, tracked): (AnyClass, Selector, Selector) in Self.setters {
            guard let a = class_getInstanceMethod(type, original), let b = class_getInstanceMethod(type, tracked) else {
                NSLog("Loom GPUI: %@ has no %@", NSStringFromClass(type), NSStringFromSelector(original))
                continue
            }
            method_exchangeImplementations(a, b)
        }
    }

    private static let setters: [(AnyClass, Selector, Selector)] = [
        (CALayer.self, NSSelectorFromString("setBounds:"), #selector(CALayer.loomMirrorSetBounds(_:))),
        (CALayer.self, NSSelectorFromString("setPosition:"), #selector(CALayer.loomMirrorSetPosition(_:))),
        (CALayer.self, NSSelectorFromString("setZPosition:"), #selector(CALayer.loomMirrorSetZPosition(_:))),
        (CALayer.self, NSSelectorFromString("setAnchorPoint:"), #selector(CALayer.loomMirrorSetAnchorPoint(_:))),
        (CALayer.self, NSSelectorFromString("setAnchorPointZ:"), #selector(CALayer.loomMirrorSetAnchorPointZ(_:))),
        (CALayer.self, NSSelectorFromString("setTransform:"), #selector(CALayer.loomMirrorSetTransform(_:))),
        (CALayer.self, NSSelectorFromString("setFrame:"), #selector(CALayer.loomMirrorSetFrame(_:))),
        (CALayer.self, NSSelectorFromString("setHidden:"), #selector(CALayer.loomMirrorSetHidden(_:))),
        (CALayer.self, NSSelectorFromString("setDoubleSided:"), #selector(CALayer.loomMirrorSetDoubleSided(_:))),
        (CALayer.self, NSSelectorFromString("setGeometryFlipped:"), #selector(CALayer.loomMirrorSetGeometryFlipped(_:))),
        (CALayer.self, NSSelectorFromString("setSublayers:"), #selector(CALayer.loomMirrorSetSublayers(_:))),
        (CALayer.self, NSSelectorFromString("setSublayerTransform:"), #selector(CALayer.loomMirrorSetSublayerTransform(_:))),
        (CALayer.self, NSSelectorFromString("setMask:"), #selector(CALayer.loomMirrorSetMask(_:))),
        (CALayer.self, NSSelectorFromString("setMasksToBounds:"), #selector(CALayer.loomMirrorSetMasksToBounds(_:))),
        (CALayer.self, NSSelectorFromString("setContents:"), #selector(CALayer.loomMirrorSetContents(_:))),
        (CALayer.self, NSSelectorFromString("setContentsRect:"), #selector(CALayer.loomMirrorSetContentsRect(_:))),
        (CALayer.self, NSSelectorFromString("setContentsGravity:"), #selector(CALayer.loomMirrorSetContentsGravity(_:))),
        (CALayer.self, NSSelectorFromString("setContentsScale:"), #selector(CALayer.loomMirrorSetContentsScale(_:))),
        (CALayer.self, NSSelectorFromString("setContentsCenter:"), #selector(CALayer.loomMirrorSetContentsCenter(_:))),
        (CALayer.self, NSSelectorFromString("setBackgroundColor:"), #selector(CALayer.loomMirrorSetBackgroundColor(_:))),
        (CALayer.self, NSSelectorFromString("setCornerRadius:"), #selector(CALayer.loomMirrorSetCornerRadius(_:))),
        (CALayer.self, NSSelectorFromString("setMaskedCorners:"), #selector(CALayer.loomMirrorSetMaskedCorners(_:))),
        (CALayer.self, NSSelectorFromString("setCornerCurve:"), #selector(CALayer.loomMirrorSetCornerCurve(_:))),
        (CALayer.self, NSSelectorFromString("setBorderWidth:"), #selector(CALayer.loomMirrorSetBorderWidth(_:))),
        (CALayer.self, NSSelectorFromString("setBorderColor:"), #selector(CALayer.loomMirrorSetBorderColor(_:))),
        (CALayer.self, NSSelectorFromString("setOpacity:"), #selector(CALayer.loomMirrorSetOpacity(_:))),
        (CALayer.self, NSSelectorFromString("setSpeed:"), #selector(CALayer.loomMirrorSetSpeed(_:))),
        (CALayer.self, NSSelectorFromString("setTimeOffset:"), #selector(CALayer.loomMirrorSetTimeOffset(_:))),
        (CALayer.self, NSSelectorFromString("setBeginTime:"), #selector(CALayer.loomMirrorSetBeginTime(_:))),
        (CALayer.self, NSSelectorFromString("setCompositingFilter:"), #selector(CALayer.loomMirrorSetCompositingFilter(_:))),
        (CALayer.self, NSSelectorFromString("setFilters:"), #selector(CALayer.loomMirrorSetFilters(_:))),
        (CALayer.self, NSSelectorFromString("setBackgroundFilters:"), #selector(CALayer.loomMirrorSetBackgroundFilters(_:))),
        (CALayer.self, NSSelectorFromString("setShadowColor:"), #selector(CALayer.loomMirrorSetShadowColor(_:))),
        (CALayer.self, NSSelectorFromString("setShadowOpacity:"), #selector(CALayer.loomMirrorSetShadowOpacity(_:))),
        (CALayer.self, NSSelectorFromString("setShadowOffset:"), #selector(CALayer.loomMirrorSetShadowOffset(_:))),
        (CALayer.self, NSSelectorFromString("setShadowRadius:"), #selector(CALayer.loomMirrorSetShadowRadius(_:))),
        (CALayer.self, NSSelectorFromString("setShadowPath:"), #selector(CALayer.loomMirrorSetShadowPath(_:))),
        (CALayer.self, NSSelectorFromString("setDelegate:"), #selector(CALayer.loomMirrorSetDelegate(_:))),
        (CALayer.self, NSSelectorFromString("addSublayer:"), #selector(CALayer.loomMirrorAdd(_:))),
        (CALayer.self, NSSelectorFromString("insertSublayer:atIndex:"), #selector(CALayer.loomMirrorInsert(_:at:))),
        (CALayer.self, NSSelectorFromString("insertSublayer:below:"), #selector(CALayer.loomMirrorInsert(_:below:))),
        (CALayer.self, NSSelectorFromString("insertSublayer:above:"), #selector(CALayer.loomMirrorInsert(_:above:))),
        (CALayer.self, NSSelectorFromString("replaceSublayer:with:"), #selector(CALayer.loomMirrorReplace(_:with:))),
        (CALayer.self, NSSelectorFromString("removeFromSuperlayer"), #selector(CALayer.loomMirrorRemove)),
        (CALayer.self, NSSelectorFromString("addAnimation:forKey:"), #selector(CALayer.loomMirrorAnimate(_:forKey:))),
        (CALayer.self, NSSelectorFromString("removeAnimationForKey:"), #selector(CALayer.loomMirrorStop(_:))),
        (CALayer.self, NSSelectorFromString("removeAllAnimations"), #selector(CALayer.loomMirrorStopAll)),
        (CALayer.self, NSSelectorFromString("setValue:forKeyPath:"), #selector(CALayer.loomMirrorSet(_:forKeyPath:))),
        (CALayer.self, NSSelectorFromString("setValue:forKey:"), #selector(CALayer.loomMirrorSet(_:forKey:))),
        (CALayer.self, NSSelectorFromString("display"), #selector(CALayer.loomMirrorDisplay)),
        (CAShapeLayer.self, NSSelectorFromString("setPath:"), #selector(CAShapeLayer.loomMirrorSetPath(_:))),
        (CAShapeLayer.self, NSSelectorFromString("setFillColor:"), #selector(CAShapeLayer.loomMirrorSetFillColor(_:))),
        (CAShapeLayer.self, NSSelectorFromString("setFillRule:"), #selector(CAShapeLayer.loomMirrorSetFillRule(_:))),
        (CAShapeLayer.self, NSSelectorFromString("setStrokeColor:"), #selector(CAShapeLayer.loomMirrorSetStrokeColor(_:))),
        (CAShapeLayer.self, NSSelectorFromString("setStrokeStart:"), #selector(CAShapeLayer.loomMirrorSetStrokeStart(_:))),
        (CAShapeLayer.self, NSSelectorFromString("setStrokeEnd:"), #selector(CAShapeLayer.loomMirrorSetStrokeEnd(_:))),
        (CAShapeLayer.self, NSSelectorFromString("setLineWidth:"), #selector(CAShapeLayer.loomMirrorSetLineWidth(_:))),
        (CAShapeLayer.self, NSSelectorFromString("setMiterLimit:"), #selector(CAShapeLayer.loomMirrorSetMiterLimit(_:))),
        (CAShapeLayer.self, NSSelectorFromString("setLineCap:"), #selector(CAShapeLayer.loomMirrorSetLineCap(_:))),
        (CAShapeLayer.self, NSSelectorFromString("setLineJoin:"), #selector(CAShapeLayer.loomMirrorSetLineJoin(_:))),
        (CAShapeLayer.self, NSSelectorFromString("setLineDashPhase:"), #selector(CAShapeLayer.loomMirrorSetLineDashPhase(_:))),
        (CAShapeLayer.self, NSSelectorFromString("setLineDashPattern:"), #selector(CAShapeLayer.loomMirrorSetLineDashPattern(_:))),
        (CAGradientLayer.self, NSSelectorFromString("setColors:"), #selector(CAGradientLayer.loomMirrorSetColors(_:))),
        (CAGradientLayer.self, NSSelectorFromString("setLocations:"), #selector(CAGradientLayer.loomMirrorSetLocations(_:))),
        (CAGradientLayer.self, NSSelectorFromString("setStartPoint:"), #selector(CAGradientLayer.loomMirrorSetStartPoint(_:))),
        (CAGradientLayer.self, NSSelectorFromString("setEndPoint:"), #selector(CAGradientLayer.loomMirrorSetEndPoint(_:))),
        (CAGradientLayer.self, NSSelectorFromString("setType:"), #selector(CAGradientLayer.loomMirrorSetType(_:))),
        (CAReplicatorLayer.self, NSSelectorFromString("setInstanceCount:"), #selector(CAReplicatorLayer.loomMirrorSetInstanceCount(_:))),
        (CAReplicatorLayer.self, NSSelectorFromString("setInstanceDelay:"), #selector(CAReplicatorLayer.loomMirrorSetInstanceDelay(_:))),
        (CAReplicatorLayer.self, NSSelectorFromString("setInstanceTransform:"), #selector(CAReplicatorLayer.loomMirrorSetInstanceTransform(_:))),
        (CAReplicatorLayer.self, NSSelectorFromString("setInstanceColor:"), #selector(CAReplicatorLayer.loomMirrorSetInstanceColor(_:))),
        (CAReplicatorLayer.self, NSSelectorFromString("setInstanceRedOffset:"), #selector(CAReplicatorLayer.loomMirrorSetInstanceRedOffset(_:))),
        (CAReplicatorLayer.self, NSSelectorFromString("setInstanceGreenOffset:"), #selector(CAReplicatorLayer.loomMirrorSetInstanceGreenOffset(_:))),
        (CAReplicatorLayer.self, NSSelectorFromString("setInstanceBlueOffset:"), #selector(CAReplicatorLayer.loomMirrorSetInstanceBlueOffset(_:))),
        (CAReplicatorLayer.self, NSSelectorFromString("setInstanceAlphaOffset:"), #selector(CAReplicatorLayer.loomMirrorSetInstanceAlphaOffset(_:))),
    ]
}

extension CALayer {
    @objc dynamic func loomMirrorSetBounds(_ value: CGRect) {
        GPUIMirrorChanges.shared.touch(self, .place)
        loomMirrorSetBounds(value)
    }

    @objc dynamic func loomMirrorSetPosition(_ value: CGPoint) {
        GPUIMirrorChanges.shared.touch(self, .place)
        loomMirrorSetPosition(value)
    }

    @objc dynamic func loomMirrorSetZPosition(_ value: CGFloat) {
        GPUIMirrorChanges.shared.touch(self, .place)
        loomMirrorSetZPosition(value)
    }

    @objc dynamic func loomMirrorSetAnchorPoint(_ value: CGPoint) {
        GPUIMirrorChanges.shared.touch(self, .place)
        loomMirrorSetAnchorPoint(value)
    }

    @objc dynamic func loomMirrorSetAnchorPointZ(_ value: CGFloat) {
        GPUIMirrorChanges.shared.touch(self, .place)
        loomMirrorSetAnchorPointZ(value)
    }

    @objc dynamic func loomMirrorSetTransform(_ value: CATransform3D) {
        GPUIMirrorChanges.shared.touch(self, .place)
        loomMirrorSetTransform(value)
    }

    @objc dynamic func loomMirrorSetFrame(_ value: CGRect) {
        GPUIMirrorChanges.shared.touch(self, .place)
        loomMirrorSetFrame(value)
    }

    @objc dynamic func loomMirrorSetHidden(_ value: Bool) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetHidden(value)
    }

    @objc dynamic func loomMirrorSetDoubleSided(_ value: Bool) {
        GPUIMirrorChanges.shared.touch(self, .place)
        loomMirrorSetDoubleSided(value)
    }

    @objc dynamic func loomMirrorSetGeometryFlipped(_ value: Bool) {
        GPUIMirrorChanges.shared.touch(self, .place)
        loomMirrorSetGeometryFlipped(value)
    }

    @objc dynamic func loomMirrorSetSublayers(_ value: [CALayer]?) {
        value?.forEach { $0.superlayer.map { GPUIMirrorChanges.shared.touch($0, .tree) } }
        GPUIMirrorChanges.shared.touch(self, .tree)
        loomMirrorSetSublayers(value)
    }

    @objc dynamic func loomMirrorSetSublayerTransform(_ value: CATransform3D) {
        GPUIMirrorChanges.shared.touch(self, .place)
        loomMirrorSetSublayerTransform(value)
    }

    @objc dynamic func loomMirrorSetMask(_ value: CALayer?) {
        GPUIMirrorChanges.shared.touch(self, .tree)
        loomMirrorSetMask(value)
    }

    @objc dynamic func loomMirrorSetMasksToBounds(_ value: Bool) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetMasksToBounds(value)
    }

    @objc dynamic func loomMirrorSetContents(_ value: Any?) {
        GPUIMirrorChanges.shared.touch(self, .contents)
        loomMirrorSetContents(value)
    }

    @objc dynamic func loomMirrorSetContentsRect(_ value: CGRect) {
        GPUIMirrorChanges.shared.touch(self, .contents)
        loomMirrorSetContentsRect(value)
    }

    @objc dynamic func loomMirrorSetContentsGravity(_ value: CALayerContentsGravity) {
        GPUIMirrorChanges.shared.touch(self, .contents)
        loomMirrorSetContentsGravity(value)
    }

    @objc dynamic func loomMirrorSetContentsScale(_ value: CGFloat) {
        GPUIMirrorChanges.shared.touch(self, .contents)
        loomMirrorSetContentsScale(value)
    }

    @objc dynamic func loomMirrorSetContentsCenter(_ value: CGRect) {
        GPUIMirrorChanges.shared.touch(self, .contents)
        loomMirrorSetContentsCenter(value)
    }

    @objc dynamic func loomMirrorSetBackgroundColor(_ value: CGColor?) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetBackgroundColor(value)
    }

    @objc dynamic func loomMirrorSetCornerRadius(_ value: CGFloat) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetCornerRadius(value)
    }

    @objc dynamic func loomMirrorSetMaskedCorners(_ value: CACornerMask) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetMaskedCorners(value)
    }

    @objc dynamic func loomMirrorSetCornerCurve(_ value: NSString) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetCornerCurve(value)
    }

    @objc dynamic func loomMirrorSetBorderWidth(_ value: CGFloat) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetBorderWidth(value)
    }

    @objc dynamic func loomMirrorSetBorderColor(_ value: CGColor?) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetBorderColor(value)
    }

    @objc dynamic func loomMirrorSetOpacity(_ value: Float) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetOpacity(value)
    }

    @objc dynamic func loomMirrorSetSpeed(_ value: Float) {
        GPUIMirrorChanges.shared.retime(self)
        loomMirrorSetSpeed(value)
    }

    @objc dynamic func loomMirrorSetTimeOffset(_ value: CFTimeInterval) {
        GPUIMirrorChanges.shared.retime(self)
        loomMirrorSetTimeOffset(value)
    }

    @objc dynamic func loomMirrorSetBeginTime(_ value: CFTimeInterval) {
        GPUIMirrorChanges.shared.retime(self)
        loomMirrorSetBeginTime(value)
    }

    @objc dynamic func loomMirrorSetCompositingFilter(_ value: Any?) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetCompositingFilter(value)
    }

    @objc dynamic func loomMirrorSetFilters(_ value: [Any]?) {
        GPUIMirrorChanges.shared.touch(self, .whole)
        loomMirrorSetFilters(value)
    }

    @objc dynamic func loomMirrorSetBackgroundFilters(_ value: [Any]?) {
        GPUIMirrorChanges.shared.touch(self, .whole)
        loomMirrorSetBackgroundFilters(value)
    }

    @objc dynamic func loomMirrorSetShadowColor(_ value: CGColor?) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetShadowColor(value)
    }

    @objc dynamic func loomMirrorSetShadowOpacity(_ value: Float) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetShadowOpacity(value)
    }

    @objc dynamic func loomMirrorSetShadowOffset(_ value: CGSize) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetShadowOffset(value)
    }

    @objc dynamic func loomMirrorSetShadowRadius(_ value: CGFloat) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetShadowRadius(value)
    }

    @objc dynamic func loomMirrorSetShadowPath(_ value: CGPath?) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetShadowPath(value)
    }

    @objc dynamic func loomMirrorSetDelegate(_ value: CALayerDelegate?) {
        GPUIMirrorChanges.shared.touch(self, .whole)
        loomMirrorSetDelegate(value)
    }

    @objc dynamic func loomMirrorAdd(_ layer: CALayer) {
        layer.superlayer.map { GPUIMirrorChanges.shared.touch($0, .tree) }
        GPUIMirrorChanges.shared.touch(self, .tree)
        loomMirrorAdd(layer)
    }

    @objc dynamic func loomMirrorInsert(_ layer: CALayer, at index: UInt32) {
        layer.superlayer.map { GPUIMirrorChanges.shared.touch($0, .tree) }
        GPUIMirrorChanges.shared.touch(self, .tree)
        loomMirrorInsert(layer, at: index)
    }

    @objc dynamic func loomMirrorInsert(_ layer: CALayer, below sibling: CALayer?) {
        layer.superlayer.map { GPUIMirrorChanges.shared.touch($0, .tree) }
        GPUIMirrorChanges.shared.touch(self, .tree)
        loomMirrorInsert(layer, below: sibling)
    }

    @objc dynamic func loomMirrorInsert(_ layer: CALayer, above sibling: CALayer?) {
        layer.superlayer.map { GPUIMirrorChanges.shared.touch($0, .tree) }
        GPUIMirrorChanges.shared.touch(self, .tree)
        loomMirrorInsert(layer, above: sibling)
    }

    @objc dynamic func loomMirrorReplace(_ old: CALayer, with new: CALayer) {
        new.superlayer.map { GPUIMirrorChanges.shared.touch($0, .tree) }
        GPUIMirrorChanges.shared.touch(self, .tree)
        loomMirrorReplace(old, with: new)
    }

    @objc dynamic func loomMirrorRemove() {
        if let parent = superlayer { GPUIMirrorChanges.shared.touch(parent, .tree) }
        loomMirrorRemove()
    }

    @objc dynamic func loomMirrorAnimate(_ animation: CAAnimation, forKey key: String?) {
        GPUIMirrorChanges.shared.touch(self, .motion)
        loomMirrorAnimate(animation, forKey: key)
    }

    @objc dynamic func loomMirrorStop(_ key: String) {
        GPUIMirrorChanges.shared.touch(self, .motion)
        loomMirrorStop(key)
    }

    @objc dynamic func loomMirrorStopAll() {
        GPUIMirrorChanges.shared.touch(self, .motion)
        loomMirrorStopAll()
    }

    @objc dynamic func loomMirrorSet(_ value: Any?, forKeyPath path: String) {
        GPUIMirrorChanges.shared.touch(self, .whole)
        loomMirrorSet(value, forKeyPath: path)
    }

    @objc dynamic func loomMirrorSet(_ value: Any?, forKey key: String) {
        GPUIMirrorChanges.shared.touch(self, .whole)
        loomMirrorSet(value, forKey: key)
    }

    @objc dynamic func loomMirrorDisplay() {
        GPUIMirrorChanges.shared.touch(self, .contents)
        loomMirrorDisplay()
    }
}

extension CAShapeLayer {
    @objc dynamic func loomMirrorSetPath(_ value: CGPath?) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetPath(value)
    }

    @objc dynamic func loomMirrorSetFillColor(_ value: CGColor?) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetFillColor(value)
    }

    @objc dynamic func loomMirrorSetFillRule(_ value: CAShapeLayerFillRule) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetFillRule(value)
    }

    @objc dynamic func loomMirrorSetStrokeColor(_ value: CGColor?) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetStrokeColor(value)
    }

    @objc dynamic func loomMirrorSetStrokeStart(_ value: CGFloat) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetStrokeStart(value)
    }

    @objc dynamic func loomMirrorSetStrokeEnd(_ value: CGFloat) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetStrokeEnd(value)
    }

    @objc dynamic func loomMirrorSetLineWidth(_ value: CGFloat) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetLineWidth(value)
    }

    @objc dynamic func loomMirrorSetMiterLimit(_ value: CGFloat) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetMiterLimit(value)
    }

    @objc dynamic func loomMirrorSetLineCap(_ value: CAShapeLayerLineCap) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetLineCap(value)
    }

    @objc dynamic func loomMirrorSetLineJoin(_ value: CAShapeLayerLineJoin) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetLineJoin(value)
    }

    @objc dynamic func loomMirrorSetLineDashPhase(_ value: CGFloat) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetLineDashPhase(value)
    }

    @objc dynamic func loomMirrorSetLineDashPattern(_ value: [NSNumber]?) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetLineDashPattern(value)
    }
}

extension CAGradientLayer {
    @objc dynamic func loomMirrorSetColors(_ value: [Any]?) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetColors(value)
    }

    @objc dynamic func loomMirrorSetLocations(_ value: [NSNumber]?) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetLocations(value)
    }

    @objc dynamic func loomMirrorSetStartPoint(_ value: CGPoint) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetStartPoint(value)
    }

    @objc dynamic func loomMirrorSetEndPoint(_ value: CGPoint) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetEndPoint(value)
    }

    @objc dynamic func loomMirrorSetType(_ value: CAGradientLayerType) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetType(value)
    }
}

extension CAReplicatorLayer {
    @objc dynamic func loomMirrorSetInstanceCount(_ value: Int) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetInstanceCount(value)
    }

    @objc dynamic func loomMirrorSetInstanceDelay(_ value: CFTimeInterval) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetInstanceDelay(value)
    }

    @objc dynamic func loomMirrorSetInstanceTransform(_ value: CATransform3D) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetInstanceTransform(value)
    }

    @objc dynamic func loomMirrorSetInstanceColor(_ value: CGColor?) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetInstanceColor(value)
    }

    @objc dynamic func loomMirrorSetInstanceRedOffset(_ value: Float) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetInstanceRedOffset(value)
    }

    @objc dynamic func loomMirrorSetInstanceGreenOffset(_ value: Float) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetInstanceGreenOffset(value)
    }

    @objc dynamic func loomMirrorSetInstanceBlueOffset(_ value: Float) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetInstanceBlueOffset(value)
    }

    @objc dynamic func loomMirrorSetInstanceAlphaOffset(_ value: Float) {
        GPUIMirrorChanges.shared.touch(self, .look)
        loomMirrorSetInstanceAlphaOffset(value)
    }
}

private extension GPUILayerGeometry {
    var trackTransform: LoomTransform3D? { transformIsIdentity ? nil : transform }
}

extension GPUIAnimated {
    init(_ model: GPUILayerGeometry, opacity: Float, cornerRadius: CGFloat) {
        self.init(position: model.position, bounds: model.bounds, opacity: Double(opacity), cornerRadius: Double(cornerRadius),
                  transform: model.trackTransform)
    }

    var transform: CATransform3D { CATransform3D(matrix) }
}

private extension GPUILayerTracks.Target {
    func value(_ value: Any) -> SIMD4<Double>? {
        if let number = value as? NSNumber { return readsNumber ? SIMD4(repeating: number.doubleValue) : nil }
        guard let boxed = value as? NSValue, let box else { return nil }
        switch box {
        case .point: return SIMD4(Double(boxed.pointValue.x), Double(boxed.pointValue.y), 0, 0)
        case .size: return SIMD4(Double(boxed.sizeValue.width), Double(boxed.sizeValue.height), 0, 0)
        case .rect:
            let rect = boxed.rectValue
            return SIMD4(Double(rect.origin.x), Double(rect.origin.y), Double(rect.size.width), Double(rect.size.height))
        case .transform: return GPUIAnimated.parts(LoomTransform3D(boxed.caTransform3DValue))
        }
    }
}

private extension GPUILayerTracks.Ease {
    init(_ function: CAMediaTimingFunction) {
        var first: [Float] = [0, 0], second: [Float] = [0, 0]
        function.getControlPoint(at: 1, values: &first)
        function.getControlPoint(at: 2, values: &second)
        self.init(x1: Double(first[0]), y1: Double(first[1]), x2: Double(second[0]), y2: Double(second[1]))
    }
}

private extension GPUIAnimationSource {
    init(_ animation: CAAnimation) {
        let fill = animation.fillMode
        let clock = Clock(begin: animation.beginTime, speed: Double(animation.speed), offset: animation.timeOffset,
                          duration: animation.duration, repeatCount: Double(animation.repeatCount),
                          repeatDuration: animation.repeatDuration, reverses: animation.autoreverses,
                          fillsBefore: fill == .backwards || fill == .both, fillsAfter: fill == .forwards || fill == .both,
                          ends: animation.isRemovedOnCompletion)
        self.init(clock: clock, ease: animation.timingFunction.map { GPUILayerTracks.Ease($0) }, kind: Kind(animation))
    }
}

private extension GPUIAnimationSource.Kind {
    init(_ animation: CAAnimation) {
        if let group = animation as? CAAnimationGroup {
            self = .group((group.animations ?? []).map { GPUIAnimationSource($0) })
            return
        }
        guard let property = animation as? CAPropertyAnimation else {
            self = .other
            return
        }
        let shared = GPUIAnimationSource.Property(path: property.keyPath, isAdditive: property.isAdditive,
                                                  isCumulative: property.isCumulative, hasValueFunction: property.valueFunction != nil)
        if let basic = property as? CABasicAnimation {
            let spring = (basic as? CASpringAnimation).map {
                (mass: Double($0.mass), stiffness: Double($0.stiffness), damping: Double($0.damping), velocity: Double($0.initialVelocity))
            }
            self = .basic(shared, .init(from: basic.fromValue, to: basic.toValue, hasBy: basic.byValue != nil, spring: spring))
        } else if let frames = property as? CAKeyframeAnimation {
            let mode = frames.calculationMode
            self = .keys(shared, .init(values: frames.values, times: frames.keyTimes?.map(\.doubleValue),
                                       eases: (frames.timingFunctions ?? []).map { GPUILayerTracks.Ease($0) },
                                       mode: mode == .discrete ? .discrete : mode == .linear ? .linear : .smooth,
                                       followsPath: frames.path != nil, rotates: frames.rotationMode != nil))
        } else {
            self = .other
        }
    }
}

extension GPUILayerTracks {
    init?(_ layer: CALayer, model: GPUILayerGeometry) {
        guard let keys = layer.animationKeys() else { return nil }
        let sources = keys.map { key in layer.animation(forKey: key).map { GPUIAnimationSource($0) } }
        self.init(sources, transform: model.trackTransform) { $0.value($1) }
    }

    static func isPending(_ layer: CALayer) -> Bool {
        layer.animationKeys()?.contains { layer.animation(forKey: $0)?.beginTime == 0 } ?? false
    }
}
#endif
