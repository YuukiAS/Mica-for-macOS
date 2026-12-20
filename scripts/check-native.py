#!/usr/bin/env python3
"""Static checks for native resources and the Xcode build graph. No system actions."""
import json
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import xml.etree.ElementTree as xml

ROOT = Path(__file__).resolve().parent.parent
DOTTED = re.compile(r"[\u00B7\u2022\u2027\u2219\u30FB]|\\u\{?0*(?:B7|2022|2027|2219|30FB)\}?", re.I)
GRAPHICS = re.compile(r"\b(Circle|Ellipse|Canvas)\s*[(\{]|:\s*Shape\b|ovalIn|circle\.fill|"
                      r"layer\.cornerRadius\s*=|Image\(\"dot\"|drawEllipse|addEllipse")
LITERAL = re.compile(r'(?:Text|TextField|Picker|Label|Button|Toggle|accessibilityLabel|help|'
                     r'accessibilityHint|accessibilityValue|GroupBox|ProgressView|NSMenu)\(\s*(?:verbatim:\s*)?"'
                     r'|(?:withTitle|title|prompt):\s*"|[一-龥]')
PARAM = re.compile(r"%(?:ld|@)")
def require(test, detail):
    if not test:
        raise SystemExit(str(detail))

def unique(pairs):
    require(len(pairs) == len(dict(pairs)), "Duplicate dictionary key")
    return dict(pairs)

def read_json(path):
    return json.loads(path.read_text(), object_pairs_hook=unique)

def lint_strings(frozen):
    values = read_json(ROOT / "Shared/Copy.json")
    keys = re.findall(r"^    case (\w+)$", (ROOT / "Shared/Words.swift").read_text(), re.M)
    require(values and set(keys) == set(values) and len(keys) == len(values), "Words / Copy.json mismatch")
    if frozen:
        require(frozen.is_absolute(), "The review dictionary requires an absolute path")
        spec = read_json(frozen)
        require(spec["version"] and set(spec["entries"]) == set(keys), "Dictionary coverage")
        for key, row in spec["entries"].items():
            require(row["value"] == values[key] and row["locale"] == "zh-Hans" and row["surfaces"] and
                    row["state"] and row["protected"] and row["parameters"] == PARAM.findall(values[key]), key)
    for key, value in values.items():
        require(value and not DOTTED.search(value) and "%" not in PARAM.sub("", value) and
                not re.match(r"^[-*]\s", value), key)
    for folder in ("App", "Finder"):
        info = plistlib.loads((ROOT / folder / "Info.plist").read_bytes())
        for key, value in info.items():
            if key.endswith("UsageDescription") or key == "CFBundleDisplayName":
                require(value in values.values(), (folder, key))
    entries = (ROOT / "legacy/clickmate-core/Sources/ClickMateCoreBaseline/MenuCommand.swift").read_text()
    commands = re.findall(r'case \.\w+: return "command\.(\w+)"', entries)
    require(commands, "No menu commands")
    for command in commands:
        require("command" + command[0].upper() + command[1:] in keys, command)
    groups = set(re.findall(r"^    case (\w+)$", entries.split("enum MenuCommandGroup:")[1], re.M))
    link = (ROOT / "Sources/MicaBackend/FinderLink.swift").read_text()
    groups.update(re.findall(r'group: "(\w+)"', link))
    require("selection" in groups and "selectionCut" in keys, "Cut menu")
    for group in groups:
        require("group" + group[0].upper() + group[1:] in keys, ("Missing native group", group))
    files = [path for d in ("App", "Shared", "Finder") for path in (ROOT / d).glob("*.swift")]
    require(len(files) >= 9, "Empty native source scope")
    for path in files:
        for n, line in enumerate(path.read_text().splitlines(), 1):
            if line.strip().startswith("//"):
                continue
            where = (path.relative_to(ROOT), n)
            require(not DOTTED.search(line) and not GRAPHICS.search(line), where)
            if path.name != "Isolation.swift":
                require(not LITERAL.search(line), where)
            for key, method in re.findall(r"Words\.(\w+)\.(text|format)\b", line):
                require(key in values and bool(PARAM.search(values[key])) == (method == "format"), (where, key))
    print(f"Native static scope: {len(keys)} keys, {len(files)} Swift files, {len(commands)} Finder commands")

def lint_project():
    project = ROOT / "Mica.xcodeproj"
    raw = subprocess.check_output(["plutil", "-convert", "json", "-o", "-", str(project / "project.pbxproj")])
    p = json.loads(raw)
    objects = p["objects"]
    targets = {objects[t]["name"]: t for t in objects[p["rootObject"]]["targets"]}
    require(set(targets) == {"Mica", "MicaFinder"}, "Target drift")
    scheme = xml.parse(project / "xcshareddata/xcschemes/Mica.xcscheme")
    require(scheme.find(".//BuildAction").get("parallelizeBuildables") == "NO" and
            scheme.find(".//BuildableReference").get("BlueprintIdentifier") == targets["Mica"], "Scheme")
    for name, key in targets.items():
        t = objects[key]
        phases = [objects[i] for i in t["buildPhases"]]
        require(not any(x["isa"] == "PBXShellScriptBuildPhase" for x in phases), "Build script")
        files = []
        for phase in phases:
            for ref in phase["files"]:
                build = objects[ref]
                if "fileRef" in build:
                    node = objects[build["fileRef"]]
                    if node["sourceTree"] != "BUILT_PRODUCTS_DIR":
                        require((ROOT / node["path"]).is_file(), node["path"])
                        files.append(node["path"])
        require({"Shared/Words.swift", "Shared/Copy.json", "Shared/Notices.txt"} <= set(files), name)
        if name == "MicaFinder":
            require(not any(f.startswith("App/") for f in files), name)
            require("Finder/FinderSync.swift" in files, name)
            allowed = {"FinderLink.swift", "Folders.swift", "SharedTypes.swift", "FinderMenuContext.swift"}
            require(all(Path(f).name in allowed for f in files if f.startswith("Sources/")), "Host dependency")
        else:
            require(all(str(f.relative_to(ROOT)) in files for f in (ROOT / "App").glob("*.swift")), name)
            copy_destinations = [(int(x["dstSubfolderSpec"]), x["dstPath"]) for x in phases
                                 if x["isa"] == "PBXCopyFilesBuildPhase"]
            require((13, "") in copy_destinations and (1, "Contents/Library/LaunchAgents") in copy_destinations,
                    "Bundle layout")
        for ref in objects[t["buildConfigurationList"]]["buildConfigurations"]:
            settings = objects[ref]["buildSettings"]
            require((ROOT / settings["CODE_SIGN_ENTITLEMENTS"]).is_file(), "Entitlements")
            if name == "MicaFinder":
                require(settings["APPLICATION_EXTENSION_API_ONLY"] == "YES", "Extension safety")
    print("Native project references and shared scheme checked")

if __name__ == "__main__":
    lint_strings(Path(sys.argv[1]) if len(sys.argv) > 1 else None)
    lint_project()
