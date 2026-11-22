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

WorldEntry :: struct {
    name: string,

    path: string,
    address: string, // "ip_address:port"

}


WorldManager :: struct {

    worldEntries: [dynamic]WorldEntry,

    saveFolder: string,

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
        worldEntry.path = entry.fullpath
        append(&worldManager.worldEntries, worldEntry)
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

