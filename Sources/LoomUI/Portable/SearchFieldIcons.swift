import Foundation
import LoomCore

struct LoomSearchFieldIcons<Image> {
    let search: Image
    let clear: Image

    init<Color>(tint: Color?, gray: Color?, placeholder: Color, themeImage: (String) -> Image?, recolor: (Image, Color) -> Image?, glyph: (LoomSearchFieldIcon, Color) -> Image) {
        let gray = gray ?? placeholder
        let image = themeImage("icon.searchField")
        if let tint {
            search = image.flatMap { recolor($0, tint) } ?? glyph(.magnifier, tint)
        } else {
            search = image ?? glyph(.magnifier, gray)
        }
        clear = themeImage("icon.searchClear") ?? glyph(.clear, gray)
    }
}
