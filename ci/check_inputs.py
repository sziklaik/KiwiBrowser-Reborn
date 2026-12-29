"""Audit Kiwi's Android input lists after overlaying the Chromium checkout."""
import os
import re
import sys
from pathlib import Path


def android_path(root, path):
    return root / path[2:] if path.startswith("//") else root / "chrome/android" / path


def inputs(root):
    android = root / "chrome/android"
    for group in ("sources", "resources"):
        name = f"kiwi_java_{group}"
        manifest = android / f"chrome_java_{group}.gni"
        data = re.sub(r"(?m)#.*$", "", manifest.read_text(encoding="utf-8"))
        block = re.search(rf"(?ms)^\s*{name}\s*=\s*\[([^\]]*)\]", data)
        if not block:
            raise ValueError(f"Missing {name} list in {manifest}")
        # A local Android path and a //chrome/android/ path can denote
        # the same file. Each Kiwi input must be listed only once.
        rest = data[: block.start()] + data[block.end() :]
        other_paths = re.findall(r'(?m)^\s*"([^"$]+)"\s*,?\s*$', rest)
        seen = {android_path(root, path) for path in other_paths}
        items = [line.strip() for line in block[1].splitlines() if line.strip()]
        for item in items:
            literal = re.fullmatch(r'"([^"$]+)"\s*,?', item)
            if not literal:
                raise ValueError(f"Unsupported input in {name}: {item}")
            path = android_path(root, literal[1])
            if path in seen:
                raise ValueError(f"Duplicate Android input in {manifest}: {path}")
            seen.add(path)
            yield path
        if group == "resources":
            # The resource packager also rejects files absent from the GN list.
            res = android / "java/res"
            unlisted = sorted(
                path.relative_to(root).as_posix()
                for path in res.glob("*/*")
                if path.suffix in {".xml", ".png", ".webp"} and path not in seen
            )
            if unlisted:
                raise ValueError(
                    f"{len(unlisted)} resources absent from {manifest}:\n"
                    + "\n".join(unlisted)
                )


def main(root):
    files = sorted(set(inputs(root)))
    missing = [p.relative_to(root).as_posix() for p in files if not p.is_file()]
    message = f"Kiwi Android inputs: {len(missing)} missing out of {len(files)}"
    print(message)
    for path in missing:
        print(f"  {path}")
    if os.getenv("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as summary:
            print(f"### {message}", file=summary)
            if missing:
                print("\n```\n" + "\n".join(missing) + "\n```", file=summary)
    return int(bool(missing))


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1])))
