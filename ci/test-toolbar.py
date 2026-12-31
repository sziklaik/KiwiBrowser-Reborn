"""Exercise the phone toolbar on the offline Pixel 5 used by test-startup.sh."""

import os
import re
import struct
import subprocess
import time
import xml.etree.ElementTree as ET
from pathlib import Path

OUT = Path("startup-results")
PACKAGE = "com.kiwibrowser.reborn"


def adb(*args):
    return subprocess.check_output(["adb", *map(str, args)], timeout=25)


def shell(*args):
    return adb("shell", *args).decode().strip()


def snapshot(name, delay=1.5):
    time.sleep(delay)
    dest = OUT / f"toolbar-{name}"
    dest.with_suffix(".png").write_bytes(adb("exec-out", "screencap", "-p"))
    # Retry a missing UI tree only, never the action that preceded it.
    remote = "/sdcard/kiwi-toolbar-test.xml"
    for attempt in range(3):
        try:
            shell("rm", "-f", remote)
            shell("uiautomator", "dump", remote)
            xml = adb("exec-out", "cat", remote)
            tree = ET.fromstring(xml)
            dest.with_suffix(".xml").write_bytes(xml)
            if any(n.get("package") == PACKAGE for n in tree.iter("node")):
                return tree
        except (ET.ParseError, subprocess.SubprocessError):
            if attempt == 2:
                raise
        time.sleep(2)
    raise RuntimeError(f"No browser window after {name}")


def find(tree, label):
    for node in tree.iter("node"):
        if node.get("package") != PACKAGE:
            continue
        rid = node.get("resource-id", "")
        if rid.endswith("/" + label) or label in (
            node.get("text"),
            node.get("content-desc"),
        ):
            # Settings categories can repeat a preference title.
            if label == "Privacy and security" and rid != "android:id/title":
                continue
            return node
    return None


def bounds(tree, label):
    node = find(tree, label)
    if node is None:
        raise AssertionError(f"Missing control: {label}")
    return tuple(map(int, re.findall(r"\d+", node.get("bounds"))))


def tap(tree, label, name, delay=1.5):
    left, top, right, bottom = bounds(tree, label)
    shell("input", "tap", (left + right) // 2, (top + bottom) // 2)
    return snapshot(name, delay)


def scroll_to(tree, label, name):
    for i in range(4):
        if find(tree, label) is not None:
            return tree
        shell("input", "swipe", 770, 1600, 770, 690, 500)
        tree = snapshot(f"{name}-{i}")
    bounds(tree, label)
    return tree


def back(name):
    shell("input", "keyevent", "KEYCODE_BACK")
    return snapshot(name, 3)


def surface_fraction(raw, area, dark):
    # AVD screencap returns RGBA or RGBX with a 12/16-byte header.
    w, h, fmt = struct.unpack_from("<III", raw)
    offset = len(raw) - w * h * 4
    if fmt not in (1, 2) or offset not in (12, 16):
        raise ValueError(f"Unsupported screen buffer {w}x{h} format={fmt}")
    x1, y1, x2, y2 = area
    if not (0 <= x1 < x2 <= w and 0 <= y1 < y2 <= h):
        raise ValueError(area)
    hits = total = 0
    for y in range(y1, y2, 5):
        for x in range(x1, x2, 5):
            p = offset + 4 * (y * w + x)
            rgb = raw[p : p + 3]
            hits += (max(rgb) == 0) if dark else (min(rgb) > 210)
            total += 1
    return hits / total


def check_surface(tree, area, dark, minimum):
    fraction = surface_fraction(adb("exec-out", "screencap"), bounds(tree, area), dark)
    print(f"{area}: {fraction:.1%} {'black' if dark else 'light'}", flush=True)
    if fraction < minimum:
        raise AssertionError(f"Unexpected {area} background")


def early_focus_frame(x, y):
    # screencap produces one immutable frame. Timestamp the first pixels on
    # the device, before writing the rest of the 10 MB buffer or using ADB.
    path = "/data/local/tmp/kiwi-focus.raw"
    try:
        timings = shell(
            "set -e; cat /proc/uptime; "
            f"input tap {x} {y}; cat /proc/uptime; sleep 0.10; "
            "screencap | { "
            f"dd bs=1 count=64 of={path} 2>/dev/null; "
            f"cat /proc/uptime; cat >> {path}; }}"
        )
        start, tapped, captured = (
            float(line.split()[0]) for line in timings.splitlines()
        )
        print(
            f"Device input {tapped - start:.2f}s, capture after tap "
            f"{captured - tapped:.2f}s, upper bound {captured - start:.2f}s",
            flush=True,
        )
        # A late frame could let the old 225 ms (2.25 s at 10x) animation pass.
        if not start <= tapped < captured or captured - start >= 0.75:
            raise AssertionError("Could not sample within the URL animation window")
        return adb("exec-out", "cat", path)
    finally:
        shell("rm", "-f", path)


def check_focus(tree):
    initial = bounds(tree, "location_bar")
    field = bounds(tree, "url_bar")
    x, y = (field[0] + field[2]) // 2, (field[1] + field[3]) // 2
    # Probe the start of the added width and the gap between the two icons.
    # A slow transition can reach the first strip well before the second.
    gap = bounds(tree, "menu_button")[0]
    strips = (
        (initial[2] + 8, y - 25, initial[2] + 38, y + 25),
        (gap + 4, y - 25, gap + 34, y + 25),
    )
    before = adb("exec-out", "screencap")
    # The startup harness normally disables Android animations. Magnify a
    # regression in the URL width transition (225 ms would become 2.25 s).
    original = shell("settings", "get", "global", "animator_duration_scale")
    try:
        shell("settings", "put", "global", "animator_duration_scale", "10")
        time.sleep(1)
        if float(shell("settings", "get", "global", "animator_duration_scale")) != 10:
            raise AssertionError("Could not verify animator scale")
        early = early_focus_frame(x, y)
        focused = snapshot("focused", 3)
        final = adb("exec-out", "screencap")
        url_bar = find(focused, "url_bar")
        if url_bar is None or url_bar.get("focused") != "true":
            raise AssertionError("URL field did not gain focus")
        if bounds(focused, "location_bar")[2] <= initial[2]:
            raise AssertionError("Field did not expand past the tab switcher")
        for strip in strips:
            start = surface_fraction(before, strip, True)
            a = surface_fraction(early, strip, True)
            b = surface_fraction(final, strip, True)
            print(
                f"URL x={strip[0]}: before={start:.2f} early={a:.2f} final={b:.2f}",
                flush=True,
            )
            if start - b < 0.5 or abs(a - b) > 0.1:
                raise AssertionError("Unexpected intermediate URL width")
    finally:
        shell("settings", "put", "global", "animator_duration_scale", original)
    tree = back("blur")
    if (
        find(tree, "menu_button") is None
        or bounds(tree, "location_bar")[2] != initial[2]
    ):
        tree = back("keyboard-hidden")
    bounds(tree, "tab_switcher_button")
    if bounds(tree, "location_bar")[2] != initial[2]:
        raise AssertionError("Toolbar did not recover its initial width")
    return tree


def main():
    if (
        os.environ.get("ANDROID_SERIAL") != "emulator-5554"
        or shell("getprop", "ro.kernel.qemu") != "1"
    ):
        raise RuntimeError("Only run on the disposable startup AVD")
    if shell("settings", "get", "global", "airplane_mode_on") != "1":
        raise RuntimeError("Expected the offline browser test")
    menu = tap(snapshot("start"), "menu_button", "menu")
    settings = tap(scroll_to(menu, "Settings", "more"), "Settings", "settings", 5)
    settings = scroll_to(settings, "Toolbar", "appearance")
    controls = tap(settings, "Toolbar", "controls")
    for title in (
        "Toolbar always on screen",
        "Tab switcher long click menu",
        "Swipe-up to open tab switcher",
        "Voice search",
        "Bottom toolbar",
    ):
        bounds(controls, title)
    tap(controls, "Tab switcher long click menu", "long-press-enabled")
    settings = scroll_to(back("settings-again"), "Theme", "appearance-again")
    themes = tap(settings, "Theme", "themes")
    light = tap(
        themes, "light" if find(themes, "light") is not None else "Light", "light", 5
    )
    check_surface(light, "recycler_view", False, 0.55)
    dark = tap(light, "dark" if find(light, "dark") is not None else "Dark", "dark", 5)
    check_surface(dark, "recycler_view", True, 0.55)
    # The category header and the clickable preference share their title.
    # A partially visible Clear browsing data row can precede the target.
    settings = scroll_to(back("dark-settings"), "Privacy and security", "privacy")
    bounds(settings, "Clear browsing data")
    privacy = tap(settings, "Privacy and security", "privacy", 4)
    bounds(privacy, "Close all tabs")
    back("back-to-main")
    browser = back("dark-browser")
    check_surface(browser, "toolbar", True, 0.12)
    browser = check_focus(browser)
    x1, y1, x2, y2 = bounds(browser, "tab_switcher_button")
    x, y = (x1 + x2) // 2, (y1 + y2) // 2
    shell("input", "swipe", x, y, x, y, 850)
    popup = snapshot("long-press")
    bounds(popup, "New tab")
    bounds(popup, "New Incognito tab")
    print("Light/dark surfaces, URL focus, privacy and tab menu passed")


if __name__ == "__main__":
    main()
