@testable import LoomUI
import XCTest

final class ThemeChangeTests: XCTestCase {
    private func change(fonts: Bool = false, family: Bool = false, scale: Bool = false, segments: Bool = false, filter: Bool = false) -> LoomThemeChange {
        LoomThemeChange(sameFonts: !fonts && !family, sameFontFamily: !family, sameImageScale: !scale, sameSegments: !segments, sameFilter: !filter)
    }

    func testNewColorsOnlyRecolorWhatIsDrawn() {
        for sameIdentity in [true, false] {
            for rebuilds in [true, false] {
                XCTAssertEqual(change().step(sameIdentity: sameIdentity, rebuilds: rebuilds), .recolor)
            }
        }
    }

    func testAReplacedThemeIsDrawnAgainWithTheSameLayers() {
        XCTAssertEqual(change().step(sameIdentity: false, force: true), .redraw)
        XCTAssertEqual(change().step(sameIdentity: true, force: true), .rebuild(keepsLayout: true))
        XCTAssertEqual(change().step(sameIdentity: false, force: true, rebuilds: true), .rebuild(keepsLayout: true))
    }

    func testAnyOtherDifferenceRebuildsTheLayers() {
        for force in [true, false] {
            for sameIdentity in [true, false] {
                XCTAssertEqual(change(fonts: true).step(sameIdentity: sameIdentity, force: force), .rebuild(keepsLayout: true))
                XCTAssertEqual(change(scale: true).step(sameIdentity: sameIdentity, force: force), .rebuild(keepsLayout: true))
                XCTAssertEqual(change(filter: true).step(sameIdentity: sameIdentity, force: force), .rebuild(keepsLayout: true))
                XCTAssertEqual(change(family: true).step(sameIdentity: sameIdentity, force: force), .rebuild(keepsLayout: false))
                XCTAssertEqual(change(segments: true).step(sameIdentity: sameIdentity, force: force), .rebuild(keepsLayout: false))
            }
        }
    }

    private func skips(force: Bool = false, resizes: Bool = false, wallpaper: Bool = true, reads: Bool = false, provides: Bool = false, look: Bool = true, screen: Bool = false) -> Bool {
        LoomThemeChange.skips(force: force, resizesImages: resizes, sameWallpaper: wallpaper, readsThemeWallpaper: reads, providesWallpaper: provides, sameLook: look, hasScreenWallpaper: screen)
    }

    func testAThemeThatLooksTheSameIsSkippedUnlessForced() {
        XCTAssertTrue(skips())
        XCTAssertFalse(skips(force: true))
        XCTAssertFalse(skips(look: false))
    }

    func testPicturesAndWallpapersThatMayDifferAreDrawnAgain() {
        XCTAssertFalse(skips(resizes: true))
        XCTAssertFalse(skips(wallpaper: false))
        XCTAssertFalse(skips(screen: true))
        XCTAssertFalse(skips(reads: true, provides: true))
        XCTAssertTrue(skips(reads: true))
        XCTAssertTrue(skips(provides: true))
    }

    func testAForcedThemeIsNotCompared() {
        func compares() -> Bool {
            XCTFail("compared")
            return true
        }
        XCTAssertFalse(LoomThemeChange.skips(force: true, resizesImages: false, sameWallpaper: compares(), readsThemeWallpaper: true, providesWallpaper: compares(), sameLook: compares(), hasScreenWallpaper: compares()))
    }
}
