"""Exercise the phone toolbar on the offline Pixel 5 used by test-startup.sh."""

import json
import os
import re
import struct
import subprocess
import tempfile
import time
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

OUT = Path("startup-results")
PACKAGE = "com.kiwibrowser.reborn"
PERMISSIONS = (
    "com.google.android.permissioncontroller",
    "com.android.permissioncontroller",
)
PICKERS = ("com.google.android.documentsui", "com.android.documentsui")


def adb(*args):
    return subprocess.check_output(["adb", *map(str, args)], timeout=25)


def shell(*args):
    return adb("shell", *args).decode().strip()


def snapshot(name, delay=1.5, packages=(PACKAGE,)):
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
            if any(n.get("package") in packages for n in tree.iter("node")):
                return tree
        except (ET.ParseError, subprocess.SubprocessError):
            if attempt == 2:
                raise
        time.sleep(2)
    raise RuntimeError(f"Missing {packages} window after {name}")


def find(tree, label):
    for node in tree.iter("node"):
        if node.get("package") != PACKAGE:
            continue
        rid = node.get("resource-id", "")
        if (
            rid == label
            or rid.endswith("/" + label)
            or label
            in (
                node.get("text"),
                node.get("content-desc"),
            )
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


def require_offline_emulator():
    if (
        os.environ.get("ANDROID_SERIAL") != "emulator-5554"
        or shell("getprop", "ro.kernel.qemu") != "1"
    ):
        raise RuntimeError("Only run on the disposable startup AVD")
    if shell("settings", "get", "global", "airplane_mode_on") != "1":
        raise RuntimeError("Expected the offline browser test")


def deny_permission(tree):
    for node in tree.iter("node"):
        if node.get("package") in PERMISSIONS and node.get("resource-id", "").endswith(
            "/permission_deny_button"
        ):
            left, top, right, bottom = map(int, re.findall(r"\d+", node.get("bounds")))
            shell("input", "tap", (left + right) // 2, (top + bottom) // 2)
            return True
    return False


def open_settings(tree, name):
    menu = tap(tree, "menu_button", name + "-menu")
    left, top, right, bottom = bounds(
        scroll_to(menu, "Settings", name + "-more"), "Settings"
    )
    shell("input", "tap", (left + right) // 2, (top + bottom) // 2)
    settings = snapshot(name, 5, (PACKAGE,) + PERMISSIONS)
    # Android 13+ can repeat the notification question on the first new activity.
    if any(
        "send you notifications" in n.get("text", "") for n in settings.iter("node")
    ):
        if not deny_permission(settings):
            raise AssertionError("Missing notification denial button")
        return snapshot(name + "-resumed", 3)
    return settings


def checked(tree, title):
    # A preference title and its checkbox are siblings in different containers.
    node = find(tree, title)
    rows = {child: parent for parent in tree.iter() for child in parent}
    while node is not None:
        controls = [n for n in node.iter("node") if n.get("checkable") == "true"]
        if len(controls) == 1:
            return controls[0].get("checked") == "true"
        if len(controls) > 1:
            break
        node = rows.get(node)
    raise AssertionError(f"No checkbox for {title}")


def check_shortcuts(settings):
    label = "Toolbar shortcut"
    options = tap(scroll_to(settings, label, "shortcuts"), label, "choices")
    for title in (
        "Based on your usage",
        "New tab",
        "Share",
        "Voice search",
        "Translate",
        "Add to bookmarks",
        "Extensions",
        "Reachability",
        "Create action",
    ):
        options = scroll_to(options, title, "choices-more")
    selected = tap(options, "Extensions", "selected")
    if not checked(selected, "Extensions") or checked(selected, "Based on your usage"):
        raise AssertionError("Selecting Extensions must replace the automatic shortcut")
    settings = back("settings-shortcut")
    access = tap(
        scroll_to(settings, "Accessibility", "access"), "Accessibility", "access"
    )
    rewrap = "Text rewrap / reflow"
    access = scroll_to(access, rewrap, "rewrap")
    if checked(access, rewrap):
        raise AssertionError("Reflow should be opt-in")
    if not checked(tap(access, rewrap, "rewrap-enabled"), rewrap):
        raise AssertionError("Reflow switch did not change")
    settings = back("settings-rewrap")
    access = tap(settings, "Accessibility", "access-again")
    if not checked(scroll_to(access, rewrap, "rewrap-again"), rewrap):
        raise AssertionError("Reflow switch was not saved")
    return back("settings-access")


def verify_shortcut(tree, expected):
    shortcut = find(tree, "optional_toolbar_button")
    if shortcut is None or expected != shortcut.get("content-desc"):
        raise AssertionError(f"Expected active toolbar shortcut {expected}")
    if shortcut.get("enabled") != "true":
        raise AssertionError("Shortcut disabled")
    if shortcut.get("clickable") != "true" or shortcut.get("long-clickable") != "true":
        raise AssertionError("Shortcut is missing a tap or long-press action")


def long_press(tree, label, name):
    x1, y1, x2, y2 = bounds(tree, label)
    x, y = (x1 + x2) // 2, (y1 + y2) // 2
    shell("input", "swipe", x, y, x, y, 850)
    return snapshot(name, 3)


def check_extension_button(browser):
    choices = long_press(browser, "optional_toolbar_button", "edit-shortcut")
    bounds(choices, "Toolbar shortcut")
    choices = scroll_to(choices, "Extensions", "selected-after-theme")
    if not checked(choices, "Extensions"):
        raise AssertionError("Theme change lost the active shortcut")
    browser = back("shortcut-resumed")
    verify_shortcut(browser, "Extensions")

    # Start on a different document so an unresponsive icon cannot pass this check.
    tap(browser, "url_bar", "input-version")
    shell("input", "text", "chrome://version/")
    shell("input", "keyevent", "KEYCODE_ENTER")
    version = snapshot("version", 6)
    if "version" not in find(version, "url_bar").get("text", ""):
        raise AssertionError("Could not navigate away from the Extensions page")
    verify_shortcut(version, "Extensions")
    opened = tap(version, "optional_toolbar_button", "shortcut-extensions", 12)
    opened = wait_for_web_node(opened, "devMode", "shortcut-extensions")
    wait_for_web_node(opened, "Open Chrome Web Store", "shortcut-store")
    print("Shortcut long-press, selection and Extensions navigation passed", flush=True)


def save_fields(editor, values, prefix):
    for index, value in enumerate(values):
        fields = [
            node
            for node in editor.iter("node")
            if node.get("class") == "android.widget.EditText"
            and node.get("package") == PACKAGE
        ]
        if len(fields) != 2:
            raise AssertionError("Missing form fields")
        left, top, right, bottom = map(
            int, re.findall(r"\d+", fields[index].get("bounds"))
        )
        shell("input", "tap", (left + right) // 2, (top + bottom) // 2)
        time.sleep(1)
        shell("input", "text", value)
        editor = snapshot(f"{prefix}-editor-{index}")
    return tap(editor, "button1", prefix + "-saved")


def restart_browser(name):
    # Restart the disposable AVD's test browser while retaining the settings.
    shell("am", "force-stop", PACKAGE)
    subprocess.run(
        [
            "adb",
            "shell",
            "am",
            "start",
            "-W",
            "-a",
            "android.intent.action.MAIN",
            "-c",
            "android.intent.category.LAUNCHER",
            "-p",
            PACKAGE,
        ],
        timeout=60,
        check=True,
    )
    return snapshot(name + "-restart", 18)


def switch_layout(tree, title, name):
    settings = open_settings(tree, name + "-settings")
    key = "Tab switcher"
    choices = tap(scroll_to(settings, key, name + "-scroll"), key, name + "-choices")
    prompt = tap(scroll_to(choices, title, name + "-more"), title, name + "-selected")
    tap(prompt, "button2", name + "-later")
    return restart_browser(name)


def tab_labels(tree):
    view = find(tree, "tab_list_view")
    if view is None:
        raise AssertionError("Missing tab overview")
    return " ".join(
        text
        for node in view.iter("node")
        for text in (node.get("text"), node.get("content-desc"))
        if text
    ).lower()


def check_page_corners(tree, name):
    cards = [
        node
        for node in find(tree, "tab_list_view").iter("node")
        if node.get("resource-id", "").endswith("/card_view")
        and node.get("selected") == "true"
    ]
    if len(cards) != 1:
        raise AssertionError(f"Expected a single selected {name} card")
    left, top, right, bottom = bounds(cards[0], "card_view")
    _, start, _, end = bounds(tree, "tab_list_view")
    if name == "horizontal" and bottom - top < 0.9 * (end - start):
        raise AssertionError("Horizontal preview does not use the available height")

    # The legacy frame uses the same neutral palette for every page, even
    # when the selected page and the surface share the same background.
    raw = adb("exec-out", "screencap")
    width, height, fmt = struct.unpack_from("<III", raw)
    offset = len(raw) - width * height * 4
    if fmt not in (1, 2) or offset not in (12, 16):
        raise ValueError(f"Unexpected screencap format {fmt}")

    def color(x):
        if not (0 <= x < width and 0 <= top + 2 < height):
            raise AssertionError("Card outside screenshot")
        i = offset + 4 * (width * (top + 2) + x)
        return tuple(raw[i : i + 3])

    header = color((left + right) // 2)
    corners = [color(left + 2), color(right - 3)]
    if min(header) < 245 or max(header) - min(header) > 4:
        raise AssertionError(f"Expected a white {name} header, found {header}")
    x1, _, x2, _ = bounds(cards[0], "tab_thumbnail")
    if name != "horizontal" and abs((x2 - x1) / width - 0.9) > 0.015:
        raise AssertionError(f"Unexpected {name} preview width: {x2 - x1}/{width}")
    if any(max(abs(a - b) for a, b in zip(header, c)) > 8 for c in corners):
        raise AssertionError(f"{name} corners {corners} differ from header {header}")
    # The Extensions fixture has a light page down to the last row. A short
    # grid thumbnail previously exposed a large block of the selection color.
    lower = (left + 32, bottom - 80, right - 32, bottom - 32)
    light = surface_fraction(raw, lower, False)
    if light < 0.9:
        raise AssertionError(f"Truncated {name} preview, lower strip {light:.1%} light")
    print(
        f"Square {name} header {header}, corners {corners}, lower strip {light:.1%}",
        flush=True,
    )


def check_stack_actions(tree):
    menu = tap(tree, "menu_button", "stack-menu")
    bounds(menu, "Clear data")
    stack = back("stack-dismiss")
    # Tap a title exposed by the overlap, then switch back to the second tab.
    for title, expected in (("About Version", "version"), ("Extensions", "extensions")):
        page = tap(stack, title, "stack-select-" + expected, 4)
        url = find(page, "url_bar")
        if url is None or expected not in url.get("text", "").lower():
            raise AssertionError(f"Could not select the {expected} page in the stack")
        stack = tap(page, "tab_switcher_button", "stack-return-" + expected, 4)
    print("Stack menu and both exposed titles passed", flush=True)


def verify_cards(tree, name):
    if name in ("default", "original", "vertical") and "version" not in tab_labels(
        tree
    ):
        raise AssertionError(f"First title clipped in the {name} stack")
    cards = [
        list(map(int, re.findall(r"\d+", node.get("bounds"))))
        for node in find(tree, "tab_list_view").iter("node")
        if node.get("resource-id", "").endswith("/card_view")
    ]
    if len(cards) != 2:
        raise AssertionError(f"Expected two {name} cards: {cards}")
    first, second = sorted(cards)
    if name == "grid":
        valid = first[1] == second[1] and first[2] <= second[0]
    else:
        valid = first[0] == second[0] and first[1] < second[1] < first[3]
    if not valid:
        raise AssertionError(f"Unexpected {name} card positions: {cards}")


def verify_centered_card(tree, expected):
    view = find(tree, "tab_list_view")
    left, _, right, _ = bounds(tree, "tab_list_view")
    for node in view.iter("node"):
        if not node.get("resource-id", "").endswith("/card_view"):
            continue
        x1, _, x2, _ = map(int, re.findall(r"\d+", node.get("bounds")))
        if abs(x1 + x2 - left - right) > 4:
            continue
        title = find(node, "tab_title")
        if title is not None and expected in title.get("text", "").lower():
            selected = node.get("selected") == "true"
            if selected != (expected == "extensions"):
                raise AssertionError(f"Swiping changed the selection on {expected}")
            return
    raise AssertionError(f"Expected {expected} in the center, got {tab_labels(tree)}")


def check_tab_styles():
    require_offline_emulator()
    page = snapshot("tabs-start")
    tap(page, "url_bar", "tabs-address")
    shell("input", "text", "chrome://version/")
    shell("input", "keyevent", "KEYCODE_ENTER")
    version = snapshot("tabs-version", 6)
    if "version" not in find(version, "url_bar").get("text", ""):
        raise AssertionError("Missing version tab")
    menu = tap(version, "menu_button", "tabs-menu")
    page = tap(
        scroll_to(menu, "Extensions", "tabs-scroll"), "Extensions", "tabs-other", 10
    )
    for title, name in (
        ("Default", "default"),
        ("Original (vertical, same as old Chromium)", "original"),
        ("Vertical (supports tab groups)", "vertical"),
        ("Grid (supports tab groups)", "grid"),
        ("List", "list"),
        ("Horizontal (same as old Chromium)", "horizontal"),
    ):
        if name != "default":
            page = switch_layout(page, title, name)
        overview = tap(page, "tab_switcher_button", "overview-" + name, 5)
        if name in ("default", "original", "vertical", "horizontal"):
            check_page_corners(overview, name)
        if name == "horizontal":
            # Preserve the first failure, and collect subsequent pages too. This
            # distinguishes an incorrect opening position from a failed swipe.
            failures = []

            def check_page(tree, expected, step):
                try:
                    verify_centered_card(tree, expected)
                except AssertionError as error:
                    failures.append(f"{step}: {error}")
                print(f"{step} shows {tab_labels(tree)}", flush=True)

            check_page(overview, "extensions", "opening")
            shell("input", "swipe", 195, 660, 955, 660, 380)
            check_page(snapshot("horizontal-previous", 3), "version", "previous")
            shell("input", "swipe", 925, 660, 140, 660, 380)
            check_page(snapshot("horizontal-next", 3), "extensions", "next")
            # Leaving the overview with a different card centered is not a selection.
            shell("input", "swipe", 195, 660, 955, 660, 380)
            check_page(snapshot("horizontal-unselected", 3), "version", "unselected")
            active = back("horizontal-unselected-closed")
            again = tap(active, "tab_switcher_button", "horizontal-reopen", 5)
            check_page(again, "extensions", "reopen")
            if failures:
                raise AssertionError(" / ".join(failures))
        else:
            labels = tab_labels(overview)
            if "extensions" not in labels:
                raise AssertionError(f"{name} lost the active tab: {labels}")
            if name == "list":
                bounds(overview, "end_button")
            else:
                verify_cards(overview, name)
                if name == "default":
                    check_stack_actions(overview)
        page = back(name + "-closed")
        bounds(page, "url_bar")
        if find(page, "url_bar").get("text", "").rstrip("/") != "chrome://extensions":
            raise AssertionError(f"{name} changed the selected tab without a tap")
        print(f"Tab layout {name} passed", flush=True)

    check_bottom_toolbar(page)


def check_bottom_toolbar(page):
    require_offline_emulator()
    settings = open_settings(page, "bottom-settings")
    toolbar = tap(scroll_to(settings, "Toolbar", "bottom-scroll"), "Toolbar", "bottom")
    prompt = tap(toolbar, "Bottom toolbar", "bottom-prompt")
    tap(prompt, "button2", "bottom-later")
    page = restart_browser("bottom")
    if bounds(page, "url_bar")[1] < 1600:
        raise AssertionError("Address bar did not move to the bottom on the Pixel 5")
    bounds(page, "tab_switcher_button")
    print("Bottom address bar survived a cold restart", flush=True)


def check_desktop(tree):
    tablet = switch_layout(tree, "Desktop (like on a computer)", "desktop")
    bounds(tablet, "url_bar")
    bounds(tablet, "menu_button")
    verify_shortcut(tablet, "Custom action")
    if "/article.html" not in find(tablet, "url_bar").get("text", ""):
        raise AssertionError("Desktop mode lost the page selected before relaunch")
    _, container_top, _, container_bottom = bounds(tablet, "control_container")
    _, top, _, bottom = bounds(tablet, "toolbar")
    if top - container_top < 60 or container_bottom - container_top < 1.4 * (
        bottom - top
    ):
        raise AssertionError("Missing tab strip above the address bar")
    print("Desktop tab strip survived a cold restart", flush=True)


def check_site_tile():
    require_offline_emulator()
    page = snapshot("tile-home")
    editor = tap(page, "Add new website", "tile-editor")
    saved = save_fields(editor, ("KiwiSite", "http://127.0.0.1:18791/"), "tile")
    label = "KiwiSite" if find(saved, "KiwiSite") is not None else "KiwiSite, 127.0.0.1"
    tap(saved, label, "tile-navigation", 6)


def check_page_actions():
    require_offline_emulator()
    log = OUT / "fixture.log"
    settings = open_settings(snapshot("site"), "site-settings")
    label = "Toolbar shortcut"
    options = tap(scroll_to(settings, label, "site-scroll"), label, "site-choices")
    create = "Create action"
    editor = tap(scroll_to(options, create, "site-create"), create, "editor")
    choices = save_fields(
        editor, ("Marker", "document.body.textContent=739139"), "script"
    )
    scroll_to(choices, "Marker", "new-action")
    back("back-to-settings")
    page = back("site-return")
    verify_shortcut(page, "Custom action")
    if "GET /clicked.txt " in log.read_text():
        raise AssertionError("Action ran before the tap")
    page = tap(page, "optional_toolbar_button", "site-clicked", 4)
    if not re.search(r'GET /clicked\.txt HTTP/\S+" 200', log.read_text()):
        raise AssertionError("The page did not observe the explicit toolbar action")
    tap(page, "url_bar", "input-amp")
    shell("input", "text", "http://127.0.0.1:18791/amp.html")
    shell("input", "keyevent", "KEYCODE_ENTER")
    direct = snapshot("canonical", 10)
    requests = log.read_text()
    if (
        requests.count("GET /amp.html ") != 1
        or requests.count("GET /article.html ") != 1
    ):
        raise AssertionError("Expected one AMP visit and one canonical navigation")
    url = find(direct, "url_bar")
    if url is None or "/article.html" not in url.get("text", ""):
        raise AssertionError("Canonical URL did not replace the AMP URL")
    print("Explicit custom action and AMP page replacement passed", flush=True)
    check_desktop(direct)
    if log.read_text().count("GET /clicked.txt ") != 1:
        raise AssertionError("The toolbar action must run only on the explicit tap")


def wait_for_web_node(tree, label, name):
    # Chromium populates the WebView accessibility tree asynchronously.
    # A dump can return a complete toolbar with an empty document subtree.
    for attempt in range(4):
        if find(tree, label) is not None:
            return tree
        tree = snapshot(f"{name}-document-{attempt}", 2)
    bounds(tree, label)
    return tree


def picker_target(tree, *labels):
    for node in tree.iter("node"):
        if node.get("package") not in PICKERS:
            continue
        if node.get("text") in labels or node.get("content-desc") in labels:
            x1, y1, x2, y2 = map(int, re.findall(r"\d+", node.get("bounds")))
            if x1 < x2 and y1 < y2:
                return (x1 + x2) // 2, (y1 + y2) // 2
    return None


def choose_zip(picker, filename):
    # A new emulator can show either Recents or the Downloads folder.
    point = picker_target(picker, filename)
    if point is None:
        roots = picker_target(picker, "Show roots", "Show navigation drawer")
        if roots is None:
            raise AssertionError("Missing document picker navigation")
        shell("input", "tap", *roots)
        drawer = snapshot("roots", 2, PICKERS)
        downloads = picker_target(drawer, "Downloads")
        if downloads is None:
            raise AssertionError("Missing Downloads in picker")
        shell("input", "tap", *downloads)
        picker = snapshot("downloads", 3, PICKERS)
        point = picker_target(picker, filename)
    if point is None:
        raise AssertionError("Missing test ZIP in picker")
    shell("input", "tap", *point)


def check_extension_zip():
    require_offline_emulator()
    name = "Kiwi Fixture"
    filename = "fixture.zip"
    remote = "/sdcard/Download/" + filename
    # Build a local MV3 extension with no host or API permissions.
    with tempfile.TemporaryDirectory() as work:
        path = Path(work) / filename
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr(
                "manifest.json",
                json.dumps(
                    {
                        "name": name,
                        "manifest_version": 3,
                        "version": "1.0",
                        "action": {"default_popup": "popup.html"},
                    }
                ),
            )
            archive.writestr(
                "popup.html",
                "<!doctype html><title>Local action opened</title><p>Popup loaded</p>",
            )
        adb("push", path, remote)
    shell(
        "am",
        "broadcast",
        "-a",
        "android.intent.action.MEDIA_SCANNER_SCAN_FILE",
        "-d",
        "file://" + remote,
    )
    page = wait_for_web_node(snapshot("extensions"), "devMode", "extensions")
    dev = tap(page, "devMode", "developer", 4)
    if find(dev, "loadUnpacked") is not None:
        left, top, right, bottom = bounds(dev, "loadUnpacked")
        shell("input", "tap", (left + right) // 2, (top + bottom) // 2)
    else:
        # Some ARM bridge builds drop the WebView's children after a DOM
        # update. Use the measured button center only on this Pixel 5 AVD.
        if (
            bounds(dev, "Extensions") != (0, 348, 1080, 2277)
            or find(dev, "url_bar").get("text", "").rstrip("/") != "chrome://extensions"
        ):
            raise AssertionError("Unexpected extension page geometry")
        shell("input", "tap", 636, 590)
    # A ZIP must open DocumentsUI without requesting camera or microphone access.
    dialog = snapshot("archive-picker", 5, PICKERS + PERMISSIONS)
    if any(n.get("package") in PERMISSIONS for n in dialog.iter("node")):
        raise AssertionError("Unexpected permission request during archive selection")
    print("Document picker opened without a capture permission request", flush=True)
    choose_zip(dialog, filename)
    installed = snapshot("installed", 12)

    settings = open_settings(installed, "extension-settings")
    label = "Toolbar shortcut"
    options = tap(scroll_to(settings, label, "zip-scroll"), label, "zip-choices")
    tap(scroll_to(options, "Extensions", "zip-more"), "Extensions", "zip-selected")
    back("zip-settings")
    browser = back("zip-return")
    verify_shortcut(browser, "Extensions")
    actions = tap(browser, "optional_toolbar_button", "zip-actions", 3)
    # The native menu is populated from enabled extensions for this exact tab.
    # A disabled item on the WebUI management page cannot satisfy this check.
    bounds(actions, name)
    bounds(actions, "Manage extensions")
    print("Local MV3 ZIP installed from Android's document picker", flush=True)
    browser = restart_browser("extension")
    verify_shortcut(browser, "Extensions")
    actions = tap(browser, "optional_toolbar_button", "restored-actions", 3)
    bounds(actions, name)
    popup = tap(actions, name, "zip-popup", 10)
    wait_for_web_node(popup, "Local action opened", "popup")
    print("Local extension launched from the toolbar shortcut", flush=True)


def stack_cards(tree):
    view = find(tree, "tab_list_view")
    if view is None:
        raise AssertionError("Lost the tab overview")
    cards = [
        node
        for node in view.iter("node")
        if node.get("resource-id", "").endswith("/card_view")
    ]
    return sorted(cards, key=lambda node: bounds(node, "card_view")[1])


def check_dark_stack(browser):
    stack = tap(browser, "tab_switcher_button", "stack-dark-open", 5)
    # The Extensions action may reuse a tab. Add local documents until the
    # offline test has three previews and two independently measurable gaps.
    for i in range(2):
        if len(stack_cards(stack)) >= 3:
            break
        new = tap(stack, "new_tab_view", f"stack-new-{i}", 4)
        for label in ("search_box_text", "search_box", "url_bar"):
            if find(new, label) is not None:
                tap(new, label, f"stack-input-{i}")
                break
        else:
            raise AssertionError("Cannot find the new tab search box")
        shell("input", "text", "chrome://version/")
        shell("input", "keyevent", "KEYCODE_ENTER")
        page = snapshot(f"stack-document-{i}", 6)
        stack = tap(page, "tab_switcher_button", f"stack-added-{i}", 4)

    stack = snapshot("stack-dark", 2)
    cards = stack_cards(stack)
    selected = [c.get("selected") for c in cards]
    if len(cards) != 3 or selected.count("true") != 1:
        raise AssertionError(f"Expected three pages and one selected tab: {selected}")

    raw = adb("exec-out", "screencap")
    width = struct.unpack_from("<I", raw)[0]
    tops = []
    for card in cards:
        left, top, _, bottom = bounds(card, "card_view")
        start, _, end, _ = bounds(card, "tab_title")
        x1, y1, x2, _ = bounds(card, "tab_thumbnail")
        if abs((x2 - x1) / width - 0.9) > 0.015 or abs(width - x1 - x2) > 3:
            raise AssertionError(f"Unexpected preview edges {x1} to {x2} of {width}")
        header = surface_fraction(raw, (start, top + 5, end, y1 - 5), True)
        strip = (left + 2, top + 4, x1, min(bottom, y1 + 60))
        edge = surface_fraction(raw, strip, True)
        print(
            f"Dark stack y={top}, black header {header:.1%}, black edge {edge:.1%}, "
            f"preview {x2 - x1}/{width}, selected={card.get('selected')}",
            flush=True,
        )
        if header < 0.72 or edge < 0.90:
            raise AssertionError("Colored page header or frame in dark mode")
        tops.append(top)
    _, start, _, end = bounds(stack, "tab_list_view")
    gap = tops[-1] - tops[0]
    if not 0.56 < gap / (end - start) < 0.72:
        raise AssertionError(f"Unexpected three-page spacing: {tops}")

    subprocess.run(["bash", "ci/touch-test/run.sh", "stack"], check=True, timeout=90)
    pinched = snapshot("stack-pinched", 3)
    after = stack_cards(pinched)
    if [c.get("selected") for c in after] != selected:
        raise AssertionError("Pinching selected or dismissed a tab")
    new_gap = bounds(after[-1], "card_view")[1] - bounds(after[0], "card_view")[1]
    if not 0 < new_gap < 0.9 * gap:
        raise AssertionError(f"Pinching did not reduce spacing: {gap} to {new_gap}")
    closed = tap(pinched, "action_button", "stack-closed", 5)
    if len(stack_cards(closed)) != 2:
        raise AssertionError("Close button did not remove exactly one page")
    print(f"Pinch {gap} to {new_gap}, selection preserved and close passed", flush=True)


def main():
    require_offline_emulator()
    settings = open_settings(snapshot("start"), "settings")
    settings = scroll_to(settings, "Toolbar", "appearance")
    controls = tap(settings, "Toolbar", "controls")
    for title in (
        "Do not delete address bar content",
        "Toolbar always on screen",
        "Tab switcher long click menu",
        "Swipe-up to open tab switcher",
        "Voice search",
        "Bottom toolbar",
    ):
        bounds(controls, title)
    tap(controls, "Tab switcher long click menu", "long-press-enabled")
    settings = check_shortcuts(back("settings-again"))
    settings = scroll_to(settings, "Theme", "appearance-again")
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
    for title in ("Protect incognito windows", "Remove AMP"):
        if not checked(privacy, title):
            raise AssertionError(f"Unexpected initial setting for {title}")
        disabled = tap(privacy, title, title.split()[0] + "-off")
        if checked(disabled, title):
            raise AssertionError(f"Could not disable {title}")
        privacy = tap(disabled, title, title.split()[0] + "-on")
        if not checked(privacy, title):
            raise AssertionError(f"Could not re-enable {title}")
    settings = back("back-to-main")
    settings = scroll_to(settings, "Toolbar", "dark-appearance")
    controls = tap(settings, "Toolbar", "controls-dark")
    if not checked(controls, "Tab switcher long click menu"):
        raise AssertionError("Theme change lost the tab switcher long-press setting")
    back("dark-main")
    browser = back("dark-browser")
    verify_shortcut(browser, "Extensions")
    check_surface(browser, "toolbar", True, 0.12)
    browser = check_focus(browser)
    popup = long_press(browser, "tab_switcher_button", "long-press")
    bounds(popup, "New tab")
    bounds(popup, "New Incognito tab")
    browser = back("popup-closed")
    verify_shortcut(browser, "Extensions")
    check_extension_button(browser)
    restored = restart_browser("dark-shortcut")
    verify_shortcut(restored, "Extensions")
    check_surface(restored, "toolbar", True, 0.12)
    settings = open_settings(restored, "identity-settings")
    about = "About Kiwi Browser Reborn"
    bounds(scroll_to(settings, about, "identity-scroll"), about)
    print("Reborn name in Settings verified", flush=True)
    if os.environ.get("CHECK_SITE_MENU") != "true":
        check_dark_stack(back("stack-return-browser"))
    print(
        "Toolbar, shortcut, reflow, light/dark, URL focus, privacy and tab menu passed"
    )


if __name__ == "__main__":
    if os.environ.get("CHECK_BOTTOM") == "true":
        require_offline_emulator()
        check_bottom_toolbar(snapshot("bottom-start"))
    elif os.environ.get("CHECK_TAB_STYLES") == "true":
        check_tab_styles()
    elif os.environ.get("CHECK_EXTENSION_ZIP") == "true":
        check_extension_zip()
    elif os.environ.get("CHECK_TILE") == "true":
        check_site_tile()
    elif os.environ.get("CHECK_SITE_MENU") == "true":
        check_page_actions()
    else:
        main()
