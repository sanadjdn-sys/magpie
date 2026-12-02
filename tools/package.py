#!/usr/bin/env python3
"""Builds Magpie.zip, the folder a player drops into Interface/AddOns.

The zip holds the tidy layout: the update scripts and Magpie.toc at the top,
the addon's code in Code, its data in Data and its icons in Media. The old
flat files kept in the repository for updaters older than 0.7.0 are left out.

Usage:
  python3 tools/package.py OUT.zip [--appdata FILE]

--appdata puts a downloaded price file in place of the placeholder.
"""
import argparse
import pathlib
import zipfile

ADDON = pathlib.Path(__file__).resolve().parent.parent / "addon" / "Magpie"
TOP = (".bat", ".command")


def files(appdata=None):
    """Yields (name inside the zip, path on disk)."""
    yield "Magpie/Magpie.toc", ADDON / "Code" / "Magpie.toc"
    for path in sorted(ADDON.iterdir()):
        if path.is_file() and path.suffix in TOP:
            yield f"Magpie/{path.name}", path
    for folder in ("Code", "Data", "Media"):
        for path in sorted((ADDON / folder).iterdir()):
            if path.name == "Magpie.toc":
                continue
            source = appdata if appdata and path.name == "AppData.lua" else path
            yield f"Magpie/{folder}/{path.name}", pathlib.Path(source)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out")
    parser.add_argument("--appdata")
    args = parser.parse_args()
    with zipfile.ZipFile(args.out, "w", zipfile.ZIP_DEFLATED) as archive:
        for name, path in files(args.appdata):
            archive.write(path, name)
    print(f"Wrote {args.out}")


if __name__ == "__main__":
    main()
