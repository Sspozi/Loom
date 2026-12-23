import LoomSIMD

@inline(__always) func vmax(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> SIMD4<Float> { simd_max(a, b) }
@inline(__always) func vmin(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> SIMD4<Float> { simd_min(a, b) }
@inline(__always) func vstep(_ edge: SIMD4<Float>, _ x: SIMD4<Float>) -> SIMD4<Float> { simd_step(edge, x) }
@inline(__always) func vmin(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> SIMD2<Float> { simd_min(a, b) }
@inline(__always) func vmax(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> SIMD2<Float> { simd_max(a, b) }
@inline(__always) func mad(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ c: SIMD4<Float>) -> SIMD4<Float> { c.addingProduct(a, b) }
@inline(__always) func nmad(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ c: SIMD4<Float>) -> SIMD4<Float> { c.addingProduct(-a, b) }
