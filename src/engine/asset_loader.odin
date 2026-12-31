package engine

import "core:strings"
import "core:fmt"
import "core:time"
import "core:sync"
import "core:os"
import "core:path/filepath"
import "core:math/rand"
import "./util"
import "./driver"
import "./graphics"
import stb_image "vendor:stb/image"

AssetID :: u64
INVALID_ASSET_ID : AssetID : 0

AssetStatus :: enum {
    READY,
    FAILED,
    NEEDS_MAIN_PROCESSING,
    NEEDS_RENDER_PROCESSING,
}

AssetType :: enum {
    UNKNOWN,
    MODEL,
    SHADER,
    TEXTURE,
}

Asset :: struct {
    id:   AssetID,
    name: string,
    path: string,

    type: AssetType,
    status: AssetStatus,
    visual_only: bool,
    scheduled_time: time.Time,
    submit_time: time.Time,
    loaded_time: time.Time,
    processing_time: time.Duration,

    model: ^Model,
    wip_model: ^Model, // background model being processed.

    shader: ^graphics.Shader,
    wip_shader: ^graphics.Shader,
    
    texture: ^graphics.Texture,
    wip_texture: ^graphics.Texture,
}


AssetQueue :: struct {
    list:  [dynamic]^Asset,
    mutex: sync.Mutex,
}

ASSET_RELOAD_TIME :: 100 * time.Millisecond
ASSET_TIME_QUANTUM :: 10 * time.Millisecond

queue_push :: proc (queue: ^AssetQueue, asset: ^Asset) {
    sync.mutex_lock(&queue.mutex)
    defer sync.mutex_unlock(&queue.mutex)
    append(&queue.list, asset)
}

queue_clear :: proc (queue: ^AssetQueue) {
    sync.mutex_lock(&queue.mutex)
    defer sync.mutex_unlock(&queue.mutex)
    clear(&queue.list)
}

// Pops asset ready to be processed, asset may not be ready due to ASSET_RELOAD_TIME
queue_pop :: proc (queue: ^AssetQueue) -> (out_asset: ^Asset) {
    sync.mutex_lock(&queue.mutex)
    defer sync.mutex_unlock(&queue.mutex)

    out_asset = nil
    now := time.now()
    for i:=len(queue.list)-1; i>=0; i-=1 {
        asset := queue.list[i]
        diff := time.diff(asset.scheduled_time, now)
        if diff > ASSET_RELOAD_TIME {
            out_asset = asset
            unordered_remove(&queue.list, i)
            break
        }
    }
    return
}


AssetStorage :: struct {
    assets_by_name: map[string]^Asset,
    assets_by_src:  map[string]^Asset,
    game_directory: string,
    assets_mutex:   sync.Mutex,

    missing_essential_assets: u32,
    
    render_queue: AssetQueue, // These assets require processing on the render thread, OpenGL forces this work onto one thread.
    main_queue:   AssetQueue, // These assets require File IO or vertex, image loading and processing (anything that doesn't need render thread).

    art_watcher: util.Watcher,
}

shorten_path :: proc (state: ^EngineState, path: string) -> string {
    return strings.cut(path, len(state.storage.art_watcher.root)+1)
}

register_asset_from_store :: proc (state: ^EngineState, name: string, rel_path: string, visual_only: bool = false) -> ^Asset {
    fixed := strings.concatenate({state.storage.game_directory, "/assets/", rel_path})
    return register_asset(state, name, fixed, visual_only = visual_only)
}
register_asset :: proc (state: ^EngineState, name: string, path: string, visual_only: bool = false) -> ^Asset {
    fmt.printfln("Register %v %v", name, shorten_path(state, path))

    asset: ^Asset
    prevAsset, exists := state.storage.assets_by_name[name]
    if !exists {
        asset = new(Asset)
        asset.id = rand.uint64()
        asset.visual_only = visual_only
        asset.name = strings.clone(name)
        asset.path = strings.clone(path)
        // @TODO Check that the asset doesn't exist (path and name?)
        sync.lock(&state.storage.assets_mutex)
        state.storage.assets_by_name[asset.name] = asset
        state.storage.assets_by_src[path] = asset
        sync.unlock(&state.storage.assets_mutex)
    } else {
        asset = prevAsset
        asset.visual_only = asset.visual_only || visual_only
        // fmt.printfln("exits")
        asset.path = strings.clone(path)
        sync.lock(&state.storage.assets_mutex)
        state.storage.assets_by_src[path] = asset
        sync.unlock(&state.storage.assets_mutex)
    }

    if !asset.visual_only {
        sync.atomic_add(&state.storage.missing_essential_assets, 1)
        // fmt.println("Essential assets", state.storage.missing_essential_assets, path)
    }

    asset.scheduled_time = time.from_nanoseconds(0)
    asset.submit_time = time.now()
    asset.processing_time = 0

    switch filepath.ext(path) {
        case ".glsl":
            asset.type   = .SHADER
            if state.server_mode {
                // Server mode does NOT need shaders.
                asset.status = .FAILED
            } else {
                asset.status = .NEEDS_RENDER_PROCESSING
                queue_push(&state.storage.render_queue, asset)
            }
        case ".glb":
            asset.type   = .MODEL
            // Server mode DOES need collision boxes which come from models.
            asset.status = .NEEDS_MAIN_PROCESSING
            queue_push(&state.storage.main_queue, asset)
        case ".png":
            asset.type   = .TEXTURE
            if state.server_mode {
                // Server mode does NOT need textures.
                asset.status = .FAILED
            } else {
                asset.status = .NEEDS_MAIN_PROCESSING
                queue_push(&state.storage.main_queue, asset)
            }
        case:
            fmt.println("Unknown asset type", path)
    }

    return asset
}

register_asset_empty :: proc (state: ^EngineState, name: string) -> ^Asset {
    fmt.printfln("Register %v", name)

    asset: ^Asset
    prevAsset, exists := state.storage.assets_by_name[name]
    if !exists {
        asset = new(Asset)
        asset.id = rand.uint64()
        asset.name = strings.clone(name)
        // asset.path = strings.clone(path)
        // @TODO Check that the asset doesn't exist (path and name?)
        sync.lock(&state.storage.assets_mutex)
        state.storage.assets_by_name[asset.name] = asset
        // state.storage.assets_by_src[path] = asset
        sync.unlock(&state.storage.assets_mutex)
    } else {
        asset = prevAsset
    }

    asset.scheduled_time = time.from_nanoseconds(0)
    asset.submit_time = time.now()
    asset.processing_time = 0
    
    asset.type   = .MODEL
    asset.status = .FAILED

    return asset
}

update_empty_asset :: proc (state: ^EngineState, asset: ^Asset, model: ^Model) {
    asset.model = model
    asset.status = .READY
}

can_be_reloaded :: proc (asset: ^Asset) -> bool {
    return asset.status == .READY || asset.status == .FAILED
}

can_be_used :: proc (asset: ^Asset) -> bool {
    return asset.status == .READY
}

are_essential_assets_loaded :: proc (storage: ^AssetStorage) -> bool {
    return storage.missing_essential_assets == 0
}

find_asset_by_name :: proc (storage: ^AssetStorage, name: string) -> ^Asset {
    sync.lock(&storage.assets_mutex)
    defer sync.unlock(&storage.assets_mutex)
    return storage.assets_by_name[name]
    
}
find_asset_by_src :: proc (storage: ^AssetStorage, path: string) -> ^Asset {
    sync.lock(&storage.assets_mutex)
    defer sync.unlock(&storage.assets_mutex)
    return storage.assets_by_src[path]
}

destroy_internal_asset_graphics_resources :: proc (state: ^EngineState) {
    sync.lock(&state.storage.assets_mutex)
    
    queue_clear(&state.storage.main_queue)
    queue_clear(&state.storage.render_queue)

    for key, asset in state.storage.assets_by_name {
        
        asset.scheduled_time = time.now()
        asset.submit_time = time.now()
        asset.processing_time = 0
        switch asset.type {
            case .MODEL:
                if asset.model != nil {
                    destroy_model_render(state, asset.model)
                    delete(asset.model.meshes)
                    free(asset.model)
                    asset.model = nil
                    // We must free and remove the model because
                    // render code thinks it exists and is usable otherwise.
                }
                if asset.wip_model != nil {
                    destroy_model_render(state, asset.wip_model)
                    // We don't need to free the WIP model because it's not used
                    // until we load or reload the asset. Our code will reuse resources
                    // which is why we don't want to free them unnecessarily.
                    // (we still free the graphics resources of course)
                }

                asset.status = .NEEDS_MAIN_PROCESSING
                queue_push(&state.storage.main_queue, asset)
            case .SHADER:
                if asset.shader != nil {
                    graphics.destroy_shader(&state.render_state.graphicsState, asset.shader)
                    free(asset.shader)
                    asset.shader = nil
                }
                if asset.wip_shader != nil {
                    graphics.destroy_shader(&state.render_state.graphicsState, asset.wip_shader)
                }

                asset.status = .NEEDS_RENDER_PROCESSING
                queue_push(&state.storage.render_queue, asset)
            case .TEXTURE:
                if asset.texture != nil {
                    graphics.destroy_texture(&state.render_state.graphicsState, asset.texture)
                    free(asset.texture)
                    asset.texture = nil
                }
                if asset.wip_texture != nil {
                    graphics.destroy_texture(&state.render_state.graphicsState, asset.wip_texture)
                }

                asset.status = .NEEDS_MAIN_PROCESSING
                queue_push(&state.storage.main_queue, asset)
            case .UNKNOWN:
        }
    }
    sync.unlock(&state.storage.assets_mutex)
}

reload_asset :: proc (state: ^EngineState, asset: ^Asset, scheduled_time: time.Time = time.Time{0}) {
    // Here we assume two threads can't reload an asset at the same time.
    // Race condition if this happens.
    if asset.status != .READY {
        // fmt.printfln("Submit reload (already reloading) %v from %v", asset.name, shorten_path(state, asset.path))
        return
    }
    // fmt.printfln("Submit reload %v from %v", asset.name, shorten_path(state, asset.path))

    asset.scheduled_time = scheduled_time
    asset.submit_time = time.now()
    asset.processing_time = 0

    switch asset.type {
        case .MODEL:
            // @TODO If we reload assets and switch backend at the same time thenstuff
            //   will break. probably.
            asset.status = .NEEDS_MAIN_PROCESSING
            queue_push(&state.storage.main_queue, asset)
            
        case .SHADER:
            asset.status = .NEEDS_RENDER_PROCESSING
            queue_push(&state.storage.render_queue, asset)
        
        case .TEXTURE:
            asset.status = .NEEDS_MAIN_PROCESSING
            queue_push(&state.storage.main_queue, asset)

        case .UNKNOWN:
    }
}


process_asset_main :: proc (state: ^EngineState, asset: ^Asset) -> bool {
    // caller needs to change state and lock asset schedule arrays
    // fmt.printfln("Process (main) %v", shorten_path(state, asset.path))
    

    switch asset.type {
        case .MODEL:
            if asset.wip_model == nil {
                asset.wip_model = new(Model)
            }
            load_model(asset.path, asset.wip_model)
        case .SHADER:
            fmt.printfln("ASSET SHADER WAS ADDED TO MAIN PROCESSING! %v", asset.name, shorten_path(state, asset.path))
            // False would tell CALLER that the asset isn't done yet.
            // To prevent infinite processing we return true.
            return true
        case .TEXTURE:
            if asset.wip_texture == nil {
                asset.wip_texture = new(graphics.Texture)
            }
            load_texture(asset.path, asset.wip_texture)
        case .UNKNOWN:
            return true
    }
    
    // @IMPORTANT At the moment all assets do render processing. move into switch when that's not the case
    if state.server_mode {
        asset.status = .READY
    } else {
        asset.status = .NEEDS_RENDER_PROCESSING
        queue_push(&state.storage.render_queue, asset)
    }
    return true
}


process_asset_render :: proc (state: ^EngineState, asset: ^Asset) -> bool {
    // fmt.printfln("Process (render) %v", shorten_path(state, asset.path))

    switch asset.type {
        case .MODEL:
            load_model_render(state, asset.wip_model)
            tmp := asset.model
            asset.model = asset.wip_model
            asset.wip_model = tmp
        case .SHADER:
            if asset.wip_shader == nil {
                asset.wip_shader = new(graphics.Shader)
            }
            graphics.load_shader(&state.render_state.graphicsState, asset.path, asset.wip_shader)
            tmp := asset.shader
            asset.shader = asset.wip_shader
            asset.wip_shader = tmp
        case .TEXTURE:
            graphics.make_texture(&state.render_state.graphicsState, asset.wip_texture)
            tmp := asset.texture
            asset.texture = asset.wip_texture
            asset.wip_texture = tmp
        case .UNKNOWN:
            return true
    }

    asset.status = .READY

    return true
}


// Multiple threads can poll assets and reload them
process_assets :: proc (state: ^EngineState, thread_type: driver.ThreadType) {
    storage := &state.storage

    acquired := resource_enter(&state.switchingBackend_gate)
    if !acquired {
        return
    }
    defer resource_leave(&state.switchingBackend_gate)

    if !state.server_mode {
        if sync.atomic_load(&state.render_state.window) == nil {
            return
        }
    }

    work_start := time.now()

    queue: ^AssetQueue
    if driver.is_render(thread_type) {
        queue = &storage.render_queue
    } else {
        queue = &storage.main_queue
    }

    process_attempts := 0
    asset_to_process: ^Asset
    for {
        now := time.now()
        if time.diff(work_start, now) >= ASSET_TIME_QUANTUM && process_attempts > 0 {
            if asset_to_process != nil {
                queue_push(queue, asset_to_process)
                asset_to_process = nil
            }
            break
        }

        if asset_to_process == nil {
            asset_to_process = queue_pop(queue)
            if asset_to_process == nil {
                break
            }
        }

        process_attempts += 1

        start_time := time.now()
        finished: bool
        if driver.is_render(thread_type) {
            finished = process_asset_render(state, asset_to_process)
            end_time := time.now()
            asset_to_process.processing_time += time.diff(start_time, end_time)
        } else {
            finished = process_asset_main(state, asset_to_process)
        }
        
        if finished {
            if !asset_to_process.visual_only && asset_to_process.status == .READY {
                if asset_to_process.wip_model == nil || asset_to_process.wip_texture != nil || asset_to_process.wip_shader != nil {
                    sync.atomic_sub(&storage.missing_essential_assets, 1)
                    // fmt.println("Essential assets", storage.missing_essential_assets, asset_to_process.path)
                }
            }
            asset_to_process.loaded_time = time.now()
            // fmt.printfln("Loaded asset '%v' %v %v", shorten_path(state, asset_to_process.path), asset_to_process.processing_time, time.diff(asset_to_process.submit_time, asset_to_process.loaded_time))
            asset_to_process = nil
        }
    }
}





load_texture :: proc {
    load_texture_from_file,
    load_texture_from_buffer,
}

load_texture_from_file :: proc (path: string, texture: ^graphics.Texture) {
    bytes, err := os.read_entire_file(path, context.allocator)
    if err != nil {
        fmt.eprintln("Could not open",path)
        os.exit(1)
    }

    load_texture_from_buffer(bytes, texture)

    // fmt.printf("Loaded texture '%s'\n", path)
}
load_texture_from_buffer :: proc (data: []u8, texture: ^graphics.Texture) {
    if texture.raw_data != nil {
        stb_image.image_free(texture.raw_data)
        texture.raw_data = nil
    }

    stb_image.set_flip_vertically_on_load(1)

    width, height, channels: i32
    buffer := stb_image.load_from_memory(raw_data(data), cast(i32)len(data), &width, &height, &channels, 4)
    // @TODO Memory leak

    texture.width = cast(u32)width
    texture.height = cast(u32)height
    texture.raw_data = buffer
}


