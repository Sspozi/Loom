import XCTest
@testable import LoomCore
@testable import LoomUI

final class PointerBindingPlanTests: XCTestCase {
    private final class Layer {}
    private typealias Binding = LoomPointerTransformBinding<Layer>
    private typealias Plan = LoomPointerBindingPlan<Layer>

    func testControlChangesReuseBindingWithoutResolvingColors() {
        let element = Element(node: 0, kind: .rect, scope: .empty)
        let layer = Layer()
        let colors = Value.list([.string("accent")])
        let previous = Binding(layer: layer, reference: element, specification: .record(["colors": colors]))
        previous.replacePalette([.fallbackInk], generation: 0)
        element.updateStyle {
            $0.pointerTransform = .record(["colors": colors, "roll": .double(1.5), "frozen": .bool(true)])
        }

        guard case let .update(binding, controls, restoreBackground) = Plan.make(for: element, layer: layer, previous: previous, paletteGeneration: 0, resolveColor: unexpectedColor) else {
            return XCTFail()
        }
        XCTAssertTrue(binding === previous)
        XCTAssertEqual(controls, LoomPointerTransformControls(roll: 1.5, frozen: true))
        XCTAssertFalse(restoreBackground)
    }

    func testSameSpecificationReplacesBindingWhenReferenceChanges() {
        let element = Element(node: 0, kind: .rect, scope: .empty)
        let parent = Element(node: 1, kind: .vstack, scope: .empty)
        let layer = Layer()
        element.parent = parent
        let specification = Value.record(["reference": .string("anchor")])
        parent.updateStyle { $0.id = "anchor" }
        element.updateStyle { $0.pointerTransform = specification }
        let previous = Binding(layer: layer, reference: parent, specification: specification)
        element.updateStyle { $0.id = "anchor" }

        guard case let .replace(binding, _, restoreBackground) = Plan.make(for: element, layer: layer, previous: previous, paletteGeneration: 0, resolveColor: unexpectedColor) else {
            return XCTFail()
        }
        XCTAssertTrue(binding.reference === element)
        XCTAssertFalse(binding === previous)
        XCTAssertFalse(restoreBackground)
    }

    func testThemeChangeRefreshesPaletteOnExistingBinding() {
        let element = Element(node: 0, kind: .rect, scope: .empty)
        let layer = Layer()
        element.updateStyle {
            $0.foreground = .token("baseInk")
            $0.pointerTransform = .record(["colors": .list([.string("themeOnly")])])
        }
        guard case let .replace(initial, _, _) = Plan.make(for: element, layer: layer, previous: nil, paletteGeneration: 0, resolveColor: { _ in .fallbackInk }) else {
            return XCTFail()
        }
        XCTAssertNotNil(initial.color)
        var lookups = 0
        let recolor = Plan.make(for: element, layer: layer, previous: initial, paletteGeneration: 1) { _ in
            lookups += 1
            return nil
        }
        guard case let .update(binding, _, restoreBackground) = recolor else { return XCTFail() }
        XCTAssertTrue(binding === initial)
        XCTAssertNil(binding.color)
        XCTAssertTrue(restoreBackground)
        XCTAssertEqual(Plan.backgroundRestore(for: element, hasShader: false)?.reference, .token("baseInk"))
        XCTAssertEqual(lookups, 1)

        guard case let .update(unchanged, _, restoreUnchanged) = Plan.make(for: element, layer: layer, previous: binding, paletteGeneration: 1, resolveColor: unexpectedColor) else {
            return XCTFail()
        }
        XCTAssertTrue(unchanged === initial)
        XCTAssertFalse(restoreUnchanged)

        let recovered = Plan.make(for: element, layer: layer, previous: binding, paletteGeneration: 2) { _ in .fallbackInk }
        guard case let .update(recolored, _, restoreRecolored) = recovered else { return XCTFail() }
        XCTAssertTrue(recolored === initial)
        XCTAssertNotNil(recolored.color)
        XCTAssertFalse(restoreRecolored)
    }

    func testRestoredShapeBackgroundUsesForegroundOnlyWhenBackgroundIsAbsent() {
        let kinds: [NodeKind] = [.rect, .circle, .text]
        for kind in kinds {
            let element = Element(node: 0, kind: kind, scope: .empty)
            element.updateStyle { $0.foreground = .token("ink") }
            XCTAssertEqual(Plan.backgroundRestore(for: element, hasShader: false)?.reference, kind == .text ? nil : .token("ink"))
            element.updateStyle { $0.background = .token("paper") }
            XCTAssertEqual(Plan.backgroundRestore(for: element, hasShader: false)?.reference, .token("paper"))
        }
    }

    func testDividerAndTextFieldRestoreTheirThemeDefaults() throws {
        let divider = Element(node: 0, kind: .divider, scope: .empty)
        let field = Element(node: 1, kind: .textField, scope: .empty)

        let defaultDivider = try XCTUnwrap(Plan.backgroundRestore(for: divider, hasShader: false))
        let defaultField = try XCTUnwrap(Plan.backgroundRestore(for: field, hasShader: false))
        XCTAssertNil(defaultDivider.reference)
        XCTAssertNil(defaultField.reference)
        XCTAssertEqual(defaultDivider.defaultToken, "separator")
        XCTAssertEqual(defaultField.defaultToken, "surface")

        for element in [divider, field] {
            element.updateStyle {
                $0.foreground = .token("ink")
                $0.background = .token("paper")
            }
        }
        let styledDivider = try XCTUnwrap(Plan.backgroundRestore(for: divider, hasShader: false))
        let styledField = try XCTUnwrap(Plan.backgroundRestore(for: field, hasShader: false))
        XCTAssertEqual(styledDivider.reference, .token("ink"))
        XCTAssertEqual(styledField.reference, .token("paper"))
        XCTAssertEqual(styledDivider.defaultToken, "separator")
        XCTAssertEqual(styledField.defaultToken, "surface")
        XCTAssertNil(Plan.backgroundRestore(for: divider, hasShader: true))
        XCTAssertNil(Plan.backgroundRestore(for: field, hasShader: true))
    }

    func testPaletteReplacementTracksOnlyInheritedShaderColorAndClearsItOnce() throws {
        let element = Element(node: 0, kind: .rect, scope: .empty)
        let layer = Layer()
        let applied = LoomColor.fallbackInk
        #if canImport(CoreGraphics)
        let independent = LoomColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        #else
        let independent = LoomColor(red: 1, green: 0, blue: 0)
        #endif
        let previous = Binding(layer: layer, reference: element, specification: .record([:]), colors: [applied])
        previous.lastAppliedBackgroundColor = applied
        element.updateStyle {
            $0.pointerTransform = .record(["colors": .list([.string("current")])])
        }
        guard case let .replace(binding, _, false) = Plan.make(for: element, layer: layer, previous: previous, paletteGeneration: 0, resolveColor: { _ in independent }) else {
            return XCTFail()
        }
        XCTAssertNil(previous.lastAppliedBackgroundColor)
        XCTAssertEqual(binding.color, independent)
        XCTAssertEqual(binding.lastAppliedBackgroundColor, applied)

        guard case let .update(updated, _, true) = Plan.make(for: element, layer: layer, previous: binding, paletteGeneration: 1, resolveColor: { _ in nil }) else {
            return XCTFail()
        }
        XCTAssertTrue(updated === binding)
        XCTAssertNil(updated.color)
        let inherited = try XCTUnwrap(Plan.backgroundRestore(for: element, hasShader: true, shaderBackground: applied, binding: binding))
        XCTAssertNil(inherited.reference)
        XCTAssertNil(inherited.defaultToken)
        XCTAssertNil(binding.lastAppliedBackgroundColor)
        XCTAssertNil(Plan.backgroundRestore(for: element, hasShader: true, shaderBackground: applied, binding: binding))

        binding.lastAppliedBackgroundColor = applied
        XCTAssertNil(Plan.backgroundRestore(for: element, hasShader: true, shaderBackground: independent, binding: binding))
        XCTAssertNil(binding.lastAppliedBackgroundColor)
    }

    func testMissingReferenceRemovesBindingAndRestoresOnlyColoredBackground() {
        let element = Element(node: 0, kind: .rect, scope: .empty)
        let layer = Layer()
        element.updateStyle {
            $0.pointerTransform = .record(["reference": .string("missing"), "colors": .list([.string("accent")])])
        }
        let previous = Binding(layer: layer, reference: element, specification: .record([:]), colors: [.fallbackInk])

        guard case let .remove(restoreColored) = Plan.make(for: element, layer: layer, previous: previous, paletteGeneration: 0, resolveColor: unexpectedColor),
              case let .remove(restoreUncolored) = Plan.make(for: element, layer: layer, previous: nil, paletteGeneration: 0, resolveColor: unexpectedColor) else {
            return XCTFail()
        }
        XCTAssertTrue(restoreColored)
        XCTAssertFalse(restoreUncolored)
    }

    func testReplacementResolvesPaletteInOrderAndKeepsColoredBackground() {
        let element = Element(node: 0, kind: .rect, scope: .empty)
        let layer = Layer()
        let previous = Binding(layer: layer, reference: element, specification: .record([:]), colors: [.fallbackInk])
        element.updateStyle {
            $0.pointerTransform = .record(["colors": .list([.string("accent"), .string("#11223344"), .string("accent")])])
        }
        var resolved: [ColorRef] = []
        func resolveColor(_ ref: ColorRef) -> LoomColor? {
            resolved.append(ref)
            return .fallbackInk
        }

        guard case let .replace(binding, _, restoreBackground) = Plan.make(for: element, layer: layer, previous: previous, paletteGeneration: 0, resolveColor: resolveColor) else {
            return XCTFail()
        }
        XCTAssertTrue(binding.hasColors)
        XCTAssertFalse(restoreBackground)
        XCTAssertEqual(resolved, [.token("accent"), .rgba(0x11223344), .token("accent")])
    }

    func testInvalidOrUnresolvedColorDiscardsWholePaletteAndRestoresBackground() {
        let element = Element(node: 0, kind: .rect, scope: .empty)
        let layer = Layer()
        let previous = Binding(layer: layer, reference: element, specification: .record([:]), colors: [.fallbackInk])
        let failures: [(Value, [ColorRef])] = [
            (.int(3), [.token("accent")]),
            (.string("missing"), [.token("accent"), .token("missing")]),
        ]
        for (invalid, expected) in failures {
            element.updateStyle {
                $0.pointerTransform = .record(["colors": .list([.string("accent"), invalid, .string("later")])])
            }
            var resolved: [ColorRef] = []
            func resolveColor(_ ref: ColorRef) -> LoomColor? {
                resolved.append(ref)
                return ref == .token("missing") ? nil : .fallbackInk
            }

            guard case let .replace(binding, _, restoreBackground) = Plan.make(for: element, layer: layer, previous: previous, paletteGeneration: 0, resolveColor: resolveColor) else {
                return XCTFail()
            }
            XCTAssertFalse(binding.hasColors)
            XCTAssertTrue(restoreBackground)
            XCTAssertEqual(resolved, expected)
        }
    }

    func testMissingMalformedAndOutOfBoundsPaletteSkipResolution() {
        let element = Element(node: 0, kind: .rect, scope: .empty)
        let layer = Layer()
        let maxColors = LoomPointerTransformsPlan.maxColors
        let rejected: [Value] = [
            .record([:]),
            .record(["colors": .string("accent")]),
            .record(["colors": .list([])]),
            .record(["colors": .list(Array(repeating: .string("accent"), count: maxColors + 1))]),
        ]
        for specification in rejected {
            element.updateStyle { $0.pointerTransform = specification }
            guard case let .replace(binding, _, restoreBackground) = Plan.make(for: element, layer: layer, previous: nil, paletteGeneration: 0, resolveColor: unexpectedColor) else {
                return XCTFail()
            }
            XCTAssertFalse(binding.hasColors)
            XCTAssertFalse(restoreBackground)
        }

        element.updateStyle {
            $0.pointerTransform = .record(["colors": .list(Array(repeating: .string("accent"), count: maxColors))])
        }
        var count = 0
        let plan = Plan.make(for: element, layer: layer, previous: nil, paletteGeneration: 0) { _ in
            count += 1
            return .fallbackInk
        }
        guard case let .replace(binding, _, _) = plan else { return XCTFail() }
        XCTAssertTrue(binding.hasColors)
        XCTAssertEqual(count, maxColors)
    }

    private func unexpectedColor(_ ref: ColorRef) -> LoomColor? {
        XCTFail("Неожиданное разрешение цвета \(ref)")
        return nil
    }
}
