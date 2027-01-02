"""Use the same isolated page helper and world allocation in both engines."""

from pathlib import Path
import re
import sys


def main():
    source = Path(sys.argv[1]) / "chrome/browser/android/kiwi_app_menu_bridge.cc"
    scripts = re.findall(r'std::u16string js = (uR"JS\(.*?\)JS");', source.read_text(), re.S)
    if len(scripts) != 1:
        raise ValueError("Expected one Kiwi page preferences helper")
    # Keep the JS literal byte-for-byte identical to the one under the Node test.
    Path("kiwi/page_preferences.h").write_text(
        "#pragma once\nnamespace kiwi {\n"
        "inline constexpr char16_t kPagePreferences[] = " + scripts[0] + ";\n}\n"
    )


if __name__ == "__main__":
    main()
