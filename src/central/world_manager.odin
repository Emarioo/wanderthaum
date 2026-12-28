/*

    World manager is a great name!

    The purpose of the world manager is to provide a way to list, fetch, create worlds and
    get their properties. Closely related to *The World Forge*.
    
    It knows which worlds are servers and which are local saves. 

*/

package central;

import "core:os"
import "core:strings"
import "core:fmt"
import "core:sync"
import "core:math/rand"
import "../engine/util"
import "../engine"
import "core:container/xar"

World :: struct {
    name: string,

    path: string,
    address: string, // "ip_address:port"

    marked: bool,
}


WorldManager :: struct {

    worlds: xar.Array(World, 10),
    world_id_map: map[engine.PortalID]^World,

    saveFolder: string,
    userdata_watcher: util.Watcher,
    mutex: sync.Mutex,
}


get_world :: proc (worldManager: ^WorldManager, portalID: engine.PortalID, has_mutex: bool) -> ^World {

    if !has_mutex {
        sync.mutex_lock(&worldManager.mutex)
    }
    defer if !has_mutex {
        sync.mutex_unlock(&worldManager.mutex)
    }


    world, found := worldManager.world_id_map[portalID]
    if found {
        return world
    } else {
        return nil
    }
}

add_world :: proc (worldManager: ^WorldManager, name: string, path: string, has_mutex: bool) -> (engine.PortalID, ^World) {

    if !has_mutex {
        sync.mutex_lock(&worldManager.mutex)
    }
    defer if !has_mutex { sync.mutex_unlock(&worldManager.mutex) }

    id := cast(engine.PortalID)rand.uint64()
    world_obj: World
    world_obj.name = name
    world_obj.path = path

    world, err := xar.append_and_get_ptr(&worldManager.worlds, world_obj)
    if err != nil {
        return engine.INVALID_PORTAL_ID, nil
    }
    worldManager.world_id_map[id] = world
    return id, world
}

get_list_of_portal_ids :: proc (worldManager: ^WorldManager) -> [dynamic]engine.PortalID {
    portalIds: [dynamic]engine.PortalID
    for key, value in worldManager.world_id_map {
        append(&portalIds, key)
    }
    return portalIds
}

init_world_manager :: proc (worldManager: ^WorldManager) {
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

    refresh_world_manager(worldManager)
}

refresh_world_manager :: proc (worldManager: ^WorldManager) {
    
    sync.mutex_lock(&worldManager.mutex)
    defer sync.mutex_unlock(&worldManager.mutex)

    entries, err := os.read_all_directory_by_path(worldManager.saveFolder, context.allocator)
    if err != nil {
        // Folder should exist
        fmt.println("Failed reading entries in save folder.", worldManager.saveFolder)
        os.exit(1)
    }
    
    for key, value in worldManager.world_id_map {
        value.marked = false
    }

    for entry in entries {

        world_file := strings.concatenate({entry.fullpath, "/world.wth"})

        foundPortalId: engine.PortalID = engine.INVALID_PORTAL_ID
        foundWorld:    ^World

        for key, value in worldManager.world_id_map {
            if value.path == world_file {
                // found it.
                // No need to recreate it.
                foundPortalId = key
                foundWorld = value
                break
            }
        }

        if foundWorld == nil {
            world: World
            world.name = entry.name
            world.path = strings.concatenate({entry.fullpath, "/world.wth"})
            if os.exists(world.path) {
                add_world(worldManager, entry.name, world_file, true)
            } else {
                fmt.printfln("WARNING: Folder % has no world.wth!", entry.fullpath)
            }
        }
    }

    for key, value in worldManager.world_id_map {
        if !value.marked {
            fmt.println("World ref lost", value.name, value.path)
        }
    }

    // @TODO Servers
    // server_file := strings.concatenate({worldManager.saveFolder, "/servers.txt"})

    // if os.exists(server_file) {
    //     data, err := os.read_entire_file(server_file, context.allocator)
    //     if err != nil {
    //         fmt.println("Failed reading servers.", server_file)
    //         os.exit(1)
    //     }

    //     // parse servers
        
    //     // entry: WorldEntry
    //     // entry.name = entry.name
    //     // entry.path = entry.fullpath
    //     // append(&worldManager.worldEntries, entry)
    // }

    fmt.println("Total worlds:", len(worldManager.world_id_map))
}

