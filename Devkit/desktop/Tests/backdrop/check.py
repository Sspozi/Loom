import pathlib
import subprocess
import sys
import tempfile

SCREEN = """
state tab = 0
ZStack {
    Rect().fill("#285da8").frame(width: 120, height: 80)
    Rect().fill("#e07b36").frame(width: 40, height: 80)
    Rect().frame(width: 120, height: 80)BACKDROP
    Rect().fill("#ffffff66").frame(width: 120, height: 12)
    Segments(titles: ["A", "B"], binding: $tab).frame(width: 96, height: 32)BACKDROP
    Path("M0 0 L32 0 L16 32 Z").fill("#00000000").frame(width: 32, height: 32)OUTLINE
}
"""


def main(app):
    folder = pathlib.Path(app)
    program = next(p for p in (folder / "LoomDesktop.exe", folder / "LoomDesktop") if p.exists())
    with tempfile.TemporaryDirectory() as work:
        screen = pathlib.Path(work, "screen.loom")

        def render(name, backdrop="", outline=""):
            shot = pathlib.Path(work, name + ".png")
            screen.write_text(SCREEN.replace("BACKDROP", backdrop).replace("OUTLINE", outline), encoding="utf-8")
            subprocess.run([program, screen, "--size", "120x80", "--shot", shot], check=True, timeout=120)
            return shot.read_bytes()

        clear = render("clear")
        if render("menu", '.backdrop(material: "menu")') == clear:
            sys.exit("Missing menu backdrop")
        if render("outline", outline='.backdrop(material: "variableBlur", tint: "#5d8ce8")') != clear:
            sys.exit("Unsupported variable blur tinted the path")
        edges = [render(fade, f'.backdrop(material: "variableBlur", blur: 4, fade: "{fade}", edgeSize: 40)') for fade in ("top", "bottom")]
        if edges != [clear, clear] and (clear in edges or edges[0] == edges[1]):
            sys.exit("A variable blur did not follow its edge")


if __name__ == "__main__":
    main(sys.argv[1])
