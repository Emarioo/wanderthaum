package central

import "core:fmt"
import "core:time"
import "core:sync"
import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:strconv"
import "core:thread"
import "core:os"

import "vendor:glfw"
import gl "vendor:OpenGL"

import "../engine/driver"
import "../engine/util"
import "../engine/graphics"
import "../engine"

@(export)
driver_event :: proc (event: driver.EventKind, event_data: ^driver.EventData, data: ^driver.DriverData) {
    if event != driver.EventKind.EVENT_TICK {
        fmt.println("EVENT ", event)
    }

    switch event {
        case .EVENT_START:
            event_data.user_data = new(GameState)
            event_data.user_index = cast(int)driver.ThreadType.UPDATE
            data.user_data = event_data.user_data
            game_state := cast(^GameState)event_data.user_data
            game_state.engineState.running = true
            
            handle_arguments(game_state, data.args)
            
            game_state.engineState.game_directory = data.game_directory
            game_state.engineState.storage.game_directory = data.game_directory

            game_init(game_state)
            
            if !game_state.engineState.server_mode {
                {
                    thr := thread.create(data.thread_main)
                    thr.data = data
                    thr.user_index = cast(int)driver.ThreadType.INPUT
                    append(&data.threads, thr)
                    thread.start(thr)
                }
                {
                    thr := thread.create(data.thread_main)
                    thr.data = data
                    thr.user_index = cast(int)driver.ThreadType.RENDER_0
                    append(&data.threads, thr)
                    thread.start(thr)
                }
            }
            {
                thr := thread.create(data.thread_main)
                thr.data = data
                thr.user_index = cast(int)driver.ThreadType.WORKER_0
                append(&data.threads, thr)
                thread.start(thr)
            }

        case .EVENT_STOP:
            // TODO: cleanup
        case .EVENT_LOAD:
            if event_data.user_data != nil {
                game_state := cast(^GameState)event_data.user_data
                engine.hotreload_load(&game_state.engineState)
            }
        case .EVENT_UNLOAD:
            if event_data.user_data != nil {
                game_state := cast(^GameState)event_data.user_data
                engine.hotreload_unload(&game_state.engineState)
            }
        case .EVENT_TICK:
            game_state := cast(^GameState)event_data.user_data
            thread_type := cast(driver.ThreadType)event_data.user_index

            // fmt.println("TICK", thread_type)

            // @TODO Compute ticks per second for each thread.

            #partial switch thread_type {
                case .UPDATE:
                    tick(game_state)
                    data.running = game_state.engineState.running
                case .INPUT:
                    engine.tick_input(&game_state.engineState)
                case .RENDER_0..<.RENDER_MAX:
                    tick_render(game_state, thread_type)
                case .WORKER_0..<.WORKER_MAX:
                    tick_worker(game_state, thread_type)
            }

    }
}


handle_arguments :: proc (state: ^GameState, args: []string) {

    server_mode := false
    port        := 8789
    world_path: string

    test_mode   := false
    test_path: string 

    dump_world  := false

    renderBackend: graphics.RenderBackend = .VULKAN
    // renderBackend: graphics.RenderBackend = .OPENGL

    argi := 1
    for argi < len(args) {
        arg := args[argi]
        argi += 1

        if arg == "--server" {
            server_mode = true
        } else if arg == "--port" {
            if argi >= len(args) {
                fmt.println("\033[31mERROR:\033[0m Missing port after ", arg)
                os.exit(1)
            }
            err: bool
            port, err = strconv.parse_int(args[argi])
            if !err {
                fmt.println("\033[31mERROR:\033[0m Not a valid port number ", args[argi])
                os.exit(1)
            }
            argi += 1
        } else if arg == "--world" {
            if argi >= len(args) {
                fmt.println("\033[31mERROR:\033[0m Missing path after ", arg)
                os.exit(1)
            }
            world_path = args[argi]
            argi += 1
        } else if arg == "--dumpworld" {
            if argi >= len(args) {
                fmt.println("\033[31mERROR:\033[0m Missing path after ", arg)
                os.exit(1)
            }
            dump_world = true
            world_path = args[argi]
            argi += 1
        } else if arg == "--test" {
            if argi >= len(args) {
                fmt.println("\033[31mERROR:\033[0m Missing path after ", arg)
                os.exit(1)    
            }
            test_mode = true
            test_path = args[argi]
            argi += 1
        } else if arg == "--opengl" {
            renderBackend = .OPENGL
        } else if arg == "--vulkan" {
            renderBackend = .VULKAN
        } else if arg[0] == '-' {
            fmt.println("\033[31mERROR:\033[0m Unknown argument ", arg)
            os.exit(1)
        }
    }
    if server_mode && test_mode {
        fmt.println("You cannot specify --server and --test")
    }
    if server_mode {
        fmt.printfln("Server-mode at port %v (%v)", port, world_path)
        // @TODO Check if world was specified
    }
    if test_mode {
        fmt.println("Test-mode from ", test_path)
    }

    if dump_world {
        fmt.printfln("Dumping world %v", world_path)
        engine.sync_world(&state.engineState, nil, world_path, .DUMP_WORLD)
        os.exit(1)
    }


    state.engineState.server_mode = server_mode
    state.port = cast(u16)port
    state.worldPath = world_path

    // @TODO If graphics backend doesn't exist, maybe vulkan doesnt exist
    //   but opengl does. Then we should do a good error here.
    //   If no backend was specified we try vulkan first and then opengl.
    state.engineState.render_state.graphicsState.renderBackend = renderBackend
}

compute_eye_position :: proc (player: ^engine.Entity) -> vec3 {
    plr_min, plr_max := get_min_max_point(player)
    return  player.pos + vec3{0,plr_min.y - player.pos.y + (plr_max.y - plr_min.y) * 0.87, 0}
}

tick_render :: proc (state: ^GameState, thread_type: driver.ThreadType) {
    engine_state := &state.engineState
    storage := &state.engineState.storage
    
    // @TODO Remove or change, game does very little so we don't want to hammer the CPU
    defer  time.sleep(1 * time.Millisecond)

    engine.render_state_begin(engine_state)

    engine.process_assets(&state.engineState, thread_type)


    // if state.editor.editorMode != .FREECAM {
    //     if player != nil {
    //         player.force += force
    //     }
    //     player_rot := state.engineState.render_state.input_rotation


    if state.editor.editorMode != .FREECAM {
        player_rot := state.engineState.render_state.input_rotation
        // player.rot = linalg.quaternion_from_euler_angles_f32(player_rot.y + math.PI, -player_rot.x, player_rot.z, .YXZ)
        // player.rot = linalg.quaternion_from_euler_angles_f32(player_rot.y + math.PI, 0, 0, .YXZ)
        // player.rot = linalg.quaternion_from_euler_angles_f32(player_rot.y, 0, 0, .YXZ)

        state.lastPlayerCameraRot = player_rot
    }

    world := engine.get_world(engine_state, state.activeWorldId)

    player := engine.get_entity(engine_state, world, state.player_id)
    engine.set_camera_worldId(&state.engineState, state.activeWorldId)

    if state.editor.editorMode == .NONE {
        if player != nil {
            center_point := compute_eye_position(player)
            // if state.thirdPerson {
            minThirdPersonDistance: f32 = 0.7
            if state.thirdPersonDistance > minThirdPersonDistance {
                // @TODO Scrolling changes the distance
                distance: f32 = state.thirdPersonDistance
                direction := vec3{
                    -linalg.sin(state.lastPlayerCameraRot.y) * linalg.cos(state.lastPlayerCameraRot.x),
                    linalg.sin(state.lastPlayerCameraRot.x),
                    -linalg.cos(state.lastPlayerCameraRot.y) * linalg.cos(state.lastPlayerCameraRot.x)}
                offset := distance * -direction
                // offset := distance * linalg.axis_from_quaternion_f32(state.lastPlayerCameraRot, vec3{0, 0, -1})
                engine_state.render_state.camera.position = center_point + offset;
                engine.set_hidden_entity(player, false)
            } else {
                engine_state.render_state.camera.position = center_point
                engine.set_hidden_entity(player, true)
            }
            // engine_state.render_state.camera.position += player.vel * engine_state.accDeltaTime
        }
    } else {
        engine_state.render_state.camera.position = state.editor.editorCamera_pos + state.editor.editorCamera_vel * engine_state.accDeltaTime
        if player != nil {
            engine.set_hidden_entity(player, false)
        }
    }
    if state.editor.editorMode != .FIXED {
        engine_state.render_state.camera.rotation = engine_state.render_state.input_rotation
    } else {
        engine_state.render_state.camera.rotation = state.editor.editorCamera_rot
    }
    
    render_editor(state)

    // @TODO World forge specific logic. Move elsewhere
    if state.create_world_btn_id != engine.INVALID_ENTITY_ID {
        entity := engine.get_entity(&state.engineState, world, state.create_world_btn_id)
        if entity != nil {
            pos := entity.pos + vec3{0.0,0.1,0.0}
            size: f32 = 0.13
            color := vec3{1,1,1}
            engine.submit_billboard(&state.engineState, "Create New World", pos, size, color)
        }
    }

    // Render billboard for portals

    for ei in 0..<engine.get_entity_count(&state.engineState, world) {
        entity := engine.get_entity_by_index(&state.engineState, world, ei)
        if !engine.valid_entity(&state.engineState, entity) {
            continue
        }
        if engine.is_hidden_entity(entity) || entity.type != .PORTAL {
            continue
        }

        world := engine.get_world(&state.engineState.worldManager, entity.worldID)
        if world == nil {
            continue
        }

        pos := entity.pos + vec3{0,1,0}
        size: f32 = 0.37
        color := vec3{1,1,1}
        engine.submit_billboard(&state.engineState, world.name, pos, size, color)
    }

    engine.render_state(engine_state)

}

tick_worker :: proc (state: ^GameState, thread_type: driver.ThreadType) {
    engine_state := &state.engineState
    storage := &state.engineState.storage

    if thread_type == .WORKER_0 {
        // Only one worker can poll events (because watcher has two event lists it switches between, one for user to read, one for watcher thread to write)
        events := util.watcher_poll(&storage.art_watcher)
        for e in events {
            fmt.printfln("%v", e)
            // @TODO Wait with reloading, blender modifies the file multiple times when exporting.
            rel_path := strings.concatenate({storage.art_watcher.root, "/", e.path}, context.temp_allocator)

            asset := engine.find_asset_by_src(storage, rel_path)
            // fmt.printfln("Hello %v %v", rel_path, asset)
            if asset != nil && engine.can_be_reloaded(asset) {
                engine.reload_asset(engine_state, asset, time.now())
            }
        }

        events = util.watcher_poll(&state.engineState.worldManager.userdata_watcher)
        for e in events {
            fmt.printfln("%v", e)

            // We should wait with refreshing a bit.
            // We may get many updates at once.
            // If we save world to disc then this will also trigger
            // which we really don't care about since we know that we did the change.
            // If Player externally adds a new world (which they downloaded from internet or
            // they added a world they manually used ass backup or something) then we
            // want to detect and refresh.
            engine.refresh_world_manager(&state.engineState)
        }
    }

    engine.process_assets(&state.engineState, thread_type)

    time.sleep(1 * time.Millisecond)
}

tick :: proc (state: ^GameState) {
    engine_state := &state.engineState
    if time.time_to_unix_nano(engine_state.lastTime) == 0 {
        // last_time is zero first tick
        engine_state.lastTime = time.now()
    }
    // fmt.println("sdad?")

    now := time.now()
    engine_state.delta = cast(f32)(time.time_to_unix_nano(now) - time.time_to_unix_nano(engine_state.lastTime)) / 1.0e9
    engine_state.lastTime = now
    engine_state.accDeltaTime += cast(f32)engine_state.delta


    engine_state.fixedDelta = engine.FIXED_UPDATE_DELTA
    for engine_state.accDeltaTime > engine.FIXED_UPDATE_DELTA {
        engine_state.accDeltaTime -= engine.FIXED_UPDATE_DELTA
        // state.fixedDelta = state.delta
        for i in 0..<len(engine_state.inputState.actors) {
            actor := &engine_state.inputState.actors[i]
            
            for j in 0..<len(actor.actions) {
                actor.actions[j] = actor.temp_actions[j]
                // if actor.actions[j].pressed > 0 {
                //     fmt.println("Pressed", cast(Input_Action)j)
                // }
                actor.temp_actions[j].pressed = 0
            }
        }
        update_state(state)
        engine_state.current_tick += 1
    }
    // state.render_state.camera.position += {5 * state.delta,0, 5 * state.delta}

    // if state.current_tick % 60 == 0 {
    //     fmt.printfln("fps %v", 1/state.delta)
    // }

    if engine_state.delta/4 < engine.FIXED_UPDATE_DELTA {
        // Sleep a bit. You can probably improve how long we should be sleeping.
        extraTime := (engine.FIXED_UPDATE_DELTA - engine_state.delta) / 2
        sleepTime := cast(time.Duration)(extraTime * 1.0e9)
        time.sleep(sleepTime)
        // fmt.println(sleepTime)
    }
}
