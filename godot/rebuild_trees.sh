#!/bin/sh
# Rebuilds the tree variants in Blender and puts them into terrain3d.tscn. Close the Godot editor first.
cd "$(dirname "$0")"
~/.local/opt/blender/blender -b --python tools/blender/build_trees.py 2>&1 | grep -E "^\[trees\]|Error|Traceback" 
G=~/.local/opt/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path project --import >/dev/null 2>&1
$G --headless --path project -s res://tools/blender_trees.gd 2>&1 | grep -E "^  (asset|in the)|^pack|SCRIPT ERROR|Parse Error"
