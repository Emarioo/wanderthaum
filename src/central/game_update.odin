package central

import "core:fmt"
import "core:sync"
import "core:time"
import "core:math"
import "core:math/linalg/glsl"
import "core:math/linalg"
import "core:strings"
import "core:os"

import "../engine/util"
import "../engine"

AUTOSAVE_PERIOD :: 30 * time.Second

CHECK_WORLD_FORGE_PERIOD :: 1 * time.Second
CHECK_WORLD_PORTAL_PERIOD :: (time.Second * 5) / 10

GRAVITY :: -0.6

game_init :: proc (state: ^GameState) {

    assets_path := strings.concatenate({state.engineState.game_directory, "/assets"})

    // @TODO userdata folder is CWD but it should be $XDG_USER_RUNTIME/wanderthaum/userdata or whatever.
    engine.engine_init(&state.engineState, state.port, assets_path, "userdata")
    
    // @TODO Try reading settings from a file
    keybindings_path := "userdata/keybindings.txt"
    generate_default_bindings(&state.keymap)

    engine.set_default_keymap(&state.engineState, &state.keymap)
    engine.create_input_actor(&state.engineState, &state.keymap)

    state.worldForgeEntityID = engine.INVALID_ENTITY_ID
    state.activeWorldId = engine.INVALID_WORLD_ID

    if state.engineState.server_mode {
        worldId, world := engine.add_local_world(&state.engineState.worldManager, "default", state.worldPath)

        synced_world := engine.sync_world(&state.engineState, world, state.worldPath, .LOAD_WORLD)
        if !synced_world {
            // @TODO Do a warning and create default world?
            fmt.printfln("\033[31mERROR:\033[0m Could not load world (%v).", state.worldPath)
            os.exit(1)
        }

        // state.activeWorldId = worldId
        // state.default_world_path = state.worldPath

    } else {
        // Users can modify their worldforge to their liking?
        worldforge_path := strings.clone(string("userdata/worldforge.wth"))

        worldId, world := engine.add_local_world(&state.engineState.worldManager, "worldforge", worldforge_path, volatileWorld = true)

        if !os.exists(worldforge_path) {
            // Create default worldforge if it doesn't exist.
            entity := engine.create_entity(&state.engineState, world)
            entity.pos = {0,-3,0}
            entity.type = .STATIC
            entity.asset = engine.register_asset_empty(&state.engineState, "worldforge")

            entity_btn := engine.create_entity(&state.engineState, world)
            entity_btn.pos = {-1.0,-1.5,-6.7}
            entity_btn.scale = {0.2,0.2,0.2}
            entity_btn.type = .CREATE_WORLD_BUTTON
            entity_btn.asset = engine.register_asset_empty(&state.engineState, "cube")

            state.create_world_btn_id = entity_btn.id
        } else {
            synced := engine.sync_world(&state.engineState, world, worldforge_path, .LOAD_WORLD)
            if !synced {
                fmt.printfln("\033[31mERROR:\033[0m Could not load world (%v). Try removing worldforge, an implicit one will be created which should work.", worldforge_path)
                os.exit(1)
            }

            // @TODO If world is worldforge and doesn't have button, create it.
            //   Code below should run when we load worldforge. Not just on game init.
            
            for i in 0..<engine.get_entity_count(&state.engineState, world) {
                entity := engine.get_entity_by_index(&state.engineState, world, i)
                if !engine.valid_entity(&state.engineState, entity) {
                    continue
                }
                if entity.type != .CREATE_WORLD_BUTTON {
                    continue
                }
                state.create_world_btn_id = entity.id
                break
            }
        }

        state.activeWorldId = worldId
        
        try_create_player(state)
    }


    state.lastAutosaveTime = time.now()
    
}

try_create_player :: proc (state: ^GameState) {
    if state.activeWorldId == engine.INVALID_WORLD_ID {
        panic("try_create_player: Cannot create player, no active world. Don't call this function in server mode.")
    }

    world := engine.get_world(&state.engineState.worldManager, state.activeWorldId)

    state.player_id = engine.INVALID_ENTITY_ID


    for i in 0..<engine.get_entity_count(&state.engineState, world) {
        entity := engine.get_entity_by_index(&state.engineState, world, i)
        if entity.type == .PLAYER {
            state.player_id = entity.id
            break
        }
    }
    if state.player_id == engine.INVALID_ENTITY_ID {
        player := engine.create_entity(&state.engineState, world)
        player.type = .PLAYER
        player.flags = engine.ENTITY_FLAG_MOVABLE
        engine.set_entity_gravity(player, true)
        state.player_id = player.id
        if os.exists("assets/models/character_pbsdf.glb") {
            player.asset = engine.register_asset_empty(&state.engineState, "iuno")
        } else if os.exists("assets/models/base_player.glb") {
            player.asset = engine.register_asset_empty(&state.engineState, "base_player")
        } else {
            player.asset = engine.register_asset_empty(&state.engineState, "cube")
        }
    } else {
        if strings.contains(state.default_world_path, "worldforge") {
            player := engine.get_entity(&state.engineState, world, state.player_id)
            player.pos = {0,0,0}
        }
    }
}

apply_player_force :: proc (state: ^GameState) {
    if state.player_id == engine.INVALID_ENTITY_ID {
        panic("apply_player_force: Do not call this when player id is invalid!")
    }

    speed: f32 = 0.4
    jumpForce: f32 = 9.2 // allows us to jump slightly more than 1 unit
    render := &state.engineState.render_state

    actor := &state.engineState.inputState.actors[0]
    if isKeyDown(actor, .MOVE_SPRINT) {
        if state.editor.editorMode == .FREECAM {
            speed *= 5
        } else {
            speed *= 2.2
        }
    }
    if state.editor.editorMode == .FREECAM && isKeyDown(actor, .EDITOR_MOVE_SLOW) {
        speed *= 0.1;
    }

    world := engine.get_world(&state.engineState, state.activeWorldId)


    player := engine.get_entity(&state.engineState, world, state.player_id)

    rot: vec3
    if player != nil && state.editor.editorMode != .FREECAM {
        rot = engine.euler_from_entity_rot(player)
        // fmt.println(rot)
    } else {
        rot = render.input_rotation
    }

    forward_mat := glsl.mat4Rotate(vec3{0,1,0}, rot.y)
    right_mat := glsl.mat4Rotate(vec3{0,1,0}, rot.y + math.PI/2)
    forward_vector := glsl.normalize_vec3(forward_mat[2].xyz)
    right_vector := glsl.normalize_vec3(right_mat[2].xyz)
    up_vector := vec3{0,1,0}


    force : vec3

    if isKeyDown(actor, .MOVE_FORWARD) {
        // forward
        force += -forward_vector * speed
    }
    if isKeyDown(actor, .MOVE_RIGHT) {
        // right
        force += right_vector * speed
    }
    if isKeyDown(actor, .MOVE_BACKWARD) {
        // back
        force += forward_vector * speed
    }
    if isKeyDown(actor, .MOVE_LEFT) {
        // left
        force += -right_vector * speed
    }
    if state.editor.editorMode == .FREECAM {
        if isKeyDown(actor, .MOVE_UP) {
            // up
            force += up_vector * speed
        }
        if isKeyDown(actor, .MOVE_DOWN) {
            // down
            force += -up_vector * speed
        }
    } else {
        if isKeyDown(actor, .MOVE_UP) {
            // Only allowed to jump if on ground recently
            if player != nil && time.diff(player.lastTimeOnGround, time.now()) < 70 * time.Millisecond {
                force += up_vector * jumpForce
                player.lastTimeOnGround = {}
            }
        }
    }
    
    // Apply friction
    state.editor.editorCamera_vel *= 0.95

    if state.editor.editorMode != .FREECAM {
        if player != nil {
            player.force += force
        }
        player_rot := state.engineState.render_state.input_rotation
        // player.rot = linalg.quaternion_from_euler_angles_f32(player_rot.y + math.PI, -player_rot.x, player_rot.z, .YXZ)
        // player.rot = linalg.quaternion_from_euler_angles_f32(player_rot.y + math.PI, 0, 0, .YXZ)
        player.rot = linalg.quaternion_from_euler_angles_f32(player_rot.y, 0, 0, .YXZ)

        // state.lastPlayerCameraRot = player_rot
        
        scrollSensitivity :f32= 0.2
        scroll := -getScrolledY(actor)
        scrollAdjusted : f32 = cast(f32)scroll * scrollSensitivity * cast(f32)math.sqrt(max(state.thirdPersonDistance, 1.0))
        // fmt.println("SCrooll ", scroll, scrollAdjusted, state.thirdPersonDistance)
        state.thirdPersonDistance += scrollAdjusted
        state.thirdPersonDistance = clamp(state.thirdPersonDistance, 0.6, 40.0)

    } else {
        state.editor.editorCamera_vel += force
        state.editor.editorCamera_rot = state.engineState.render_state.input_rotation
    }

    state.editor.editorCamera_pos += state.editor.editorCamera_vel * state.engineState.fixedDelta
    

    // Put events into recorder
    // only care about event changes. Key started or stopped being pressed.

    
    // tick_record: ^TickRecord = &state.recording.tick_records[len(state.recording.tick_records)-1]
    // for i in 0..<len(render.move) {
    //     if render.prev_move[i] != render.move[i] {
    //         append(&tick_record.actions, Action{})
    //         action := &tick_record.actions[len(tick_record.actions)-1]
    //         action.kind = cast(i32)i
    //         action.state = cast(i32)render.move[i]
    //     }
    // }
}


check_world_forge :: proc (state: ^GameState) {

    nowTime := time.now()

    world := engine.get_world(&state.engineState, state.activeWorldId)

    // @TODO Only run this if world is worldforge


    //
    // Logic to update portals in the world
    //

    // The world manager keeps track of worlds that exist and have existed.
    // New worlds are added to its internal list. The game can refer to
    // them through portal id. (should probably be called world id).
    // Should probably be an engine feature.

    if time.diff(state.lastCheckWorldForge, nowTime) > CHECK_WORLD_FORGE_PERIOD {
        state.lastCheckWorldForge = time.now()

        // fmt.println("Check portals")

        worldForgeAsset := engine.find_asset_by_name(&state.engineState.storage, "worldforge")
        
        // Update positions
        state.hasGeneratedPortals = false
        state.worldForgeEntityID = engine.INVALID_ENTITY_ID
        for i in 0..<engine.get_entity_count(&state.engineState, world) {
            entity := engine.get_entity_by_index(&state.engineState, world, i)
            if !engine.valid_entity(&state.engineState, entity) {
                continue
            }

            if entity.type == .PORTAL && !state.hasGeneratedPortals {
                // Update portals
                // @TODO only purge invalid portals?
                // Create a bitmap for all portal ids
                // check if any portal id isn't covered and create entitiy for them
                // rearrange portal positions as needed?
                engine.purge_entity(&state.engineState, world, cast(u32)i)

            } else if entity.asset == worldForgeAsset {
                state.worldForgeEntityID = entity.id
            }
        }

        if (!state.hasGeneratedPortals && state.worldForgeEntityID != engine.INVALID_ENTITY_ID) {
            // @TODO Delete previous portals
            state.hasGeneratedPortals = true
            entity := engine.get_entity(&state.engineState, world, state.worldForgeEntityID)
            if entity != nil {
                // @TODO vec3 should depend on rotation of entity

                portalAsset := engine.find_asset_by_name(&state.engineState.storage, "portal")

                worldIds := engine.get_list_of_world_ids(&state.engineState.worldManager, exclude_volatileWorlds = true)
                defer delete(worldIds)
        
                for worldIndex in 0..<len(worldIds) {
                    worldID := worldIds[worldIndex]
                    // world := get_world(&state.engineState.worldManager, worldID)
                    // if world == nil {
                    //     continue
                    // }
                    portal := engine.create_entity(&state.engineState, world)
                    portal.type = .PORTAL
                    portal.asset = portalAsset
                    portal.flags = engine.ENTITY_FLAG_NO_COLLISION
                    portal.worldID = worldID

                    offset := vec3{ -22, 1.2, 0 }
                    offset *= entity.scale

                    angle: f32 = cast(f32)worldIndex * math.PI/8 - math.PI/4
                    dist: f32 = 5.7
                    offset += vec3{-dist*math.sin(angle), 0, dist*math.cos(angle)}
                    offset = quaternion_rotate_vec3(entity.rot, offset)
                    portal.rot = entity.rot

                    portal.pos = entity.pos + offset
                }
            }
        }
    }

    //
    // Logic to walk into and teleport to the world from portals.
    //

    if time.diff(state.lastCheckWorldPortal, nowTime) > CHECK_WORLD_PORTAL_PERIOD{
        state.lastCheckWorldPortal = time.now()

        player := engine.get_entity(&state.engineState, world, state.player_id)

        for i in 0..<engine.get_entity_count(&state.engineState, world) {
            entity := engine.get_entity_by_index(&state.engineState, world, i)
            if !engine.valid_entity(&state.engineState, entity) {
                continue
            }
            if entity.type != .PORTAL {
                continue
            }
            
            if (player != nil) {
                dist := linalg.length(entity.pos - player.pos)

                if dist < 1.2 {

                    newWorld := engine.get_world(&state.engineState.worldManager, entity.worldID)
                    if newWorld != nil {
                        switch newWorldData in newWorld.worldData {
                            case engine.World_Local:
                                if len(newWorldData.path) > 0 {
                                    okay := true
                                    oldWorldData, is_local := world.worldData.(engine.World_Local)
                                    if is_local && !world.volatileWorld {
                                        okay = engine.sync_world(&state.engineState, world, oldWorldData.path, .SAVE_WORLD)
                                        if !okay {
                                            // @TODO Error is currently printed by sync_world but won't be in the future.
                                        }
                                    }
                                    if okay {
                                        state.worldForgeEntityID = engine.INVALID_ENTITY_ID
                                        res := engine.sync_world(&state.engineState, newWorld, newWorldData.path, .LOAD_WORLD)
                                        if !res {
                                            // error printed
                                        } else {
                                            state.activeWorldId = entity.worldID
                                            try_create_player(state)
                                            fmt.println("Loaded world", newWorldData.path)
                                        }
                                    }
                                }
                            case engine.World_Remote:
                                fmt.println("Trying to connect", world.name, newWorldData)
                                // @TODO Check if already connected.
                                //    Do not connect if so.
                                engine.connect_to_server(&state.engineState.networkState,
                                    newWorldData.address,
                                    newWorldData.port)

                                // @TODO Call sync remote world.

                                // fmt.println("Cannot load server world (not implemented)", world.name)
                        }
                    }
                    break
                }
            }
        }
    }

    actor := &state.engineState.inputState.actors[0]

    if state.editor.editorMode == .NONE && state.create_world_btn_id != engine.INVALID_ENTITY_ID {
        entity := engine.get_entity(&state.engineState, world, state.create_world_btn_id)
        player := engine.get_entity(&state.engineState, world, state.player_id)

        if entity != nil && player != nil {
        
            eye_point := compute_eye_position(player)

            // This camera is not up to date?
            look_mat := glsl.mat4Rotate(vec3{0,1,0}, state.engineState.render_state.camera.rotation.y) *
                        glsl.mat4Rotate(vec3{1,0,0}, state.engineState.render_state.camera.rotation.x)
            look_vector_normal := glsl.normalize_vec3(look_mat[2].xyz) * -1

            min_pos, max_pos := get_min_max_point(entity)
            hit, distance := ray_aabb_intersection(eye_point, look_vector_normal, min_pos, max_pos)

            // fmt.println(hit, distance, eye_point, min_pos, max_pos)
            if hit && distance < 5 {
                entity.scale = {0.3,0.3,0.3}
                if isKeyPressed(actor, .PRIMARY_ACTION) {

                    world_limit := 12
                    current_count := 1
                    name := "New World"
                    folder_path := strings.concatenate({state.engineState.worldManager.saveFolder, "/", name})
                    for os.exists(folder_path) && current_count + 1 < world_limit {
                        current_count += 1
                        name = fmt.aprint("New World", current_count)
                        delete(folder_path)
                        folder_path = strings.concatenate({state.engineState.worldManager.saveFolder, "/", name})
                    }

                    if current_count + 1 >= world_limit {
                        fmt.println("Won't create world, too many (limit ", world_limit, ")")
                    } else {
                        create_new_world(state, name)
                    }
                }
            } else {
                entity.scale = {0.2,0.2,0.2}
            }
        }

    }
}




create_new_world :: proc (state: ^GameState, name: string) -> bool {

    folder_path := strings.concatenate({state.engineState.worldManager.saveFolder, "/", name})
    world_path := strings.concatenate({folder_path, "/world.wth"})
    camp_path := strings.concatenate({state.engineState.storage.game_directory, "/assets/worlds/camp.wth"})

    create_blank := false
    if !os.exists(camp_path) {
        create_blank = true
        fmt.printfln("WARNING: Template world does not exist (%v). Creating an empty one.", camp_path)
    }

    err := os.make_directory_all(folder_path)
    if err != nil {
        fmt.println("Cannot folder", folder_path)
        return false
    }

    if os.exists(world_path) {
        fmt.println("Cannot overwrite already existing world", world_path)
        return false
    }

    if create_blank {
        blank: engine.World
        synced := engine.sync_world(&state.engineState, &blank, world_path, .SAVE_WORLD)
        if !synced {
            fmt.printfln("ERROR: Could not create blank world (%v)", world_path)
            return false
        }
    } else {
        err = os.copy_file(world_path, camp_path)
        if err != nil {
            fmt.println("Cannot copy", camp_path, "->", world_path)
            return false
        }
    }
    // Simply copying the world should cause file watcher to update portals.

    return true
}

update_state :: proc (state: ^GameState) {
    // if len(state.recording.tick_records) > 0 {
    //     // If previous tick had
    //     tick_record: ^TickRecord = &state.recording.tick_records[len(state.recording.tick_records)-1]
    //     if len(tick_record.actions) > 0 {
    //         append(&state.recording.tick_records, TickRecord{})
    //     }
    // } else {
    //     append(&state.recording.tick_records, TickRecord{})
    // }
    // tick_record: ^TickRecord = &state.recording.tick_records[len(state.recording.tick_records)-1]
    // tick_record.frame = state.current_tick

    // fmt.println("State")
    actor := &state.engineState.inputState.actors[0]
    if actor.actions[Input_Action.RELOAD_ASSETS].pressed > 0 {

        // The engine should handle reloading game code and assets at the same time.
        // Good way to stress test it.

        when ODIN_OS == .Windows {
            args := []string{
                "python",
                "build.py",
                "hot",
            }
        } else {
            args := []string{
                "python3",
                "build.py",
                "hot",
            }
        }
        // fmt.println("RELOADING GAME CODE")

        handle, err := os.process_start(
            os.Process_Desc{
                working_dir = "",
                command = args,
                env =  []string{},
                stderr = os.stderr,
                stdout = os.stdout,
                stdin = os.stdin,
            }
        )
        if err == os.ERROR_NONE {
            state: os.Process_State
            state, err = os.process_wait(handle)
            if err != os.ERROR_NONE {
                fmt.printfln("process_wait: %v", err)
            }
        } else {
            fmt.printfln("process_start: %v", err)
        }

        sync.lock(&state.engineState.storage.assets_mutex)
        for key, asset in state.engineState.storage.assets_by_name {
            engine.reload_asset(&state.engineState, asset)
        }
        sync.unlock(&state.engineState.storage.assets_mutex)
    }

    if isKeyPressed(actor, .SAVE_WORLD) {
        world := engine.get_world(&state.engineState.worldManager, state.activeWorldId)
        path := world.worldData.(engine.World_Local).path

        engine.sync_world(&state.engineState, world, path, .SAVE_WORLD)
        state.lastAutosaveTime = time.now()
        state.autosaveEnabled = true;
        fmt.println("Saved world", path)
    }
    if isKeyPressed(actor, .LOAD_WORLD) {
        world := engine.get_world(&state.engineState.worldManager, state.activeWorldId)
        path := world.worldData.(engine.World_Local).path

        state.worldForgeEntityID = engine.INVALID_ENTITY_ID
        engine.sync_world(&state.engineState, world, path, .LOAD_WORLD)
        try_create_player(state)
        fmt.println("Loaded world", path)
    }

    nowTime := time.now()
    if state.autosaveEnabled && time.diff(state.lastAutosaveTime, nowTime) > AUTOSAVE_PERIOD {
        world := engine.get_world(&state.engineState.worldManager, state.activeWorldId)
        path := world.worldData.(engine.World_Local).path

        engine.sync_world(&state.engineState, world, path, .SAVE_WORLD)
        finishTime := time.now()
        state.lastAutosaveTime = nowTime
        fmt.printfln("Autosaved %v in %v", path, time.diff(nowTime, finishTime))
    }
    
    if isKeyPressed(actor, .DEBUG_KEY) {
        world := engine.get_world(&state.engineState.worldManager, state.activeWorldId)

        for i in 0..<engine.get_entity_count(&state.engineState, world) {
            ent := engine.get_entity_by_index(&state.engineState, world, i)
            fmt.println(ent)
        }
        fmt.println(world.entity_id_map)
    }
    
    if isKeyPressed(actor, .OPENGL_BACKEND) {
        engine.set_graphics_backend(&state.engineState, .OPENGL)
    }
    if isKeyPressed(actor, .VULKAN_BACKEND) {
        engine.set_graphics_backend(&state.engineState, .VULKAN)
    }

    if !state.engineState.server_mode {
        tick_editor(state)
        apply_player_force(state)

        // @TODO Only call this if game instances owns the world (world is local and not remote)
        //   If it is remote the the remote server should perform world forge logic.
        //   Altough a server should never load worldforge, it is only meant for a lobby menu for clients
        //   to choose which world to join among those in userdata/saves and userdata/servers.txt.
        check_world_forge(state)
    }

    // @TODO Move update logic to engine.
    if engine.are_essential_assets_loaded(&state.engineState.storage) {

        // @TODO Is it slow to retrieve the list every frame?
        //   We can use arena allocator for it at least.
        worldIds := engine.get_list_of_world_ids(&state.engineState.worldManager)
        defer delete(worldIds)

        // @TODO Do not simulate idle worlds. Only those where there is a camera in.
        for worldId in worldIds {
            world := engine.get_world(&state.engineState.worldManager, worldId)

            // Update positions
            for i in 0..<engine.get_entity_count(&state.engineState, world) {
                ent := engine.get_entity_by_index(&state.engineState, world, i)

                if !engine.valid_entity(&state.engineState, ent) {
                    continue
                }

                if engine.is_movable_entity(ent) && engine.has_entity_gravity(ent) {
                    ent.force.y += GRAVITY
                }

                // @TODO SIMD
                ent.vel += ent.force
                ent.pos += ent.vel * state.engineState.fixedDelta
                ent.force = {0,0,0}

                FRICTION :: 0.85
                ent.vel.x *= FRICTION
                ent.vel.z *= FRICTION

                FLOOR_Y :: -10.0

                if ent.pos.y < FLOOR_Y {
                    ent.pos.y = FLOOR_Y
                    // ent.vel.y = 0
                    ent.vel.y *= -0.3
                    ent.lastTimeOnGround = time.now()
                }

            }

            // @TODO Optimize below with sparse trees?

            // Resolve collisions
            for i in 0..<engine.get_entity_count(&state.engineState, world) {
                a := engine.get_entity_by_index(&state.engineState, world, i)

                if !engine.valid_entity(&state.engineState, a) {
                    continue
                }
                if (a.flags & engine.ENTITY_FLAG_NO_COLLISION) != 0 {
                    continue
                }

                for j in i+1..<engine.get_entity_count(&state.engineState, world) {
                    b := engine.get_entity_by_index(&state.engineState, world, j)
                    if !engine.valid_entity(&state.engineState, b) {
                        continue
                    }
                    if (b.flags & engine.ENTITY_FLAG_NO_COLLISION) != 0 {
                        continue
                    }
                    resolve_collision(a, b)
                }
            }
        }
    }
}

entity_mass :: proc (entity: ^engine.Entity) -> f32 {
    box_min, box_max := get_min_max_point(entity)
    volume3 := box_max - box_min
    // return max(2 * (volume3.x*volume3.x + volume3.y* volume3.y + volume3.z*volume3.z), 0.01)
    // return max(2 * (volume3.x * volume3.y * volume3.z), 0.01)
    return max((volume3.x * volume3.y * volume3.z), 0.01)
}

resolve_collision :: proc(a, b: ^engine.Entity) {
    if a.asset == nil || a.asset.model == nil ||
      b.asset == nil || b.asset.model == nil {
        return
    }
    
    a_min, a_max := get_min_max_point(a)
    b_min, b_max := get_min_max_point(b)
    
    if !aabb_intersects(a_min, a_max, b_min, b_max) {
        return
    }

    for &ai in a.asset.model.colliders {
        for &bi in b.asset.model.colliders {
            resolve_collider(a, b, &ai, &bi)
        }
    }
}



resolve_collider :: proc(a, b: ^engine.Entity, acol, bcol: ^engine.Collider) {
    a_min, a_max := get_min_max_point_collider(a, acol)
    b_min, b_max := get_min_max_point_collider(b, bcol)

    if !aabb_intersects(a_min, a_max, b_min, b_max) {
        return
    }

    a_mass := entity_mass(a)
    b_mass := entity_mass(b)
    // a_mass_factor: f32
    // if a_mass > b_mass {
    //     a_mass_factor = 0
    // } else {
    //     a_mass_factor = 1
    // }
    a_mass_factor := a_mass / (a_mass + b_mass)
    b_mass_factor := 1 - a_mass_factor

    // fmt.println(a_mass, b_mass)

    overlap := vec3{
        min(a_max.x, b_max.x) - max(a_min.x, b_min.x),
        min(a_max.y, b_max.y) - max(a_min.y, b_min.y),
        min(a_max.z, b_max.z) - max(a_min.z, b_min.z),
    }

    // Find the axis with the smallest overlap.
    axis := 0
    if overlap.y < overlap.x do axis = 1
    if overlap.z < overlap[axis] do axis = 2

    if axis == 1 {
        // @TODO Only the entity above should get ground time updated.
        a.lastTimeOnGround = time.now()
        b.lastTimeOnGround = time.now()
    }

    a_center := (a_min + a_max) * 0.5
    b_center := (b_min + b_max) * 0.5

    if engine.is_movable_entity(a) && engine.is_movable_entity(b) {
        // Determine which direction to push.
        if a_center[axis] < b_center[axis] {
            a.pos[axis] -= overlap[axis] * (1 - a_mass_factor)
            b.pos[axis] += overlap[axis] * (1 - b_mass_factor)
        } else {
            a.pos[axis] += overlap[axis] * (1 - a_mass_factor)
            b.pos[axis] -= overlap[axis] * (1 - b_mass_factor)
        }

        sum_vel := a.vel[axis] + b.vel[axis]

        // Remove velocity along the collision axis.
        a.vel[axis] = sum_vel * a_mass_factor
        b.vel[axis] = sum_vel * b_mass_factor
    } else if engine.is_movable_entity(a) && !engine.is_movable_entity(b) {
        // Determine which direction to push.
        if a_center[axis] < b_center[axis] {
            a.pos[axis] -= overlap[axis]
        } else {
            a.pos[axis] += overlap[axis]
        }

        // Remove velocity along the collision axis.
        a.vel[axis] = b.vel[axis]
    } else if !engine.is_movable_entity(a) && engine.is_movable_entity(b) {
        // Determine which direction to push.
        if a_center[axis] < b_center[axis] {
            b.pos[axis] += overlap[axis]
        } else {
            b.pos[axis] -= overlap[axis]
        }

        // Remove velocity along the collision axis.
        b.vel[axis] = a.vel[axis]
    } else {
        // static objects can overlap
    }
}

aabb_intersects :: proc(a_min, a_max, b_min, b_max: vec3) -> bool {
    return (
        a_min.x <= b_max.x && a_max.x >= b_min.x &&
        a_min.y <= b_max.y && a_max.y >= b_min.y &&
        a_min.z <= b_max.z && a_max.z >= b_min.z
    )
}
