#!/usr/bin/env python3
"""Build EgoStrikers.rbxlx from default.project.json without Rojo.

Usage (from the ego-strikers folder):  python3 tools/build_place.py

Follows the subset of Rojo's rules this project uses:
  folder            -> Folder
  Name.server.luau  -> Script
  Name.client.luau  -> LocalScript
  Name.luau         -> ModuleScript
  $className / $properties / $path entries in the project file
Rojo remains the recommended workflow (live sync); this is for opening the game quickly.
"""
import json
import os
import sys
from xml.sax.saxutils import escape

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SERVICES = {"ReplicatedStorage", "ServerScriptService", "StarterPlayer", "StarterPlayerScripts"}
counter = 0


def ref():
    global counter
    counter += 1
    return f"RBX{counter:08d}"


def cdata(text):
    return "<![CDATA[" + text.replace("]]>", "]]]]><![CDATA[>") + "]]>"


def prop(name, value):
    if isinstance(value, bool):
        return f'<bool name="{name}">{"true" if value else "false"}</bool>'
    if isinstance(value, (int, float)):
        return f'<float name="{name}">{value}</float>'
    return f'<string name="{name}">{escape(str(value))}</string>'


def item(class_name, name, props="", children=""):
    return (
        f'<Item class="{class_name}" referent="{ref()}"><Properties>'
        f'<string name="Name">{escape(name)}</string>{props}</Properties>{children}</Item>\n'
    )


def from_path(path, name):
    """A file or directory on disk -> instance XML."""
    if os.path.isdir(path):
        children = "".join(from_path(os.path.join(path, entry), None) for entry in sorted(os.listdir(path)))
        return item("Folder", name or os.path.basename(path), children=children)
    base = os.path.basename(path)
    if not base.endswith(".luau"):
        return ""
    stem = base[: -len(".luau")]
    class_name = "ModuleScript"
    if stem.endswith(".server"):
        class_name, stem = "Script", stem[: -len(".server")]
    elif stem.endswith(".client"):
        class_name, stem = "LocalScript", stem[: -len(".client")]
    with open(path, encoding="utf-8") as handle:
        source = handle.read()
    return item(class_name, name or stem, f'<ProtectedString name="Source">{cdata(source)}</ProtectedString>')


def from_node(name, node):
    """A node of the project tree -> instance XML."""
    if "$path" in node:
        return from_path(os.path.join(ROOT, node["$path"]), name)
    class_name = node.get("$className") or (name if name in SERVICES else "Folder")
    props = "".join(prop(key, value) for key, value in node.get("$properties", {}).items())
    children = "".join(from_node(key, value) for key, value in node.items() if not key.startswith("$"))
    return item(class_name, name, props, children)


def main():
    with open(os.path.join(ROOT, "default.project.json"), encoding="utf-8") as handle:
        project = json.load(handle)
    tree = project["tree"]
    body = "".join(from_node(key, value) for key, value in tree.items() if not key.startswith("$"))
    output = os.path.join(ROOT, sys.argv[1] if len(sys.argv) > 1 else "EgoStrikers.rbxlx")
    with open(output, "w", encoding="utf-8") as handle:
        handle.write('<roblox version="4">\n' + body + "</roblox>\n")
    print(f"wrote {output} ({counter} instances)")


if __name__ == "__main__":
    main()
