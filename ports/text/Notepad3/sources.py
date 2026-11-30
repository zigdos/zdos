#!/usr/bin/env python3
# Notepad3's sources from the Visual Studio projects of Notepad3,
# Scintilla and Lexilla: "GROUP PATH" a line, as Release|x64 builds
# them (not those it excludes).
#   sources.py TREE
import os
import sys
import xml.etree.ElementTree as ET

tree = sys.argv[1]
ns = "{http://schemas.microsoft.com/developer/msbuild/2003}"
release = "'$(Configuration)|$(Platform)'=='Release|x64'"
for group, project in [("src", "src/Notepad3.vcxproj"), ("scintilla", "scintilla/Scintilla.vcxproj"),
                       ("lexilla", "lexilla/Lexilla.vcxproj")]:
    root = ET.parse(os.path.join(tree, project)).getroot()
    base = os.path.dirname(os.path.join(tree, project))
    for item in root.iter(ns + "ClCompile"):
        name = item.get("Include")
        if not name:
            continue
        excluded = any((x.text or "").strip().lower() == "true" and x.get("Condition", release) == release
                       for x in item.findall(ns + "ExcludedFromBuild"))
        if not excluded:
            print(group, os.path.normpath(os.path.join(base, name.replace("\\", "/"))))
