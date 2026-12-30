- [ ] Create some enemies, slimes?

- [ ] Create a bow. A way to shot.

- [ ] Distribute game with a readme. Some trouble shooting instructions. Keybindings. debug controls.

- [ ] Investigate optimizing CPU utilization when little is happening. And when idle, unfocused.

- [ ] Particle affects when close to portal. They gradually get more intense as you get closer and eventually you get sucked in and world and entities are loaded.
- [ ] Transparent pipeline. For billboard text.

- [ ] Move world forge logic into separate file. It's implementation specifics for world forge.

- [ ] When selecting i don't want to select background terrain. Either option to select only movable objects, or a way to only select certain types, or a selection mask on entities, or a background_obj flag where i have to hold control to include background objects.
- [ ] Way to edit properties of entities in the world without seeing them. Reset position if they fly away really far. Delete if i can't select in the scene.
- [ ] Separate out market assets and make them larger
- [ ] When reloading a lot with vulkan we run out of descriptors. We need to create a new pool and free descriptors or reuse descriptors.
- [ ] Sound
- [ ] Play around with voice chat?
- [ ] Multiplayer, multiple clients, game instances on the same machine, different windows, installing themselves as input actors into a game server.
- [ ] Think about where we can utilize multithreading
- [ ] Vulkan: Recreate pipeline when shader file changes. Right now you can reload the whole vulkan backend at least.
- [ ] Vulkan: Resize swapchain when we resize window.
- [ ] We get failed acquire next image ERROR_SURFACE_LOST_KHR on NixOS hyprland sometimes. Related to switching workspaces, focus or something not sure.
- [ ] We have some string memory leaks here and there.

- [ ] Auto export blender models to .glb. This is done when the game is in focus and a change in blender file is detected. If game is unfocused and gains focus then we should export assets for the accumulated changes. We don't want to export everytime you save the blender file. Blender might not like it very much, things can get wierd? We can try at least? Question is what to export in the scene as well. A blender scene
    may have multiple models.
- [ ] Shadows

- [ ] Test system with pre-recorded user inputs that deterministically affect the state of the world and result in a new state. We have asserts to check for certain things like player in certain position or has certain item, or is dead and so on. Tests can be run in --headless/--server mode without graphics. They can also be run with graphics mode and you can "hop" in to the world as a spectator or player. You can see how the "test player" does things and inspect and freeze the sate and step tick by tick to find bugs. With this idea it seems like we want to run a light server in the background at all times that we can attach clients to. Even on the local machine without LAN or anything. You can start the game client multiple times and see the session to join in the list. This is the basis for multiplayer which we can expand beyond the local machine to LAN and the whole internet.


- [ ] Create a portable Linux release package (`.tar.gz`)
  - [ ] Build outside NixOS (e.g. Ubuntu container) to establish a compatible glibc baseline.
  - [ ] Bundle required non-system libraries, such as GLFW and shaderc.
  - [ ] Keep graphics drivers, Mesa, Vulkan loader, and glibc as host dependencies.
  - [ ] Configure RPATH/RUNPATH so bundled libraries can be found.
  - [ ] Add a `run.sh` launcher as a fallback for library lookup.
  - [ ] Include assets and a README with runtime requirements.
  - [ ] Test on a clean Linux environment.
  - [ ] Verify dependencies with `ldd` and `readelf`.

- [ ] Create a portable Windows release package (`.zip`)
  - [ ] Identify required DLL dependencies.
  - [ ] Bundle appropriate non-system DLLs.
  - [ ] Keep Windows system libraries and GPU drivers as host dependencies.
  - [ ] Include assets and a README with runtime requirements.
  - [ ] Test on a clean Windows installation.

- [ ] Implement cross-platform application data directory handling.
  - [ ] Linux: support XDG data, config, state, and cache directories.
  - [ ] Windows: use Known Folder APIs.
  - [ ] Separate installation files from user data.
  - [ ] Create directories when needed and handle errors explicitly.
  - [ ] Store saves/worlds, settings, logs, and caches in appropriate locations.
  - [ ] Avoid relying on the current working directory.
  - [ ] Consider an option to customize the data directory.
  - [ ] Add an "Open data directory" option in the game.

- [x] Basic portal model, spawning portals on world forge asset based on number of save folders.
- [x] Rotate tool. Snap 90 degress when olding shift
- [x] Scale tool is scuffed.
- [x] Vulkan: Textures on models
- [x] Vulkan: When starting with vulkan backend, reloading code, switching to opengl backend we crash. Had to do with shaderc having some global state.
- [x] Vulkan: Depth stencil buffer
- [x] Vulkan: Wireframes
- [x] Entity storage
- [x] Entity collision (AABB)
- [x] Separate player camera and editor camera. Player should be its own entity that you play as. Then you can hop into editor mode which is a separate camera.
- [x] Editor undo creating and deletion. This should also mean proper datastructure for entities and hash map to lookup ids instead of indices. (reason we use random IDs and not indices or numbered IDs is because multiplayer, anyone can generate an entity and it doesn't not have to go through a centralized ID manager)
- [x] Editor redo.
- [x] Editor duplicate entities (mostly needed for cubes and walls)



# BELOW IS OLD STUFF


Things to do in the project.
Some things are derived from the roadmap others are nice things to have during development.

- Saving loading world
- Optimizations, multit-hreading
- Lighting rendering
- Terrain rendering, efficient memory usage, cpu usage
- Hotreloading textures, shaders, models
- World editing, moving models
- Deterministic entity updates
- Recording user input (keys, mouse)
- Save and load game state
- Step game ticks, back and forth.
- Custom physics (since we want to step back game ticks and physics?)
- Proximity chat, sound engine in general
- All systems working with multiplayer

Developer experience is important.
Ease of adding models, changing world, terrain, textures, shaders.
Moving and creating entities when game updates are paused





- [ ] Remove unnecessary code and docs from wander/orbis/thaum project.






# Unsorted


# Important
- [ ] Loading *Iuno* model stutters the game. It takes 50ms (including console prints). Solutions are: load a few meshes in each frame instead of all meshes. Use opengl pixel, storage buffer objects, give gpu memory mapped data. This would be asynchronous instead of serial glBufferData and glTexImage2D calls?

- [ ] Add tracy profiler

# Game world
- [ ] Decide on beginner experience, procedural terrain or a pre-made town?
- [ ] Protoype world in Krita. buildings, blocks, monsters areas. nothing detailed.
- [ ] Model the prototype in blender. we care about speed not quality.



# Engine stuff
- [ ] Entity movement from AI pathfinding and User input, how to connect them.
- [ ] Network architecture? server verifies. If a person is messing with the connection (hacking) we don't care how buggy their client gets.
- [ ] Modding support and architecture. Even if the game won't have mods it's good to modularize the game to keep things neat.

# Improve develop experience
- [ ] Game remembers window pos,size and monitor it's own. (i usally want it on second monitor but it always appears on my coding monitor, annoying)
- [ ] Process to auto export blender models. build.py exports through **Blender CLI** if blender files are new. For this we need to declare which blender files we have in the game, and where in assets they should go. Maybe just `art/models/X -> assets/models/X`. In art we may have sub folders for the models though. There is also how to deal with mods, can they auto export?.
- [ ] When reloading game code we unload dll, load dll. this happens on main thread and we block other threads from running. since loading dll is File IO this can cause visible stutter. To fix this the driver should ask a worker thread to load new dll, this won't affect main or render thread -> no stutter. Driver knows when worker is done and starts calling the **driver_event** from new dll. Then asks worker to unload the previous dll, once again this won't block other threads. The driver still needs to sync all threads and block them from executing during the switch. As long as we don't have any heavy assets processing going on a worker this will be fine. The main and render thread runs above 60hz so we won't notice stutter, workers don't have such a restriction. Each worker tick could take 500ms if there is a lot of work to be done. (if we ensure tasks can be done incrementally then even workers won't cause stutters during the switch)

# Done
- [x] Key in the game to hotreload code. (instead of typing build.py hot in a terminal)








# Real time editing in blender and export to game
https://lotusspring.substack.com/p/how-i-wrote-the-fastest-blender-exporter