#!/usr/bin/env python3
import colorsys, json, math, pathlib, re, shutil, struct, sys, zlib
from posixpath import normpath

HERE = pathlib.Path(__file__).resolve().parent
SCREENS = {
    "chatlist.list": "packages/ChatListUI/Sources/ChatListUI/Loom",
    "settings.root": "packages/SettingsUI/Sources/SettingsUI/Loom",
    "peer.info.page": "packages/PeerInfoUI/Sources/PeerInfoUI/Loom",
    "chat.history.list.drawn": "packages/ChatUI/Sources/ChatUI/Loom",
}
RESOURCES = "packages/LoomTelegram/Sources/LoomTelegram/Resources"
APPEARANCE = "packages/TelegramTheme/Sources/TelegramTheme/Appearance.swift"
HOOKS = "packages/TelegramTheme/Sources/TelegramTheme/TelegramThemeHooks.swift"
ICONS = "packages/TelegramTheme/Sources/TelegramTheme/Icons"
INSTALL = "Telegram-Mac/packages-integration/hooks/LoomUIInstall.swift"
ROWS = "packages/ChatListUI/Sources/ChatListUI/ChatListLoomRowsImages.swift"
PALETTES = "packages/ColorPalette/Sources/ColorPalette/Palettes"
CONTEXT = "Telegram-Mac/packages-integration/hooks/LoomUIContextExtensions.swift"
THEMES = {"Current": "day", "Day": "day", "Night": "nightAccent"}
STRINGS = "Telegram-Mac/en.lproj/Localizable.strings"
THEME = "tools/loom/theme/themes.json"
MEDIA = {"gif:sample": "sample.gif", "video:sample": "sample.webm", "sticker:sample": "plane.tgs"}
CUSTOM = {
    "verifyDialog": ("iconVerifyDialog", "accent", "circle:#ffffff:4:16"), "verifyDialogActive": ("iconVerifyDialog", "palette.listSelectionText", "circle:palette.accentSelect:4:16"), "locationPin": ("iconLocationPin", "accentText", "circle:accent:0:40"),
    "settingsPremium": ("iconPremiumSettings", "#ffffff", "round:#8a6cff:0:24"), "sentFailed": ("iconMessageSentFailed", None, None),
    "peerMediaDownloadFilePause": ("iconPipPause", "accent", None),
}


def tint(text):
    text = text.strip()
    if text.startswith(".palette("):
        name = re.search(r"\\\.(\w+)", text)[1]
        return "palette." + name
    if text.startswith(".alpha("):
        name, k = re.search(r"\\\.(\w+), ([\d.]+)", text).groups()
        return f"palette.{name}@{k}"
    if text.startswith(".fixed("):
        code = re.search(r"0x([0-9a-f]{6})", text)
        return "#" + code[1] if code else "#ffffff"
    if text == ".darkerGrayIcon":
        return "grayIcon.darker"
    return "palette.underSelectedColor" if text == ".selectedBadgeBg" else None


def recipes(source):
    made = {}
    groups = source[source.index("let assetGroups"):source.index("for (tint, flipV, entries) in assetGroups")]
    for head, flip, body in re.findall(r"\n        \((\.[^\n]*?), (true|false), \[\n(.*?)\n        \]\)", groups, re.S):
        for key, image in re.findall(r"\(\.(\w+), \.(\w+)\)", body):
            made[key] = {"image": image, "tint": tint(head), "flip": flip == "true"}
    single = source[source.index("let singleAssets"):source.index("for (key, image, tint, flipV, flipH, zoom)")]
    for key, image, color, flip, mirror, zoom in re.findall(r"\(\.(\w+), \.(\w+), (\.\w+\(.*?\)), (true|false), (true|false), ([\d.]+)\)", single):
        made[key] = {"image": image, "tint": tint(color), "flip": flip == "true", "mirror": mirror == "true", "zoom": float(zoom)}
    pairs = source[source.index("let grayTabPairs"):source.index("for (normal, active, image) in grayTabPairs")]
    for normal, active, image in re.findall(r"\(\.(\w+), \.(\w+), \.(\w+)\)", pairs):
        made[normal] = {"image": image, "tint": "grayIcon@0.8"}
        made[active] = {"image": image, "tint": "grayIcon.darker"}
    settings = source[source.index("let settingsPaired"):source.index("let settingsSolo")]
    for normal, active, image in re.findall(r"\(\.(\w+), \.(\w+), \.(\w+)\)", settings):
        made[normal] = {"image": image, "plate": "square:#ffffff:3:24", "upright": True}
        made[active] = {"image": image, "tint": "accentText", "plate": "square:accent:3:24", "upright": True}
    solo = source[source.index("let settingsSolo"):source.index("for (key, image) in settingsSolo")]
    for key, image in re.findall(r"\(\.(\w+), \.(\w+)\)", solo):
        made[key] = {"image": image, "plate": "square:#ffffff:3:24", "upright": True}
    profile = source[source.index("let profileIcons"):source.index("for (key, image) in profileIcons")]
    for key, image in re.findall(r"\(\.(\w+), \.(\w+)\)", profile):
        made[key] = {"image": image, "tint": "accent", "upright": True}
    for key, (image, color, plate) in CUSTOM.items():
        made[key] = {"image": image, "tint": color, "plate": plate, "upright": True}
    return made


def mapping(root):
    themed = recipes((root / APPEARANCE).read_text(encoding="utf-8"))
    assets = dict(re.findall(r'case (\w+) = "([^"]+)"', (root / HOOKS).read_text(encoding="utf-8")))
    source = (root / INSTALL).read_text(encoding="utf-8")
    source = source[source.index("private let loomBaseDirectIcons"):source.index("private var bundledIconsTheme")]
    upright = source[source.index("loomBaseUprightIcons"):source.index("private let loomBaseAssets")]
    icon_key = r'\("(icon\.[\w.]+)", (?:TelegramIconsTheme\.Key)?\.(\w+)(?=[,)])'
    inline_upright = re.findall(r'\bin\s*\[([^]]*)\]\s*\{\s*table\[name\]\s*=\s*\.uprightIcon\(key\)', source)
    upright_keys = set(re.findall(icon_key, "\n".join([upright, *inline_upright])))
    icons = {}

    def add(name, recipe, turned):
        asset = assets.get(recipe["image"])
        if not asset:
            return
        entry = {"file": asset + ".svg"}
        for key in ("tint", "plate", "mirror"):
            if recipe.get(key):
                entry[key] = recipe[key]
        if recipe.get("zoom", 1) != 1:
            entry["zoom"] = recipe["zoom"]
        if not recipe.get("upright") and recipe.get("flip", False) != turned:
            entry["flip"] = True
        icons[name] = entry

    for name, key in re.findall(icon_key, source):
        if key in themed:
            add(name, themed[key], (name, key) in upright_keys)
        elif key in assets:
            add(name, {"image": key}, False)
    rows = (root / ROWS).read_text(encoding="utf-8")
    for name, key, turned in re.findall(r'\("(\w+)", \.(\w+), (true|false)\)', rows[rows.index("func namedImages(icons"):]):
        if key in themed:
            add("icon.chatList" + name, themed[key], turned == "true")
    for color, body in re.findall(r"\((\.\w+(?:\([^\n]*?\))?), \[((?:\n            )?\(\"icon\..*?)\]\)", source, re.S):
        for name, image in re.findall(r'\("(icon\.[\w.]+)", \.(\w+)\)', body):
            add(name, {"image": image, "tint": tint(color)}, False)
        for name, asset in re.findall(r'\("(icon\.[\w.]+)", "(\w+)"\)', body):
            icons[name] = {"file": asset + ".svg", **({"tint": tint(color)} if tint(color) else {})}
    for name, asset, color in re.findall(r'\("(icon\.[\w.]+)", "(\w+)", (\.\w+(?:\(.*?\)+)?)\)', source):
        icons[name] = {"file": asset + ".svg", **({"tint": tint(color)} if tint(color) else {})}
    icons["next"] = {"file": "Icon_GeneralNext.svg", "tint": "palette.grayText@0.5"}
    icons["check"] = {"file": "Icon_UsernameAvailability.svg", "tint": "accent"}
    icons["icon.peerCheck"] = icons["check"]
    icons["icon.peerPremium"] = {"file": "Icon_Peer_Premium.svg", "tint": "accent"}
    icons["icon.peerPremiumActive"] = {"file": "Icon_Peer_Premium.svg", "tint": "accentText"}
    return icons


def peer_preview(text):
    mock = json.loads(text)
    for scenario in mock.get("scenarios", {}).values():
        for row in scenario.get("state", {}).get("rows", []):
            card = row.get("card")
            if card and card.get("icon") == "" and card.get("fill") == "#ffffffff":
                card["fill"] = "card"
                if card.get("separator") == "#e0e0e0ff":
                    card["separator"] = "separator"
    return json.dumps(mock, ensure_ascii=False, indent=1) + "\n"


def closure(root: pathlib.Path, screens: dict[str, str]) -> dict[str, str]:
    found: dict[str, str] = {}
    sources: dict[str, pathlib.Path] = {}
    queue = []
    for name, folder in screens.items():
        base = (root / folder).resolve()
        path = pathlib.PurePosixPath(f"{name}.loom")
        queue.append((base, path, path))
    while queue:
        folder, source, path = queue.pop()
        file = (folder / source).resolve()
        if not file.is_relative_to(folder) or file == folder:
            continue
        name = path.as_posix()
        if path.is_absolute() or ".." in path.parts:
            raise ValueError(f"Импорт {name} выходит за каталог фикстур")
        if name in sources:
            if sources[name] != file:
                raise ValueError(f"Два источника для {name}: {sources[name]} и {file}")
            continue
        sources[name] = file
        text = file.read_text(encoding="utf-8")
        found[name] = text
        parent = pathlib.PurePosixPath(file.parent.relative_to(folder))
        for value in re.findall(
            r'^[ \t]*import[ \t]+[^"\r\n]*"(\.{1,2}/[^"\\:\x00-\x1f]+\.loom)"', text, re.MULTILINE
        ):
            module = pathlib.PurePosixPath(normpath(parent / value))
            target = pathlib.PurePosixPath(normpath(path.parent / value))
            queue.append((folder, module, target))
    for name, folder in screens.items():
        screen = pathlib.PurePosixPath(f"{name}.loom")
        if screen.as_posix() not in sources:
            continue
        path = screen.with_suffix(".mock.json")
        mock = root / folder / path
        if mock.exists():
            found[path.as_posix()] = mock.read_text(encoding="utf-8")
    return found


def themes(root):
    base = json.loads((root / THEME).read_text(encoding="utf-8"))
    source = (root / CONTEXT).read_text(encoding="utf-8")
    source = source[source.index("static func telegramColors"):]
    source = source[:source.index("\n    }\n")]
    for name, file in THEMES.items():
        palette = json.loads((root / PALETTES / f"{file}.json").read_text(encoding="utf-8"))["colors"]

        def code(value):
            value = value[0] if isinstance(value, list) else value
            if found := re.fullmatch(r"(darker|lighter)\(#(\w{6}), ([\d.]+)\)", value):
                h, l, v = colorsys.rgb_to_hsv(*(int(found[2][i:i + 2], 16) / 255 for i in (0, 2, 4)))
                k = 1 - float(found[3]) if found[1] == "darker" else 1 + float(found[3])
                value = "#" + "".join(format(round(c * 255), "02x") for c in colorsys.hsv_to_rgb(h, l, min(1, v * k)))
            color, _, alpha = value.partition(":")
            return color + format(round(float(alpha or 1) * 255), "02x")

        fields = {key: code(value) for key, value in palette.items()}
        for key in ("underSelectedColor", "listSelectionText", "listSelectionGrayText"):
            fields.setdefault(key, "#ffffffff")
        fields.setdefault("listSelectionBackground", fields["accentSelect"])
        colors = base[name]["colors"]
        for key, body in re.findall(r'"(\w+)": (.*?)(?=, "|,?\n)', source):
            body = body.split(" : ")[-1] if body.startswith("colors.hasSubtle") or body.startswith("colors.parent") else body
            found = re.fullmatch(r"colors\.(\w+)(?:\.withAlphaComponent\(([\d.]+)\))?", body)
            fixed = re.fullmatch(r"(?:NS|Platform)Color\(0x(\w{6})\)", body)
            if found and found[1] in fields:
                colors.setdefault(key, fields[found[1]] if not found[2] else fields[found[1]][:7] + format(round(float(found[2]) * 255), "02x"))
            elif fixed:
                colors.setdefault(key, "#" + fixed[1] + "ff")
        for key, value in fields.items():
            colors["palette." + key] = value
            colors.setdefault(key, value)
    return base


def bubble(path, outgoing):
    width, height, radius, tail, grid = 96, 80, 32, 12, 4

    def inside(x, y):
        x = width - x if outgoing else x
        if height - 28 <= y <= height and tail - tail * ((y - height + 28) / 28) ** 3 <= x <= tail + radius:
            return True
        cx, cy = min(max(x, tail + radius), width - radius), min(max(y, radius), height - radius)
        return x >= tail and (x - cx) ** 2 + (y - cy) ** 2 <= radius ** 2

    def alpha(x, y):
        hits = sum(inside(x + (i + 0.5) / grid, y + (j + 0.5) / grid) for i in range(grid) for j in range(grid))
        return (255, 255, 255, round(hits * 255 / grid ** 2))

    png(path, width, height, alpha)


def landscape(path):
    width, height = 520, 390

    def ridge(x, base, size, seed):
        return base - size * sum(math.sin(x / width * f * math.pi + seed * f) / f for f in (2, 5, 11, 23))

    def at(x, y):
        t = y / height
        color = [a + (b - a) * min(1, t * 1.6) for a, b in zip((88, 92, 164), (255, 176, 128))]
        glow = max(0, 1 - math.hypot(x - 350, y - 190) / 170)
        color = [255, 236, 190] if math.hypot(x - 350, y - 190) < 34 else [c + (g - c) * glow * 0.6 for c, g in zip(color, (255, 220, 160))]
        for base, size, seed, shade in ((250, 34, 1.3, (150, 96, 128)), (290, 30, 2.9, (92, 66, 112)), (335, 22, 4.7, (44, 38, 74))):
            edge = min(1, max(0, y - ridge(x, base, size, seed)))
            color = [c + (s - c) * edge for c, s in zip(color, shade)]
        return (*(round(min(255, max(0, c))) for c in color), 255)

    png(path, width, height, at)


def png(path, width, height, pixel):
    rows = b"".join(b"\0" + b"".join(bytes(pixel(x, y)) for x in range(width)) for y in range(height))

    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))

    head = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head) + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))


def fresh(folder):
    if folder.exists():
        shutil.rmtree(folder)
    folder.mkdir(parents=True)
    return folder


def localized_lines(lines, text):
    words = set(re.findall(r"[\w.]+", text))
    words |= {word.removesuffix("_other") for word in words}
    kept = []
    for line in lines:
        match = re.match(r'\s*"([^"]+)"\s*=\s*"', line)
        if match:
            key = match[1]
            if key in words or re.sub(r"_(countable|zero|one|two|few|many|other|\d)$", "", key) in words:
                kept.append(line.strip())
    return [re.sub(r'"\s*=\s*"', '" = "', line, count=1) for line in kept if line.endswith(";")]


def main():
    if len(sys.argv) < 2:
        sys.exit("usage: sync-fixtures.py <telegram repository> [output folder [screen=folder ...]]")
    root = pathlib.Path(sys.argv[1]).resolve()
    output = pathlib.Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else HERE
    custom = dict(item.split("=", 1) for item in sys.argv[3:])
    screens = closure(root, custom or SCREENS)
    peer = "peer.info.page.mock.json"
    if not custom and peer in screens:
        screens[peer] = peer_preview(screens[peer])
    fixtures = output / "fixtures"
    fixtures.mkdir(parents=True, exist_ok=True)
    for name, text in screens.items():
        target = fixtures / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")
    assets = output / "assets"
    prelude = fresh(assets / "prelude")
    resources = root / RESOURCES
    for file in [*resources.glob("*.loom"), *resources.glob("*.json"), *resources.glob("families/*.loom"), *resources.glob("modules/*.loom")]:
        if file.name.endswith(".test.loom"):
            continue
        target = prelude / file.relative_to(resources)
        target.parent.mkdir(exist_ok=True)
        shutil.copy(file, target)
    text = "\n".join([*screens.values(), *(f.read_text(encoding="utf-8") for f in prelude.rglob("*.loom")), *(f.read_text(encoding="utf-8") for f in fixtures.glob("*.json"))])
    (fresh(assets / "theme") / "themes.json").write_text(json.dumps(themes(root), indent=1), encoding="utf-8")

    icons = fresh(assets / "icons")
    index = mapping(root)
    files = {entry["file"] for entry in index.values()} | {name + ".svg" for name in re.findall(r"theme:(\w+)", text)}
    files |= {name + ".svg" for name in re.findall(r"\b((?:Icon|Wallet)_\w+)", text)}
    missing = sorted(name for name in files if not (root / ICONS / name).exists())
    for name in files - set(missing):
        shutil.copy(root / ICONS / name, icons / name)
    index = {name: entry for name, entry in sorted(index.items()) if entry["file"] not in missing}
    (icons / "icons.json").write_text(json.dumps(index, indent=0, sort_keys=True), encoding="utf-8")

    raw = (root / STRINGS).read_bytes()
    lines = raw.decode("utf-16" if raw[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8").splitlines()
    kept = localized_lines(lines, text)
    (assets / "Localizable.strings").write_text("\n".join(kept) + "\n", encoding="utf-8")

    media = fresh(assets / "media")
    for file in set(MEDIA.values()):
        shutil.copy(HERE.parent / "media/fixtures" / file, media / file)
    landscape(media / "landscape.png")
    bubble(media / "bubble.in.png", False)
    bubble(media / "bubble.out.png", True)
    (media / "media.json").write_text(json.dumps({**MEDIA, "photo:sample": "landscape.png", "bubble.in": "bubble.in.png", "bubble.out": "bubble.out.png"}, indent=2), encoding="utf-8")
    print(f"{len(screens)} screen files, {len(index)} icons, {len(kept)} strings; no drawing for: {', '.join(missing) or 'none'}")


if __name__ == "__main__":
    main()
