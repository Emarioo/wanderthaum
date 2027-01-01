/*

    World manager is a great name!

    The code here keeps track of which worlds are available, where they are (local on disk or remote from a server).
    The rest of the game/engine can fetch all worlds, get some info about them, create new worlds.

    Each world has entities which are simulated unless the world is idle. A world is usually idle when no camera is in it.
    
    Game specific code is not here. For example Wanderthaum has a world called *The World Forge*. It is also just a world.
    What is special about it is that it has portals to other worlds (worlds in the save folder).

    Save folder is not implement in the world manager. The game needs to tell it where local worlds exist and refresh
    them if the save folder is modified.
*/

package engine;

import "core:os"
import "core:strings"
import "core:fmt"
import "core:sync"
import "core:math/rand"
import "core:container/xar"
import "core:mem/virtual"

import "./util"


WorldID :: u64
INVALID_WORLD_ID : WorldID : 0

World_Local :: struct {
    path: string,
}

World_Remote :: struct {
    address: string,
    port: u16,
}

World :: struct {
    name:          string,
    id:            WorldID,
    marked:        bool,
    volatileWorld: bool, // volatile means world was created on the fly and is not backed by a file.

    worldData: union {
        World_Local,
        World_Remote,
    },

    entities: xar.Array(Entity, 10),
    entity_id_map: map[EntityID]^Entity,
    purged_entities: [dynamic]u32,

    entities_arena: virtual.Arena,
}

WorldManager :: struct {

    worlds: xar.Array(World, 10),
    world_id_map: map[WorldID]^World,
    mutex: sync.Mutex,

    saveFolder: string,
    userdata_watcher: util.Watcher,
}


get_world_unsafe :: proc (worldManager: ^WorldManager, worldId: WorldID) -> ^World {
    world, found := worldManager.world_id_map[worldId]
    if found {
        return world
    } else {
        return nil
    }
}

get_world :: proc { get_world_e, get_world_w }

get_world_e :: #force_inline proc (engineState: ^EngineState, worldId: WorldID) -> ^World {
    return get_world_w(&engineState.worldManager, worldId)
}

get_world_w :: proc (worldManager: ^WorldManager, worldId: WorldID) -> ^World {
    sync.mutex_lock(&worldManager.mutex)
    defer sync.mutex_unlock(&worldManager.mutex)

    return get_world_unsafe(worldManager, worldId)
}

init_world :: proc (world: ^World) {
    err := virtual.arena_init_growing(&world.entities_arena)
    if err != nil {
        fmt.println("Could not init arena!")
        return
    }
    xar.init(&world.entities, virtual.arena_allocator(&world.entities_arena))
}

// Always returns a result unless something seriously failed
add_local_world_unsafe :: proc (worldManager: ^WorldManager, name: string, path: string, volatileWorld: bool = false) -> (WorldID, ^World) {
    id := cast(WorldID)rand.uint64()
    world_obj: World
    world_obj.name = name
    world_obj.worldData = World_Local { path = path }
    world_obj.volatileWorld = volatileWorld

    world, err := xar.append_and_get_ptr(&worldManager.worlds, world_obj)
    if err != nil {
        fmt.eprintfln("add_local_world(..., %v, %v), could not add world", name, path)
        panic("xar.append_and_get_ptr, out of memory?")
    }
    init_world(world)

    worldManager.world_id_map[id] = world

    return id, world
}
add_local_world :: proc (worldManager: ^WorldManager, name: string, path: string, volatileWorld: bool = false) -> (WorldID, ^World) {
    sync.mutex_lock(&worldManager.mutex)
    defer sync.mutex_unlock(&worldManager.mutex)

    return add_local_world_unsafe(worldManager, name, path, volatileWorld = volatileWorld)
}

// Always returns a result unless something seriously failed
add_remote_world_unsafe :: proc (worldManager: ^WorldManager, name: string, address: string, port: u16) -> (WorldID, ^World) {
    id := cast(WorldID)rand.uint64()
    world_obj: World
    world_obj.name = name
    world_obj.worldData = World_Remote { address = address, port = port }

    world, err := xar.append_and_get_ptr(&worldManager.worlds, world_obj)
    if err != nil {
        fmt.eprintfln("add_remote_world(..., %v, %v, %v), could not add world", name, address, port)
        panic("xar.append_and_get_ptr, out of memory?")
    }
    worldManager.world_id_map[id] = world

    init_world(world)

    return id, world
}
add_remote_world :: proc (worldManager: ^WorldManager, name: string, address: string, port: u16) -> (WorldID, ^World) {
    sync.mutex_lock(&worldManager.mutex)
    defer sync.mutex_unlock(&worldManager.mutex)

    return add_remote_world_unsafe(worldManager, name, address, port)
}

get_list_of_world_ids :: proc (worldManager: ^WorldManager, exclude_volatileWorlds: bool = false) -> [dynamic]WorldID {
    worldIds: [dynamic]WorldID
    for key, value in worldManager.world_id_map {
        if value.volatileWorld && exclude_volatileWorlds {
            continue
        }
        append(&worldIds, key)
    }
    return worldIds
}

init_world_manager :: proc (engineState: ^EngineState, userdata_path: string) {
    if engineState.server_mode {
        return
    }

    worldManager := &engineState.worldManager

    worldManager.saveFolder = strings.concatenate({userdata_path, string("/saves")})
    util.watcher_init(&worldManager.userdata_watcher, userdata_path)

    if !os.is_directory(worldManager.saveFolder) {
        err := os.make_directory_all(worldManager.saveFolder)
        if err != nil {
            // We quit here because we want the environment to be stable
            // when saving worlds and if this is an issue with permission or some other
            // process is messing with the folder than the user has to fix that first.
            fmt.println("Failed creating save folder. Issue with permissions?", worldManager.saveFolder)
            os.exit(1)
        }
        return
    }

    refresh_world_manager(engineState)
}

refresh_world_manager :: proc (engineState: ^EngineState) {
    
    if engineState.server_mode {
        return
    }

    worldManager := &engineState.worldManager

    sync.mutex_lock(&worldManager.mutex)
    defer sync.mutex_unlock(&worldManager.mutex)

    entries, err := os.read_all_directory_by_path(worldManager.saveFolder, context.allocator)
    if err != nil {
        // Folder should exist
        fmt.println("Failed reading entries in save folder.", worldManager.saveFolder)
        os.exit(1)
    }

    server_file := strings.concatenate({worldManager.saveFolder, "/servers.txt"})
    servers: [dynamic]ServerEntry
    defer delete(servers)

    if os.exists(server_file) {
        data, err := os.read_entire_file(server_file, context.allocator)
        if err != nil {
            fmt.println("Failed reading servers.", server_file)
            os.exit(1)
        }

        // @TODO This whole code path has tons of memory leaks.
        servers = parse_server_file(data)
    }
    
    // MARK all worlds
    for key, value in worldManager.world_id_map {
        value.marked = false
    }

    for entry in entries {

        world_file := strings.concatenate({entry.fullpath, "/world.wth"})

        foundPortalId: WorldID = INVALID_WORLD_ID
        foundWorld:    ^World

        for key, value in worldManager.world_id_map {
            switch worldData in value.worldData {
                case World_Local:
                    if worldData.path == world_file {
                        // Found it. No need to recreate it.
                        foundPortalId = key
                        foundWorld = value
                        value.marked = true
                        break
                    }
                case World_Remote:
                    // Handled below
            }
            if foundWorld != nil {
                break
            }
        }

        if foundWorld == nil {
            if os.exists(world_file) {
                _, world := add_local_world_unsafe(worldManager, entry.name, world_file)
                world.marked = true
            } else if os.is_directory(entry.fullpath) {
                fmt.printfln("WARNING: Folder %v has no world.wth!", entry.fullpath)
            }
        }
    }

    for entry in servers {

        foundPortalId: WorldID = INVALID_WORLD_ID
        foundWorld:    ^World

        for key, value in worldManager.world_id_map {
            switch worldData in value.worldData {
                case World_Local:
                    // Handled above

                case World_Remote:
                    if worldData.address == entry.address && worldData.port == entry.port {
                        // Found it. No need to recreate it.
                        value.marked = true
                        foundPortalId = key
                        foundWorld = value
                        break
                    }
            }
            if foundWorld != nil {
                break
            }
        }

        if foundWorld == nil {
            _, world := add_remote_world_unsafe(worldManager, entry.name, entry.address, entry.port)
            world.marked = true
        }
    }


    for key, value in worldManager.world_id_map {
        if !value.marked && !value.volatileWorld {
            switch worldData in value.worldData {
                case World_Local:
                    fmt.printfln("World was deleted %v (%v)", value.name, worldData.path)
                case World_Remote:
                    fmt.printfln("World was deleted %v (%v:%v)", value.name, worldData.address, worldData.port)
            }
        }
    }

    // fmt.println("Total worlds:", len(worldManager.world_id_map))
}


ServerEntry :: struct {
    name:    string,
    address: string,
    port:    u16,
}

parse_server_file :: proc (data: []u8) -> [dynamic]ServerEntry {
    servers: [dynamic]ServerEntry

    currentEntry: ServerEntry

    head := 0

    for head < len(data) {
        chr := data[head]
        // fmt.println("CHAR",chr)

        // @TODO Handle unicode characters you lazy buffon!
        // @TODO Handle comments

        if chr == ' ' || chr == '\t' || chr == '\n' || chr == '\r' {
            head += 1
            continue
        }

        if chr == '[' {
            head += 1

            start := head

            for head < len(data) {
                chr := data[head]
                head += 1
                if chr == ']' {
                    break
                }
            }

            end := head - 1

            if len(currentEntry.name) > 0 {
                append(&servers, currentEntry)
                currentEntry = {}
            }

            currentEntry.name = strings.cut(transmute(string)data, start, end - start)
            continue
        }

        id := match_identifier(data, &head)
        if len(id) == 0 {
            // @TODO More details about what is wrong.
            fmt.println("Server file does not follow syntax.")
            return {}
        }

        skip_whitespace(data, &head)

        chr = data[head]

        if chr != '=' {
            fmt.println("Server file was missing an = after ", id)
            return {}
        }
        head += 1

        skip_whitespace(data, &head)

        switch id {
            case "address":
                str := match_string(data, &head)
                currentEntry.address = str

            case "port":
                num, matched := match_int(data, &head)
                if !matched {
                    // parsing failed.
                    // message printed.
                    return {}
                }
                currentEntry.port = cast(u16)num
            
            case:
                fmt.println("Server file contains unknown field", id)
                return {}
        }
    }
    if len(currentEntry.name) > 0 {
        append(&servers, currentEntry)
    }

    return servers
}


skip_whitespace :: proc (data: []u8, inout_head: ^int) {
    head := inout_head^;
    start := head;

    for head < len(data) {
        chr := data[head];
        if chr == ' ' || chr == '\t' || chr == '\n' || chr == '\r' {
            head += 1
        } else {
            break
        }
    }
    inout_head^ = head
}

match_identifier :: proc (data: []u8, inout_head: ^int) -> string {
    head := inout_head^;
    start := head;

    outstr: string

    for head < len(data) {
        chr := data[head];
        if (((chr|32) >= 'a' && (chr|32) <= 'z') || chr == '_' || (chr >= '0' && chr <= '9') || cast(int)chr > 128) {
            head += 1
        } else {
            break
        }
    }
    inout_head^ = head
    if head - start > 0 {
        outstr = strings.cut(transmute(string)data, start, head - start)
    }
    return outstr;
}


match_string :: proc (data: []u8, inout_head: ^int) -> string {
    head := inout_head^;

    outstr: string

    chr := data[head]
    if (chr != '"') {
        fmt.println("Unexpected token, wanted literal string.")
        return {}
    }
    head += 1

    head_start := head;
    for (head < len(data)) {
        // Handle UTF-8 encoding here? or maybe nothing special is needed?
        chr := data[head];
        head += 1;
        if(chr == '"' && data[head-2] != '\\') {
            break;
        }
    }
    // @TODO Handle if we broke out of loop because of EOF without ending quote.
    head_end := head - 1;

    inout_head^ = head
    return strings.cut(transmute(string)data, head_start, head_end - head_start)
}



match_int :: proc (data: []u8, inout_head: ^int) -> (int, bool) {
    head := inout_head^;
    accumulator : int = 0

    chr := data[head];
    chr2 : u8 = 0;
    if (head + 1 < len(data)) {
        chr2 = data[head+1];
    }
    if (chr == '0' && chr2 == 'x') {
        head += 2;
        for (head < len(data)) {
            chr := data[head];
            if((chr >= '0' && chr <= '9')) {
                // @TODO Error for overflow
                accumulator = accumulator * 16 + cast(int)chr - '0';
            } else if ((chr|32) >= 'a' && (chr|32) <= 'f') {
                accumulator = accumulator * 16 + cast(int)(chr|32) - 'a' + 10;
            } else if (chr == '_') {
                // skip, _ is used for nice formatting in big numbers
            } else {
                break;
            }
            head += 1
        }
    } else if (chr == '0' && chr2 == 'o') {
        head += 2;
        for (head < len(data)) {
            chr := data[head];
            if(chr >= '0' && chr <= '7') {
                accumulator = accumulator * 8 + cast(int)chr - '0';
            } else if (chr == '_') {
                // skip
            } else {
                break;
            }
            head+=1;
        }
    } else if (chr == '0' && chr2 == 'b') {
        head += 2;
        for (head < len(data)) {
            chr := data[head];
            if(chr >= '0' && chr <= '1') {
                accumulator = accumulator * 2 + cast(int)chr - '0';
            } else if (chr == '_') {
                // skip
            } else {
                break;
            }
            head+=1;
        }
    } else if(chr >= '0' && chr <= '9') {
        for (head < len(data)) {
            chr := data[head];
            if(chr >= '0' && chr <= '9') {
                accumulator = accumulator * 10 + cast(int)chr - '0';
            } else if (chr == '_') {
                // skip
            } else {
                break;
            }
            head+=1;
        }
    } else {
        fmt.println("Server file bad integer")
        return 0, false;
    }

    inout_head^ = head
    return accumulator, true;
}
