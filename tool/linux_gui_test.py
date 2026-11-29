"""Exercise the release executable on an isolated X11 display and D-Bus."""

import csv
import io
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import time
from pathlib import Path

import gi
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, GLib

from linux_notes_fixture import serve


def run(*args, **kwargs):
    return subprocess.run(args, text=True, check=True, **kwargs)


def wait_for(label, read, timeout=35):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = read()
        if result:
            return result
        time.sleep(0.4)
    raise RuntimeError(f"Timed out waiting for {label}")


class Window:
    def __init__(self, directory, log, *, scale=1):
        self.scale = scale
        self.process = subprocess.Popen([directory / "ownnotes/ownnotes"], stdout=log, stderr=log,
                                        env={**os.environ, "GDK_SCALE": str(scale)})
        self.screenshot = directory / "window.png"
        self.words = []

        def find():
            self.check()
            matches = subprocess.run(
                ["xdotool", "search", "--all", "--onlyvisible", "--pid", str(self.process.pid),
                 "--name", "^OwnNotes$"], capture_output=True, text=True,
            ).stdout.split()
            return matches[-1] if matches else None

        try:
            self.id = wait_for("first native Flutter frame", find, timeout=60)
            self.resize(1000, 680)
            run("xdotool", "windowfocus", "--sync", self.id)
        except BaseException:
            self.stop()
            raise

    def resize(self, width, height):
        pixels = (width * self.scale, height * self.scale)
        run("xdotool", "windowsize", self.id, *map(str, pixels))

        def at_size():
            geometry = run("xdotool", "getwindowgeometry", "--shell", self.id,
                           capture_output=True).stdout.splitlines()
            return f"WIDTH={pixels[0]}" in geometry and f"HEIGHT={pixels[1]}" in geometry

        wait_for(f"GTK window at {width}x{height} and {self.scale}x scale", at_size)
        self.width, self.height = pixels

    def check(self):
        if self.process.poll() is not None:
            raise RuntimeError(f"OwnNotes exited with {self.process.returncode}")

    def stop(self):
        if self.process.poll() is None:
            self.process.terminate()
            try:
                self.process.wait(timeout=6)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()

    def read(self, light_text=False):
        self.check()
        frame = self.screenshot
        if light_text:
            frame = self.screenshot.with_name("light-labels.png")
            run("convert", str(self.screenshot), "-colorspace", "Gray", "-threshold", "98.5%",
                "-negate", str(frame))
        else:
            run("import", "-window", self.id, str(frame))
        tsv = run("tesseract", str(frame), "stdout", "--psm", "11", "tsv",
                  stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout
        self.words = []
        for cell in csv.DictReader(io.StringIO(tsv), delimiter="\t", quoting=csv.QUOTE_NONE):
            value = re.sub("[^a-z0-9]", "", (cell.get("text") or "").lower())
            if value:
                x = int(cell["left"]) + int(cell["width"]) // 2
                y = int(cell["top"]) + int(cell["height"]) // 2
                self.words.append((value, x, y))

    def find(self, phrase, left=0, right=None):
        query = phrase.lower().split()
        words = [word for word in self.words if left <= word[1] < (right or self.width)]
        for i in range(len(words) - len(query) + 1):
            if [w[0] for w in words[i:i + len(query)]] == query:
                return words[i][1:]

    def pane_text(self, phrase, left, right, button=None):
        def locate():
            self.read()
            point = self.find(phrase, left, right)
            if not point:
                self.read(light_text=True)
                point = self.find(phrase, left, right)
            return point

        x, y = wait_for(f'"{phrase}" between x={left} and {right}', locate)
        if button:
            run("xdotool", "mousemove", "--window", self.id, str(x), str(y), "click", str(button))

    def accessible(self, phrase, click):
        desktop = Atspi.get_desktop(0)
        pending = [desktop]
        while pending:
            node = pending.pop()
            try:
                label = (node.get_name() or "").lower()
                if phrase.lower() in label and node.get_state_set().contains(Atspi.StateType.SHOWING):
                    if not click:
                        return True
                    if "Action" in node.get_interfaces():
                        for index in range(Atspi.Action.get_n_actions(node)):
                            if Atspi.Action.get_action_name(node, index).lower() == "tap":
                                if Atspi.Action.do_action(node, index):
                                    return True
                for index in range(node.get_child_count()):
                    child = node.get_child_at_index(index)
                    if child is not None:
                        pending.append(child)
            except GLib.Error:
                # A route transition can dispose a node during traversal.
                continue
        return False

    def drag_splitter(self, label, approximate_x, distance):
        def position(expected_x, radius):
            self.check()
            frame = subprocess.check_output(
                ["import", "-window", self.id, "-depth", "8", "rgb:-"]
            )
            if len(frame) != self.width * self.height * 3:
                return None

            def luminance(x, y):
                start = (self.width * y + x) * 3
                return sum(frame[start:start + 3])

            # The splitter is a vertical line with lighter space on either
            # side. Sample several rows to distinguish it from a text stroke.
            heights = [round(self.height * f) for f in (0.35, 0.45, 0.65, 0.78, 0.88)]
            candidates = []
            for x in range(expected_x - radius, expected_x + radius + 1):
                if all(luminance(x, y) + 45 < min(luminance(x - 4, y), luminance(x + 4, y))
                       for y in heights):
                    candidates.append(x)
            return min(candidates, key=lambda x: abs(x - expected_x)) if candidates else None

        x = wait_for(label, lambda: position(approximate_x, 40))
        y = self.height // 2
        run("xdotool", "mousemove", "--window", self.id, str(x), str(y), "mousedown", "1")
        try:
            for step in range(1, 5):
                run("xdotool", "mousemove", "--window", self.id,
                    str(x + distance * step // 4), str(y))
                time.sleep(0.05)
        finally:
            run("xdotool", "mouseup", "1")

        after = wait_for(f"{label} moved {distance} pixels", lambda: position(x + distance, 3))
        print(f"{label} moved from {x} to {after} in the GTK window.", flush=True)

    def expect(self, phrase, click=False, y_offset=0):
        def locate():
            self.check()
            if self.accessible(phrase, click):
                return True
            self.read()
            point = self.find(phrase)
            if not point:
                normal_words = self.words
                self.read(light_text=True)
                point = self.find(phrase)
                self.words = normal_words + self.words
            if point and click:
                x, y = point
                run("xdotool", "mousemove", "--window", self.id, str(x), str(y + y_offset), "click", "1")
            return point

        try:
            wait_for(f'visible text "{phrase}"', locate)
        except RuntimeError:
            print("Visible words:", " ".join(w[0] for w in self.words), file=sys.stderr)
            raise

    def key(self, value):
        run("xdotool", "key", "--clearmodifiers", value)

    def type(self, value):
        run("xdotool", "type", "--clearmodifiers", "--delay", "35", value)


def register_browser(directory):
    apps = Path(os.environ["XDG_DATA_HOME"]) / "applications"
    # url_launcher uses GIO's default HTTPS handler. The test handler follows
    # the one-time login URL with curl using only the fixture's certificate.
    entry = apps / "ownnotes-test-browser.desktop"
    entry.write_text("[Desktop Entry]\nType=Application\nName=Fixture browser\n"
                     f'Exec=curl --silent --fail --cacert "{directory}/fixture.crt" '
                     '--output /dev/null %u\nMimeType=x-scheme-handler/https;\n')
    run("update-desktop-database", str(apps))
    run("gio", "mime", "x-scheme-handler/https", entry.name)


def stored(directory, content):
    for file in directory.rglob("ownnotes_candidate.sqlite"):
        con = sqlite3.connect(file.as_uri() + "?mode=ro", uri=True)
        try:
            if con.execute("SELECT 1 FROM local_notes WHERE content=?", (content,)).fetchone():
                return True
        finally:
            con.close()
    return False


def exercise(directory, screenshot):
    app_id = "com.nkshub.nextcloudnotes"
    run(directory / "ownnotes/install-desktop.sh")
    data = Path(os.environ["XDG_DATA_HOME"])
    run("desktop-file-validate", data / "applications" / (app_id + ".desktop"))
    assert (data / "icons/hicolor/512x512/apps" / (app_id + ".png")).is_file()
    run("gnome-keyring-daemon", "--unlock", "--components=secrets",
        input="ephemeral-test-key", stdout=subprocess.DEVNULL)
    run("gsettings", "set", "org.gnome.desktop.interface", "toolkit-accessibility", "true")
    run("gdbus", "call", "--session", "--dest", "org.a11y.Bus", "--object-path",
        "/org/a11y/bus", "--method", "org.freedesktop.DBus.Properties.Set",
        "org.a11y.Status", "IsEnabled", "<true>", stdout=subprocess.DEVNULL)
    Atspi.init()
    server, base = serve(directory)
    register_browser(directory)
    with (directory / "app.log").open("w+") as log:
        app = None
        try:
            app = Window(directory, log)
            app.expect("Connect Nextcloud", click=True)
            app.expect("Continue", click=True)
            app.expect("valid HTTPS")
            # The field contains the URL scheme by default.
            app.expect("Server address", click=True, y_offset=18)
            app.key("ctrl+a")
            app.type(base)
            app.key("Return")
            app.expect("Trust and continue", click=True)
            app.expect("Welcome fixture")
            print("GTK login, TLS confirmation, Secret Service and remote library passed.", flush=True)
            app.drag_splitter("Note list divider", 296, 64)
            app.resize(1400, 680)
            app.drag_splitter("Categories divider", 244, 48)
            app.pane_text("Welcome fixture", 285, 660, button=3)
            app.expect("Pin to top", click=True)
            app.pane_text("Welcome fixture", 285, 660, button=3)
            app.expect("Unpin")
            app.key("Escape")
            app.pane_text("Welcome fixture", 285, 660, button=1)
            app.pane_text("Sample notebook", 660, 1400)
            # The leading toolbar button stays put as the left panel changes.
            # Check the list's new position and the open editor after each click.
            for label, left, right, editor in [
                ("Hide categories", 0, 280, 390), ("Show categories", 285, 660, 660),
            ]:
                run("xdotool", "mousemove", "--window", app.id, "28", "27", "click", "1")
                app.pane_text("Welcome fixture", left, right)
                app.pane_text("Sample notebook", editor, 1400)
                print(f'GTK "{label}" kept the selected note open.', flush=True)
            print("GTK secondary click and note pin passed.", flush=True)
            app.pane_text("Second paragraph", 660, 1400, button=1)
            app.key("ctrl+a")
            app.type("Changed paragraph")
            app.key("ctrl+a")
            # These toolbar controls have icons, so address the controls in the
            # fixed 1400 x 680 test window and verify the effect of each click.
            run("xdotool", "mousemove", "--window", app.id, "788", "657", "click", "1")
            app.expect("Bold", click=True)
            formatted = "Sample notebook\n\n**Changed paragraph**"
            wait_for("inline formatting saved as Markdown", lambda: stored(directory, formatted))
            run("xdotool", "mousemove", "--window", app.id, "1300", "66", "click", "1")
            app.pane_text("Sample notebook", 660, 1400, button=1)
            app.key("ctrl+End")
            app.type(" verified")
            app.key("ctrl+s")
            wait_for("full source edit preserved both paragraphs",
                     lambda: stored(directory, formatted + " verified"))
            print("GTK inline paragraph editing, bold formatting and full Markdown source passed.", flush=True)
            app.resize(1000, 680)
            print("GTK list and category splitters responded to pointer drags.", flush=True)
            app.key("ctrl+n")
            app.expect("Markdown text", click=True)
            original = "Linux desktop draft"
            app.type(original)
            app.key("ctrl+s")
            wait_for("first save in SQLite", lambda: stored(directory, original))
            updated = original + " edited"
            app.key("ctrl+End")
            app.type(" edited")
            app.key("ctrl+s")
            wait_for("edited text in SQLite", lambda: stored(directory, updated))
            app.stop()
            server.offline.set()
            app = Window(directory, log, scale=2)
            app.expect("Linux desktop draft", click=True)
            app.expect("edited")
            app.expect("Search notes")
            app.resize(540, 560)
            app.expect("edited")
            app.resize(1000, 680)
            app.expect("Search notes")
            app.expect("edited")
            if not server.restored_auth.wait(25):
                raise RuntimeError("Account credentials were not restored on restart")
            log.seek(0)
            for line in log:
                if ("Unhandled Exception" in line and "NetworkManager" in line or
                        "crashpad_handler" in line and "Permission denied" in line):
                    raise RuntimeError("Runtime integration failed: " + line.strip())
            print("GTK note creation, edit, SQLite persistence and offline restart passed.", flush=True)
        finally:
            if app:
                if app.process.poll() is None and screenshot:
                    run("import", "-window", app.id, str(app.screenshot))
                if screenshot and app.screenshot.is_file():
                    shutil.copyfile(app.screenshot, screenshot)
                app.stop()
            server.shutdown()
            server.server_close()
            if sys.exc_info()[0]:
                log.seek(0)
                for line in log:
                    if "error" in line.lower() or "exception" in line.lower():
                        print(line.rstrip(), file=sys.stderr)


if __name__ == "__main__":
    exercise(Path(sys.argv[1]), sys.argv[2])
