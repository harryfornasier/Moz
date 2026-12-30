#!/usr/bin/env python3
"""Check that an x86_64 Mach-O binary can load on OS X 10.9 Mavericks.

usage: check-mavericks.py BINARY SDK_PATH

There is no 10.9 machine in CI, so this compares the binary with the
availability annotations in the headers of a newer SDK:

  * every strongly imported C symbol must have been introduced by 10.9;
  * every library that 10.9 does not ship must be linked weakly;
  * functions that are broken on 10.9 must not be imported;
  * Objective-C selectors introduced later are listed as warnings, because they
    are looked up at run time and may be guarded or polyfilled
    (see `mavericks-compat`).

Symbols without any annotation can't be judged and are counted in the summary.
"""
import os
import re
import struct
import sys

TARGET = (10, 9)
# Frameworks and libraries we may meet that are newer than 10.9.
NEW_LIBRARIES = ("MediaPlayer", "UniformTypeIdentifiers", "Metal", "Network",
                 "UserNotifications", "libobjc-trampolines", "libswift")
# Selectors that `mavericks-compat` adds, or that are only used after asking it.
HANDLED = {
    "CGContext", "contentLayoutRect",
    # has_transparent_titlebar()
    "setTitlebarAppearsTransparent:", "setTitleVisibility:",
    # has_media_controls()
    "addTargetWithHandler:", "initWithBoundsSize:requestHandler:",
    "nowPlayingInfo", "playCommand", "pauseCommand", "nextTrackCommand",
    "previousTrackCommand", "sharedCommandCenter", "togglePlayPauseCommand",
    "changePlaybackPositionCommand", "removeTarget:", "setNowPlayingInfo:",
}

# The header says 10.10, but dyld has exported them since 10.7.
OLDER_THAN_ANNOTATED = {"_tlv_atexit", "_tlv_bootstrap"}
# These exist on 10.9, but misbehave, so `mavericks-compat` has to replace them.
BROKEN = {"_pthread_get_stacksize_np", "_CGContextSetTextPosition"}
# These moved to AudioToolbox after 10.9, so must be looked up in AudioUnit.
AUDIO_UNIT = re.compile(r"_Audio(Component|OutputUnit|Unit)[A-Z]")

LC_SYMTAB, LC_VERSION_MIN = 0x2, 0x24
DYLIB_COMMANDS = {0xC: False, 0x80000018: True, 0x8000001F: False}


def parse_macho(data):
    """Return ([(library, weak)], [(symbol, library index, weak)], min_version)."""
    magic, cpu = struct.unpack_from("<II", data)
    if magic != 0xFEEDFACF or cpu != 0x01000007:
        sys.exit("error: not a thin x86_64 Mach-O binary")
    ncmds = struct.unpack_from("<I", data, 16)[0]
    libraries, imports, minimum = [], [], None
    offset = 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, offset)
        if cmd in DYLIB_COMMANDS:
            start = offset + struct.unpack_from("<I", data, offset + 8)[0]
            name = data[start:data.index(b"\0", start)].decode()
            libraries.append((name, DYLIB_COMMANDS[cmd]))
        elif cmd == LC_VERSION_MIN:
            v = struct.unpack_from("<I", data, offset + 8)[0]
            minimum = (v >> 16, v >> 8 & 0xFF)
        elif cmd == LC_SYMTAB:
            symoff, nsyms, stroff = struct.unpack_from("<III", data, offset + 8)
            for i in range(nsyms):
                strx, typ, _, desc, _ = struct.unpack_from("<IBBHQ", data, symoff + 16 * i)
                # External, undefined and not a debugging symbol.
                if typ & 0xE0 == 0 and typ & 0x0E == 0 and typ & 1:
                    start = stroff + strx
                    name = data[start:data.index(b"\0", start)].decode()
                    imports.append((name, desc >> 8, bool(desc & 0x40)))
        offset += size
    return libraries, imports, minimum


AVAILABILITY = re.compile(
    r"macos(?:x)?\s*\(\s*(\d+)[._](\d+)"
    r"|__(?:OSX|MAC_OS_X)_AVAILABLE\w*\(\s*(?:__MAC_)?(\d+)[._](\d+)"
    r"|(?:NS|CF|CG|CT)\w*_AVAILABLE(?:_MAC|_STARTING)?\(\s*(?:__MAC_)?(\d+)[._](\d+)"
    r"|AVAILABLE_MAC_OS_X_VERSION_(\d+)_(\d+)_AND_LATER")
UNAVAILABLE = re.compile(r"_UNAVAILABLE|API_DEPRECATED|_DEPRECATED")


def introduced(text):
    match = AVAILABILITY.search(text)
    if not match:
        return None
    major, minor = [int(g) for g in match.groups() if g is not None]
    return major, minor


def scan_headers(sdk, libraries):
    """Yield (declaration text, introduced version or None)."""
    frameworks = {match.group(1) for name, _ in libraries
                  for match in [re.search(r"/(\w+\.framework)/", name)] if match}
    if "AudioUnit.framework" in frameworks:
        frameworks.add("AudioToolbox.framework")  # Has the actual headers.
    roots = [os.path.join(sdk, "usr/include")]
    roots += [os.path.realpath(os.path.join(sdk, "System/Library/Frameworks", name, "Headers"))
              for name in sorted(frameworks)]
    for root in roots:
        for directory, _, files in os.walk(root):
            if "/c++/" in directory:
                continue
            for name in files:
                if not name.endswith(".h"):
                    continue
                with open(os.path.join(directory, name), errors="replace") as f:
                    text = f.read()
                text = re.sub(r"/\*.*?\*/|//[^\n]*", " ", text, flags=re.S)
                # Annotations can hide behind a local macro, as in <time.h>.
                macros = {} if name.startswith("Availability") else {
                    macro: value for macro, value in re.findall(
                        r"^[ \t]*#[ \t]*define[ \t]+(\w+)[ \t]+(\S.*)$", text, re.M)
                    if AVAILABILITY.match(value)}
                text = re.sub(r"^[ \t]*#(?:\\\n|[^\n])*", " ", text, flags=re.M)
                if macros:
                    text = re.sub(r"\b(?:%s)\b" % "|".join(macros),
                                  lambda match: macros[match.group()], text)
                container = block = None
                for decl in re.split(r"[;{}]", text):
                    # A whole @interface or API_AVAILABLE_BEGIN block may be new.
                    if re.search(r"AVAILABLE_BEGIN", decl):
                        block = introduced(decl)
                    if re.search(r"AVAILABLE_END", decl):
                        block = None
                    begin = re.search(r"@(?:interface|protocol)\b", decl)
                    if begin:
                        container = introduced(decl[:begin.start()][-300:])
                    own = decl[begin.end():] if begin else decl
                    # Annotations of a declaration follow its name.
                    first = re.search(r"^\s*[-+]\s*\(|@property", own, re.M)
                    if first:
                        own = own[first.start():]
                    yield own, introduced(own) or container or block
                    if "@end" in decl:
                        container = None


def selectors_of(decl):
    decl = decl.strip()
    if decl[:1] in "-+" and decl:
        body = re.sub(r"\([^()]*(?:\([^()]*(?:\([^()]*\)[^()]*)*\)[^()]*)*\)", " ", decl[1:])
        parts = re.findall(r"(\w+)\s*:", body)
        if parts:
            return ["".join(p + ":" for p in parts)]
        word = re.match(r"\s*(\w+)", body)
        return [word.group(1)] if word else []
    if decl.startswith("@property"):
        getter = re.search(r"getter\s*=\s*(\w+)", decl)
        head = re.split(r"\b(?:NS|API|CF)_\w+|\bUI_\w+", decl)[0]
        words = re.findall(r"\w+", head)
        if words:
            name = words[-1]
            return [getter.group(1) if getter else name,
                    "set%s%s:" % (name[0].upper(), name[1:])]
    return []


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    with open(sys.argv[1], "rb") as f:
        data = f.read()
    libraries, imports, minimum = parse_macho(data)
    if not libraries or not imports:
        sys.exit("error: found no imports to check")

    symbols, selectors, declarations = {}, {}, 0
    wanted = {name[1:].split("$")[0] for name, _, _ in imports}
    for decl, version in scan_headers(sys.argv[2], libraries):
        declarations += 1
        for selector in selectors_of(decl):
            # An unannotated declaration means "always been there".
            old = selectors.get(selector, (99, 0))
            selectors[selector] = min(old, version or (10, 0))
        if decl.lstrip()[:1] in ("-", "+", "@"):
            continue
        for word in set(re.findall(r"\b\w+\b", decl)) & wanted:
            # The declared name comes right before "(" or ends the declaration.
            pattern = r"\b%s\b\s*(?:\(|\)|\[|$|_*[A-Z]+\w*)" % re.escape(word)
            if version and re.search(pattern, decl):
                symbols[word] = min(symbols.get(word, (99, 0)), version)
    if declarations < 10000:
        sys.exit("error: %s does not look like a macOS SDK" % sys.argv[2])

    errors = 0
    for name, weak in libraries:
        if any("/" + new in name or name.startswith(new) for new in NEW_LIBRARIES) and not weak:
            print("error: %s does not exist on 10.9 and is not linked weakly" % name)
            errors += 1
    unknown = 0
    for name, ordinal, weak in sorted(imports):
        plain = name[1:].split("$")[0]
        version = None if plain in OLDER_THAN_ANNOTATED else symbols.get(plain)
        unknown += version is None
        library = libraries[ordinal - 1] if 0 < ordinal <= len(libraries) else ("?", False)
        if version and version > TARGET and not weak and not library[1]:
            print("error: %s (%s) needs %d.%d" % (name, library[0], *version))
            errors += 1
        if name in BROKEN:
            print("error: %s misbehaves on 10.9 and was not replaced" % name)
            errors += 1
        if AUDIO_UNIT.match(name) and "/AudioUnit.framework/" not in library[0]:
            print("error: %s is in AudioUnit on 10.9, not %s" % (name, library[0]))
            errors += 1
    if minimum is None or minimum > TARGET:
        print("error: minimum system version is %s, not 10.9" % (minimum,))
        errors += 1
    strings = set(re.findall(rb"(?<=\0)[\w:]{5,}(?=\0)", data))
    for selector, version in sorted(selectors.items()):
        # Names of classes can look like selectors.
        if selector.startswith("NS"):
            continue
        if version > TARGET and selector not in HANDLED and selector.encode() in strings:
            print("warning: selector %s needs %d.%d" % (selector, *version))

    print("%d imports checked (%d without annotation), %d libraries, %d errors"
          % (len(imports), unknown, len(libraries), errors))
    sys.exit(errors != 0)


if __name__ == "__main__":
    main()
