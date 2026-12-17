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
import "../engine/util"
import "../engine"

World :: struct {
    name: string,

    path: string,
    address: string, // "ip_address:port"

}


WorldManager :: struct {

    worlds: xar.Array(World, 10),
    world_id_map: map[PortalID]^World,

    saveFolder: string,
    userdata_watcher: util.Watcher,
    mutex: sync.Mutex,
}


get_world :: proc (worldManager: ^WorldManager, portalID: engine.PortalID) -> ^World {

    sync.mutex_lock(&worldManager.mutex)
    defer sync.mutex_unlock(&worldManager.mutex)

    world, found := state.worldManager.world_id_map[portalID]
    if found {
        return world
    } else {
        return nil
    }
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

    entries, err := os.read_all_directory_by_path(worldManager.saveFolder, context.allocator)
    if err != nil {
        // Folder should exist
        fmt.println("Failed reading entries in save folder.", worldManager.saveFolder)
        os.exit(1)
    }

    for entry in entries {
        worldEntry: WorldEntry
        worldEntry.name = entry.name
        worldEntry.path = strings.concatenate({entry.fullpath, "/world.wth"})
        if os.exists(worldEntry.path) {
            append(&worldManager.worldEntries, worldEntry)
        }
    }

    server_file := strings.concatenate({worldManager.saveFolder, "/servers.txt"})


    if os.exists(server_file) {
        data, err := os.read_entire_file(server_file, context.allocator)
        if err != nil {
            fmt.println("Failed reading servers.", server_file)
            os.exit(1)
        }

        // parse servers
        
        // entry: WorldEntry
        // entry.name = entry.name
        // entry.path = entry.fullpath
        // append(&worldManager.worldEntries, entry)
    }

    fmt.println("World saves", worldManager.worldEntries)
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

    clear(&worldManager.worldEntries)

    // @TODO We need to put mutex here.
    for entry in entries {
        world: World
        world.name = entry.name
        world.path = strings.concatenate({entry.fullpath, "/world.wth"})
        if os.exists(world.path) {
            append(&worldManager.worlds, world)
        }
    }

    server_file := strings.concatenate({worldManager.saveFolder, "/servers.txt"})


    if os.exists(server_file) {
        data, err := os.read_entire_file(server_file, context.allocator)
        if err != nil {
            fmt.println("Failed reading servers.", server_file)
            os.exit(1)
        }

        // parse servers
        
        // entry: WorldEntry
        // entry.name = entry.name
        // entry.path = entry.fullpath
        // append(&worldManager.worldEntries, entry)
    }

    fmt.println("World saves", worldManager.worldEntries)
}

