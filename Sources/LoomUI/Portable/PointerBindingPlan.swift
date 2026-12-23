import LoomCore

enum LoomPointerBindingPlan<Layer: AnyObject> {
    typealias Binding = LoomPointerTransformBinding<Layer>

    case remove(restoreBackground: Bool)
    case update(Binding, LoomPointerTransformControls, restoreBackground: Bool)
    case replace(Binding, LoomPointerTransformControls, restoreBackground: Bool)

    static func backgroundRestore(for element: Element, hasShader: Bool, shaderBackground: LoomColor? = nil,
                                  binding: Binding? = nil) -> (reference: ColorRef?, defaultToken: String?)? {
        let lastAppliedBackground = binding?.lastAppliedBackgroundColor
        binding?.lastAppliedBackgroundColor = nil
        guard !hasShader || (lastAppliedBackground != nil && shaderBackground == lastAppliedBackground) else { return nil }
        let style = element.style
        switch element.kind {
        case .rect, .circle: return (style.background ?? style.foreground, nil)
        case .divider: return (style.foreground ?? style.background, "separator")
        case .textField: return (style.background, "surface")
        default: return (style.background, nil)
        }
    }

    static func make(for element: Element, layer: Layer, previous: Binding?, paletteGeneration: Int, resolveColor: (ColorRef) -> LoomColor?) -> Self {
        let (specification, controls) = LoomPointerTransformControls.split(element.style.pointerTransform)
        guard let reference = LoomPointerTransformSpec.reference(in: specification, from: element) else {
            return .remove(restoreBackground: LoomPointerTransformsPlan.shouldRestoreBackground(hadColors: previous?.hasColors == true))
        }
        if let previous, LoomPointerTransformsPlan.shouldReuseBinding(
            sameSpecification: previous.specification == specification,
            sameReference: previous.reference === reference
        ) {
            let restoreBackground = refreshPalette(previous, generation: paletteGeneration, resolveColor: resolveColor)
            return .update(previous, controls, restoreBackground: restoreBackground)
        }
        let binding = Binding(layer: layer, reference: reference, specification: specification)
        binding.replacePalette(resolveColors(in: specification, resolveColor: resolveColor), generation: paletteGeneration)
        if binding.hasColors, let previous {
            binding.lastAppliedBackgroundColor = previous.lastAppliedBackgroundColor
            previous.lastAppliedBackgroundColor = nil
        }
        let restoreBackground = LoomPointerHostPlan.shouldClearBackground(hadColors: previous?.hasColors == true, hasColors: binding.hasColors)
        return .replace(binding, controls, restoreBackground: restoreBackground)
    }

    private static func refreshPalette(_ binding: Binding, generation: Int, resolveColor: (ColorRef) -> LoomColor?) -> Bool {
        guard binding.paletteGeneration != generation else { return false }
        let hadColors = binding.hasColors
        binding.replacePalette(resolveColors(in: binding.specification, resolveColor: resolveColor), generation: generation)
        return LoomPointerHostPlan.shouldClearBackground(hadColors: hadColors, hasColors: binding.hasColors)
    }

    private static func resolveColors(in specification: Value, resolveColor: (ColorRef) -> LoomColor?) -> [LoomColor] {
        guard case let .record(record) = specification, case let .list(items)? = record["colors"],
              LoomPointerTransformsPlan.validColorListCount(items.count) else { return [] }
        var colors: [LoomColor] = []
        colors.reserveCapacity(items.count)
        for item in items {
            guard let ref = ColorRef(item), let color = resolveColor(ref) else { return [] }
            colors.append(color)
        }
        return colors
    }
}
