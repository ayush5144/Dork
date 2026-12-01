#!/usr/bin/env python3
"""Writes Resources/THIRD_PARTY_NOTICES.txt: the licenses of everything built into Dork.app.

Dork's own code is MIT (LICENSE). Dork.app also contains libghostty, which brings in the
libraries and fonts listed below. Their license texts are read from the exact archives
Ghostty's build downloaded (Zig's cache, by the hashes in vendor/ghostty's build.zig.zon
files), so the notices always match what was built.

Which components are in the app was checked against the release binary: FreeType, HarfBuzz,
fontconfig, libxml2 and the emoji fonts are not (macOS provides those), so they are not listed.

Run after updating the Ghostty submodule:  scripts/third-party-notices.py
(It needs libghostty built once, so Zig has downloaded the dependencies.)
"""
import os
import re
import sys
import tarfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GHOSTTY = os.path.join(ROOT, "vendor", "ghostty")
CACHE = os.path.join(os.environ.get("ZIG_GLOBAL_CACHE_DIR", os.path.expanduser("~/.cache/zig")), "p")
OUT = os.path.join(ROOT, "Resources", "THIRD_PARTY_NOTICES.txt")


def zon(path, name):
    """(url, hash) of dependency `name` in a build.zig.zon file."""
    text = open(os.path.join(GHOSTTY, path), encoding="utf-8").read()
    match = re.search(r"\." + re.escape(name) + r"\s*=\s*\.\{(.*?)\}", text, re.S)
    if not match:
        sys.exit(f"{name} not found in {path}")
    body = match.group(1)
    url = re.search(r'\.url\s*=\s*"([^"]+)"', body)
    digest = re.search(r'\.hash\s*=\s*"([^"]+)"', body)
    return (url.group(1) if url else None), digest.group(1)


def from_cache(digest, member):
    """A file from a dependency, from Zig's cache (an archive or an unpacked folder)."""
    folder = os.path.join(CACHE, digest)
    if os.path.isdir(folder):
        return open(os.path.join(folder, member), encoding="utf-8", errors="replace").read()
    archive = folder + ".tar.gz"
    if not os.path.exists(archive):
        sys.exit(f"{digest} is not in {CACHE}. Build libghostty once so Zig downloads it.")
    with tarfile.open(archive) as tar:
        for name in (f"{digest}/{member}", member):
            try:
                return tar.extractfile(name).read().decode("utf-8", "replace")
            except KeyError:
                continue
    sys.exit(f"{member} not found in {archive}")


def repo_file(path):
    return open(os.path.join(GHOSTTY, path), encoding="utf-8", errors="replace").read()


def simdutf_notice():
    """simdutf is vendored as one header; keep its license notice block."""
    header = repo_file("pkg/simdutf/vendor/simdutf.h")
    version = re.search(r'#define SIMDUTF_VERSION "([^"]+)"', header)
    return (f"simdutf {version.group(1) if version else ''} is dual-licensed under the MIT License and the\n"
            "Apache License 2.0 (https://github.com/simdutf/simdutf); Dork uses it under the MIT License:\n\n"
            + MIT_TEXT.replace("<COPYRIGHT>", "Copyright 2021 The simdutf authors"))


MIT_TEXT = """<COPYRIGHT>

Permission is hereby granted, free of charge, to any person obtaining a copy of this software
and associated documentation files (the "Software"), to deal in the Software without
restriction, including without limitation the rights to use, copy, modify, merge, publish,
distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the
Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or
substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING
BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM,
DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
"""


def dep(zon_path, name, member):
    url, digest = zon(zon_path, name)
    return url, lambda: from_cache(digest, member)


# (component, license, source, text loader)
COMPONENTS = [
    ("Ghostty (libghostty)", "MIT", "https://github.com/ghostty-org/ghostty", lambda: repo_file("LICENSE")),
    ("JetBrains Mono (font)", "SIL Open Font License 1.1", *dep("build.zig.zon", "jetbrains_mono", "OFL.txt")),
    ("Symbols Nerd Font (font)", "MIT", *dep("build.zig.zon", "nerd_fonts_symbols_only", "LICENSE")),
    ("libxev", "MIT", *dep("build.zig.zon", "libxev", "LICENSE")),
    ("zig-objc", "MIT", *dep("build.zig.zon", "zig_objc", "LICENSE")),
    ("uucode", "MIT", *dep("build.zig.zon", "uucode", "LICENSE.md")),
    ("z2d", "Mozilla Public License 2.0 (source: the URL below)", *dep("build.zig.zon", "z2d", "LICENSE")),
    ("zf", "MIT", *dep("build.zig.zon", "zf", "LICENSE")),
    ("libvaxis", "MIT", *dep("build.zig.zon", "vaxis", "LICENSE")),
    ("Oniguruma", "BSD 2-Clause", *dep("pkg/oniguruma/build.zig.zon", "oniguruma", "COPYING")),
    ("simdutf", "MIT (or Apache 2.0)", "https://github.com/simdutf/simdutf", simdutf_notice),
    ("Highway", "BSD 3-Clause (or Apache 2.0)", *dep("pkg/highway/build.zig.zon", "highway", "LICENSE-BSD3")),
    ("zlib", "zlib License", *dep("pkg/zlib/build.zig.zon", "zlib", "LICENSE")),
    ("libpng", "PNG Reference Library License 2", *dep("pkg/libpng/build.zig.zon", "libpng", "LICENSE")),
    ("Wuffs", "MIT (or Apache 2.0)", *dep("pkg/wuffs/build.zig.zon", "wuffs", "LICENSE-MIT")),
    ("glslang", "BSD 3-Clause and others (see text)", *dep("pkg/glslang/build.zig.zon", "glslang", "LICENSE.txt")),
    ("SPIRV-Cross", "Apache 2.0", *dep("pkg/spirv-cross/build.zig.zon", "spirv_cross", "LICENSE")),
    ("Dear ImGui", "MIT", *dep("pkg/dcimgui/build.zig.zon", "imgui", "LICENSE.txt")),
    ("Dear Bindings", "MIT", "https://github.com/dearimgui/dear_bindings",
     lambda: MIT_TEXT.replace("<COPYRIGHT>", "Copyright (c) 2022 Ben Carter")),
    ("sentry-native", "MIT", *dep("pkg/sentry/build.zig.zon", "sentry", "LICENSE")),
    ("Breakpad", "BSD 3-Clause", *dep("pkg/breakpad/build.zig.zon", "breakpad", "LICENSE")),
    ("GNU gettext: libintl", "GNU Lesser General Public License 2.1 or later",
     *dep("pkg/libintl/build.zig.zon", "gettext", "gettext-runtime/intl/COPYING.LIB")),
]

LGPL_NOTE = """libintl is linked statically. Its source is at the URL above, and Dork's complete source and
build scripts are at https://github.com/ayush5144/Dork, so you can rebuild Dork.app with a
modified libintl (vendor/ghostty/pkg/libintl)."""


def main():
    parts = [
        "THIRD-PARTY NOTICES FOR DORK",
        "",
        "Dork is MIT licensed (see LICENSE in https://github.com/ayush5144/Dork).",
        "Dork.app also contains the following software and fonts, under their own licenses.",
        "Generated by scripts/third-party-notices.py from the sources Ghostty's build used.",
        "",
        "Contents:",
    ]
    parts += [f"  - {name}: {license}" for name, license, _, _ in COMPONENTS]
    for name, license, source, text in COMPONENTS:
        parts += ["", "=" * 78, f"{name}", f"License: {license}"]
        if source:
            parts.append(f"Source: {source}")
        parts += ["-" * 78, text().strip()]
        if name.startswith("GNU gettext"):
            parts += ["", LGPL_NOTE]
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as f:
        f.write("\n".join(parts) + "\n")
    print(f"Wrote {os.path.relpath(OUT, ROOT)} ({len(COMPONENTS)} components)")


if __name__ == "__main__":
    main()
