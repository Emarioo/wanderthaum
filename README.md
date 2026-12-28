

# Some quick controls


Keybindings can be found in [input_bindings.odin](./src/central/input_bindings.odin).

|Key|What|
|-|-|
|Mouse|Look around|
|Escape|Show/hide mouse|
|WASD|Move forward, left, back, right|
|Space|Move up|
|C|Move down|
|Left Shift|Move faster|
|F1|Reload assets and game code|
|F2|Turn on/off editor mode (no visual feedback that it's on yet)|
|F3|Save world as *temp_world.wth* (no feedback that it worked)|
|F4|Load world from *temp_world.wth*|
|F5|Toggle fixed editor view, camera is fixed and WASD moves your entity.|
|F6|Toggle hitboxes|
|F7|Switch to OpenGL backend, window is restarted while game state remains|
|F8|Switch to Vulkan backend, window is restarted while game state remains|

|Editor Keys|What|
|-|-|
|K|Spawn cube 5m in front of camera|
|Delete|Delete selected entities|
|1|Select Tool|
|2|Move Tool|
|3|Scale Tool|
|4|Rotate Tool|
|5|Asset Picker (by scrolling)|
|Left Mouse Button|To select entities or drag and move/scale/rotate entities|
|M|Toggle movable attribute on entities|
|Ctrl+Z|Undo|
|Ctrl+Shift+Z|Redo|
|X|Axis X|
|Y|Axis Y|
|Z|Axis Z (undo/redo is disabled while dragging)|
|Shift+X|Plane YZ|
|Shift+Y|Plane XZ|
|Shift+Z|Plane XY|
|V|Axis Camera, where objects are moved like a portal gun|


See function `KeyProc` in `rendering.odin` for up-to-date keybindings.

![](./docs/img/screenshot-2026-10-03.png)
**I DO NOT OWN THE CHARACTER MODEL IN THE IMAGE, it is Iuno from Wuthering Waves**

# Dev features
- Code, model, texture, shader hot-reloading

# Building

Some platform information:
- Game supports Windows and Linux (tested on Ubuntu and NixOS)
- Game supports OpenGL and Vulkan
- Uses GLFW as windowing library (Wayland and X11 support)

## Dependencies

|What|Version|Note|
|-|-|-|
|Python|3.11|Older may work|
|Odin|`odin-windows-amd64-dev-2026-10`|This exact version is known to work, other versions may have compiler errors.|
|cgltf|?|Provided with Odin|
|stb_image|?|Provided with Odin|

## Setup

Download Odin compiler and set PATH environment variable. Check with `where odin` in terminal on Windows.

Odin provides **GLFW** and **OpenGL bindings** for Windows and Linux.

On Linux when downloading compiler you need to run build script for some libraries like cgltf among others.
When compiling Odin gives you an error explaining which script to run.

Models exist in raw form (`.blend`) in the project.
You need to convert them to .glb files in blinder.
`art/models/worldforge.blend` -> `assets/models/worldforge.glb`

Build and run the game:
```bash
./build.py run
```

The game folder can be found in: releases/odingame-0.0.1-windows-x86_64/odingame.exe

## IMPORTANT
Use the latest odin. There is a bug with global variable for environment variables that causes crash when using dlls which we are with hotreloading. (me from the future: is this true? which issue, pull request solves it, which version was it fixed in?)
