import hashlib
import os
import struct
import subprocess
import sys
import tempfile
import threading
import zlib
from pathlib import Path

import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib

PORTAL = "org.freedesktop.portal.Desktop"
PREVIEWER = "org.gnome.NautilusPreviewer"
THUMBNAILER = "org.freedesktop.thumbnails.Thumbnailer1"
SIZES = {"normal": (128, 90), "large": (256, 180), "x-large": (512, 360), "xx-large": (1024, 720)}
GREEN = '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><rect width="16" height="16" fill="#0a0"/></svg>'


def png(width, height, texts):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = (b"\0" + bytes((10, 20, 30)) * width) * height
    text = b"".join(chunk(b"tEXt", f"{key}\0{value}".encode("latin-1")) for key, value in texts.items())
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + text + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


class Portal(dbus.service.Object):
    @dbus.service.method(PORTAL.replace("Desktop", "Settings"), in_signature="ss", out_signature="v")
    def Read(self, namespace, key):
        if (namespace, key) != ("org.gnome.desktop.interface", "icon-theme"):
            raise dbus.DBusException("no such setting", name=PORTAL.replace("Desktop", "Error.NotFound"))
        return dbus.String("Check", variant_level=1)


class Thumbnailer(dbus.service.Object):
    requests = 0

    @dbus.service.method(THUMBNAILER, in_signature="asasssu", out_signature="u")
    def Queue(self, uris, types, flavor, scheduler, previous):
        Thumbnailer.requests += 1
        handle = Thumbnailer.requests
        GLib.timeout_add(100, self.make, str(uris[0]), str(types[0]), str(flavor), handle)
        return dbus.UInt32(handle)

    @dbus.service.method(THUMBNAILER, in_signature="u")
    def Dequeue(self, handle):
        pass

    @dbus.service.signal(THUMBNAILER, signature="u")
    def Finished(self, handle):
        pass

    def make(self, uri, kind, flavor, handle):
        assert kind == "application/pdf", kind
        path = GLib.filename_from_uri(uri)[0]
        assert GLib.filename_to_uri(path) == uri, uri
        folder = Path(os.environ["XDG_CACHE_HOME"], "thumbnails", flavor)
        folder.mkdir(parents=True, exist_ok=True)
        texts = {"Thumb::URI": uri, "Thumb::MTime": str(int(os.stat(path).st_mtime))}
        (folder / (hashlib.md5(uri.encode()).hexdigest() + ".png")).write_bytes(png(*SIZES[flavor], texts))
        self.Finished(dbus.UInt32(handle))
        return False


class Previewer(dbus.service.Object):
    shown = []

    @dbus.service.method(PREVIEWER + "2")
    def ShowFile(self, uri, parent, close, token=None):
        if token is not None:
            raise dbus.DBusException("expected (ssb)", name="org.freedesktop.DBus.Error.InvalidArgs")
        assert (parent, close) == ("", False), (parent, close)
        Previewer.shown.append(GLib.filename_from_uri(str(uri))[0])
        self.change(True)
        if len(Previewer.shown) == 2:
            GLib.timeout_add(100, self.change, False)

    @dbus.service.signal(dbus.PROPERTIES_IFACE, signature="sa{sv}as")
    def PropertiesChanged(self, interface, changed, removed):
        pass

    def change(self, visible):
        self.PropertiesChanged(PREVIEWER + "2", {"Visible": dbus.Boolean(visible)}, dbus.Array([], signature="s"))
        return False


def serve(command):
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    names = [dbus.service.BusName(name, bus) for name in (PORTAL, THUMBNAILER, PREVIEWER)]
    services = [Portal(bus, "/org/freedesktop/portal/desktop"), Thumbnailer(bus, "/org/freedesktop/thumbnails/Thumbnailer1"), Previewer(bus, "/org/gnome/NautilusPreviewer")]
    loop, codes = GLib.MainLoop(), []

    def run():
        codes.append(subprocess.run(command, env=dict(os.environ, LOOM_FILES_SMOKE="1")).returncode)
        GLib.idle_add(loop.quit)

    threading.Thread(target=run, daemon=True).start()
    loop.run()
    assert codes == [0], codes
    assert Thumbnailer.requests == 1, f"{Thumbnailer.requests} requests, expected 1"
    assert len(Previewer.shown) == 2 and Previewer.shown[0].endswith("Отчёт #1.pdf"), Previewer.shown
    assert len(names) == len(services)
    print("files: ok")


def main():
    if os.environ.get("LOOM_FILES_SESSION"):
        return serve(sys.argv[1:])
    with tempfile.TemporaryDirectory() as folder:
        data = Path(folder, "data")
        for path, text in {"mime/globs2": "50:application/pdf:*.pdf\n", "icons/Check/scalable/application-pdf.svg": GREEN,
                           "icons/Check/index.theme": "[Icon Theme]\nName=Check\nDirectories=scalable\n[scalable]\nSize=16\nMinSize=8\nMaxSize=512\nType=Scalable\n"}.items():
            (data / path).parent.mkdir(parents=True, exist_ok=True)
            (data / path).write_text(text)
        environment = dict(os.environ, XDG_DATA_HOME=str(data), XDG_CACHE_HOME=str(Path(folder, "cache")), LOOM_FILES_SESSION="1")
        return subprocess.run(["dbus-run-session", "--", sys.executable, "-B", __file__, *sys.argv[1:]], env=environment).returncode


if __name__ == "__main__":
    sys.exit(main())
