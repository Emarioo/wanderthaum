/*
    This file is responsible for saving and loading worlds.

    File extension is typically .wth (wanderthaum)


    @TODO How do we handle errors, crashes when saving world data.
       We do not want the user to loose progress.
*/

package engine

import "core:fmt"
import "core:os"
import "base:runtime"
import "core:math/rand"
import "core:math/linalg"
import "core:math/linalg/glsl"
import "base:intrinsics"
import "core:strings"
import "core:c"

WorldFormat_Header :: struct {
    magic:          [4]u8, // "WTHB" (binary) or "WTHT" (text)
    format_version: u32,
    game_version:   u32,
    toc_count:      u32, // TOC = Table Of Contents
    toc_offset:     u64,
}

WorldFormat_TOC_Type :: enum u16 {
    ASSET_ARRAY,
    ENTITY_ARRAY,
}

WorldFormat_TOC_Entry :: struct {
    type:   WorldFormat_TOC_Type,
    flags:  u16,
    id:     u32,
    size:   u64, // represents the allocated size of the TOC entry. The data may not be fully utilized and reserved for growth by the TOC type.
    offset: u64,
}

WorldFormat_TOC_EntityArray :: struct {
    entity_count:  u32,
    _reserved:     u32,
    entity_offset: u64,
}

WorldFormat_Entity :: struct {
    id: u64,
    pos: vec3,
    scale: vec3,
    rot: glsl.quat,
    vel: vec3,
    force: vec3,

    type: EntityType,
    flags: u8,
    assetID: u64,
}

WorldFormat_TOC_AssetArray :: struct {
    asset_count:  u32,
    _reserved:    u32,
    asset_offset: u64,
}

WorldFormat_Asset :: struct {
    id:   u64,
    name: [64]u8, // @TODO Handle dynamic string?
}

World_Operation :: enum {
    SAVE_WORLD,
    LOAD_WORLD,
    DUMP_WORLD,
}

WorldFormat_State :: struct {
    file:        ^os.File,
    path:        string,
    engineState: ^EngineState,
    world:       ^World,

    header: WorldFormat_Header,
}


sync_world :: proc (engineState: ^EngineState, world: ^World, path: string, operation: World_Operation) -> bool {
    err: os.Error
    file: ^os.File
    readBytes: int
    writtenBytes: int
    seekOffset: i64

    // fmt.println(path, operation)

    defer {
        if file != nil {
            os.close(file)
            file = nil
        }
    }

    // @TODO Before saving we should make a copy so we don't start overriding and crash

    // @TODO We should validate values in the data. For example offset to TOC data is within range of the file.
    //   Seek should fail but still.

    if operation == .LOAD_WORLD || operation == .DUMP_WORLD {

        dumping := operation == .DUMP_WORLD
        loading := operation == .LOAD_WORLD
        
        file, err = os.open(path, {.Read})
        if err != nil {
            fmt.println("Could not open world ", path, err)
            return false
        }
        
        formatState: WorldFormat_State
        formatState.file = file
        formatState.engineState = engineState
        formatState.world = world
        formatState.path = path

        read_offset : int = 0

        //
        //  Header and Table of Contents always exists
        //

        header: WorldFormat_Header
        read_header(&formatState, &header) or_return
        read_offset += size_of(header)
        
        if dumping {
            fmt.println(header)
        }

        tocEntry_asset: WorldFormat_TOC_Entry
        tocEntry_entity: WorldFormat_TOC_Entry
        for toc_index in 0..<header.toc_count {
            tocEntry: WorldFormat_TOC_Entry
            read_toc_entry(&formatState, cast(int)toc_index, &tocEntry) or_return

            if dumping {
                fmt.println(tocEntry)
            }
            if tocEntry.type == .ASSET_ARRAY {
                tocEntry_asset = tocEntry
            } else if tocEntry.type == .ENTITY_ARRAY {
                tocEntry_entity = tocEntry
            }
        }


        //
        //  Specific data
        //
        
        assetArray: WorldFormat_TOC_AssetArray

        read_offset = cast(int)tocEntry_asset.offset
        read_bytes(&formatState, read_offset, (transmute([^]byte)(&assetArray))[:size_of(assetArray)]) or_return
        read_offset += size_of(assetArray)

        if dumping {
            fmt.println(assetArray)
        }

        assetMap: map[u64]string
        defer {
            for _, name in assetMap {
                delete(name)
            }
            delete(assetMap)
        }

        for ai in 0..<assetArray.asset_count {
            assetItem: WorldFormat_Asset
            read_bytes(&formatState, read_offset, (transmute([^]byte)(&assetItem))[:size_of(assetItem)]) or_return
            read_offset += size_of(assetItem)

            name := strings.trim_right(string(assetItem.name[:]), "\x00")
            assetMap[assetItem.id] = strings.clone(name)

            if dumping {
                fmt.println("WorldFormat_Asset", assetItem.id, name)
            }
        }

        entityArray: WorldFormat_TOC_EntityArray

        read_offset = cast(int)tocEntry_entity.offset
        read_bytes(&formatState, read_offset,  (transmute([^]byte)(&entityArray))[:size_of(entityArray)]) or_return
        read_offset += size_of(entityArray)

        if dumping {
            fmt.println(entityArray)
        }

        // @TODO Properly kill/delete all entities?
        //   Maybe this is the proper way because we want to clear and refresh previous state completely.
        //   We don't want to kill and have background things happening. Since when we saved the entities
        //   we didn't kill it and don't expect background things to happen.
        if loading {
            entity_clear(engineState, world)
        }

        for ai in 0..<entityArray.entity_count {
            entityItem: WorldFormat_Entity
            read_bytes(&formatState, read_offset, (transmute([^]byte)(&entityItem))[:size_of(entityItem)]) or_return
            read_offset += size_of(entityItem)

            if dumping {
                fmt.println(entityItem)
            }

            if loading {
                prev_entity := get_entity(engineState, world, entityItem.id)
                entity_id   := entityItem.id
                if prev_entity != nil {
                    entity_id = rand.uint64()
                    fmt.println("DUPLICATE! ", ai, entityItem)
                }

                entity := create_entity_from_id(engineState, world, entityItem.id)
                copy_entity_to_game(&entityItem, entity)
                assetName, exists := assetMap[entityItem.assetID]
                if exists {
                    asset, exists := engineState.storage.assets_by_name[assetName]
                    if exists {
                        entity.asset = asset
                    } else {
                        // create dummy asset, later when registering it we "fill it"
                        asset = register_asset_empty(engineState, assetName)
                        entity.asset = asset
                    }
                }
            }
        }

        // @TODO When loading we should not immediately update entity data.
        //    Me later: I never mentioned why, i am guessing it's because another thread
        //    might be reading the data so we should parse all data out, then in a smalll
        //    time frame mutex lock world and entities while loading the data.
        //    The format is fairly compact so if we just read whole file with to get the slow part done (file IO)
        //    then we can lock the world/entities while parsing the format. Parsing out data into intermediate
        //    data is somewhat unnecessary. We do it a bit with assetMap i suppose.

        // @TODO When loading world we need to check if game version is different from current
        //   if so we should try to transform it into current version.
        //   Not sure if we do this here.

    } else if operation == .SAVE_WORLD {
        header: WorldFormat_Header

        verbose := false

        parent_folder := os.dir(path)
        if !os.exists(parent_folder) {
            // err := 
            os.make_directory_all(parent_folder)
        }
        
        // file, err = os.open(path, {.Read, .Write, .Create})
        file, err = os.open(path, {.Write, .Create})
        if err != nil {
            fmt.println("Could not open/save world ", path, err)
            return false
        }

        formatState: WorldFormat_State
        formatState.file = file
        formatState.engineState = engineState
        formatState.world = world
        formatState.path = path

        write_offset : int = 0
        
        header.magic = "WTHB"
        header.format_version = 1
        header.game_version = 1
        header.toc_count = 2
        header.toc_offset = cast(u64)(write_offset + size_of(header))

        write_header(&formatState, &header) or_return
        if verbose {
            fmt.println(header)
        }


        tocEntry_asset: WorldFormat_TOC_Entry
        tocEntry_asset.type = .ASSET_ARRAY
        tocEntry_asset.flags = 0
        tocEntry_asset.id = rand.uint32()
        tocEntry_asset.size = 0
        // tocEntry_asset.offset = 0; set later
        
        tocEntry_entity: WorldFormat_TOC_Entry
        tocEntry_entity.type = .ENTITY_ARRAY
        tocEntry_entity.flags = 0
        tocEntry_entity.id = rand.uint32()
        tocEntry_entity.size = 0
        // tocEntry_entity.offset = 0; set later


        write_offset = size_of(header) + 2 * size_of(tocEntry_asset)

        assetArray: WorldFormat_TOC_AssetArray
        assetArray.asset_count = cast(u32) len(engineState.storage.assets_by_name)
        assetArray.asset_offset = cast(u64)(write_offset + size_of(assetArray))
        
        tocEntry_asset.size = cast(u64)size_of(WorldFormat_TOC_AssetArray) + cast(u64)assetArray.asset_count * cast(u64)size_of(WorldFormat_Asset)
        tocEntry_asset.offset = cast(u64)write_offset
        write_bytes(&formatState, write_offset, (transmute([^]byte)(&assetArray))[:size_of(assetArray)]) or_return
        write_offset += size_of(assetArray)
        if verbose {
            fmt.println(assetArray)
        }

        for name, asset in engineState.storage.assets_by_name {
            assetItem: WorldFormat_Asset
            assetItem.id = asset.id
            assetItem.name = {}
            copy(assetItem.name[:], name)


            write_bytes(&formatState, write_offset, (transmute([^]byte)(&assetItem))[:size_of(assetItem)]) or_return
            write_offset += size_of(assetItem)
            if verbose {
                fmt.println(assetItem)
            }
        }
        
        tocEntry_entity.offset = cast(u64)write_offset

        entityArray: WorldFormat_TOC_EntityArray
        entityArray.entity_offset = cast(u64)(write_offset + size_of(entityArray))

        // EntityArray is written later.
        write_offset += size_of(entityArray)
        
        for ei in 0..<get_entity_count(engineState, world) {
            entity := get_entity_by_index(engineState, world, ei)

            if !valid_entity(engineState, entity) {
                // This means we can't do undo operations of deleted entities.
                continue
            }

            entityItem: WorldFormat_Entity
            copy_entity_to_world(entity, &entityItem)

            write_bytes(&formatState, write_offset, (transmute([^]byte)(&entityItem))[:size_of(entityItem)]) or_return
            write_offset += size_of(entityItem)
            if verbose {
                fmt.println(entityItem)
            }
            entityArray.entity_count += 1
        }

        tocEntry_entity.size = cast(u64)size_of(WorldFormat_TOC_EntityArray) + cast(u64)entityArray.entity_count * cast(u64)size_of(WorldFormat_Entity)
        write_bytes(&formatState, cast(int)tocEntry_entity.offset, (transmute([^]byte)(&entityArray))[:size_of(entityArray)]) or_return
        if verbose {
            fmt.println(entityArray)
        }
        
        write_toc_entry(&formatState, 0, &tocEntry_asset) or_return
        write_toc_entry(&formatState, 1, &tocEntry_entity) or_return
        if verbose {
            fmt.println(tocEntry_asset)
            fmt.println(tocEntry_entity)
        }
    }

    err = os.close(file)
    file = nil
    
    return true
}



write_header :: proc (state: ^WorldFormat_State, header: ^WorldFormat_Header, loc := #caller_location) -> bool {
    offset := 0
    ok := write_bytes(state, offset, (transmute([^]byte)(header))[:size_of(header^)], loc)
    if ok {
        state.header = header^
    }
    return ok
}
read_header :: proc (state: ^WorldFormat_State, header: ^WorldFormat_Header, loc := #caller_location) -> bool {
    offset := 0
    ok := read_bytes(state, offset, (transmute([^]byte)(header))[:size_of(header^)], loc)
    if ok {
        state.header = header^
    }
    return ok
}
write_toc_entry :: proc (state: ^WorldFormat_State, index: int, toc_entry: ^WorldFormat_TOC_Entry, loc := #caller_location) -> bool {
    if state.header.toc_offset < size_of(WorldFormat_Header) {
        panic("Invalid header.toc_offset, did you write header?")
    }
    offset := cast(int)state.header.toc_offset + cast(int)index * cast(int)size_of(toc_entry^)
    return write_bytes(state, offset, (transmute([^]byte)(toc_entry))[:size_of(toc_entry^)], loc)
}
read_toc_entry :: proc (state: ^WorldFormat_State, index: int, toc_entry: ^WorldFormat_TOC_Entry, loc := #caller_location) -> bool {
    if state.header.toc_offset < size_of(WorldFormat_Header) {
        panic("Invalid header.toc_offset, did you read header?")
    }
    offset := cast(int)state.header.toc_offset + cast(int)index * cast(int)size_of(toc_entry^)
    return read_bytes(state, offset, (transmute([^]byte)(toc_entry))[:size_of(toc_entry^)], loc)
}

write_bytes :: proc (state: ^WorldFormat_State, offset: int, bytes: []byte, loc := #caller_location) -> bool {
    writtenBytes: int

    seekOffset, err := os.seek(state.file, cast(i64)offset, .Start)
    if err != nil || seekOffset != cast(i64)offset {
        fmt.println("Could not seek (", seekOffset,"/", offset,"), ", state.path, loc)
        return false
    }
    
    writtenBytes, err = os.write(state.file, bytes)
    if err != nil || writtenBytes != len(bytes) {
        fmt.println("Could not write (", writtenBytes,"/", len(bytes),"), ", state.path, loc)
        return false
    }

    return true
}

read_bytes :: proc (state: ^WorldFormat_State, offset: int, bytes: []byte, loc := #caller_location) -> bool {
    readBytes: int

    seekOffset, err := os.seek(state.file, cast(i64)offset, .Start)
    if err != nil || seekOffset != cast(i64)offset {
        fmt.println("Could not seek (", seekOffset,"/", offset,"), ", state.path, loc)
        return false
    }
    
    readBytes, err = os.read(state.file, bytes)
    if err != nil || readBytes != len(bytes) {
        fmt.println("Could not read (", readBytes,"/", len(bytes),"), ", state.path, loc)
        return false
    }

    return true
}

copy_entity_to_world :: proc (entity: ^Entity, entityItem: ^WorldFormat_Entity) {
    entityItem.id = entity.id
    entityItem.pos = entity.pos
    entityItem.scale = entity.scale
    entityItem.rot = entity.rot
    entityItem.vel = entity.vel
    entityItem.force = entity.force
    entityItem.type = entity.type
    entityItem.flags = entity.flags
    if entity.asset != nil {
        entityItem.assetID = entity.asset.id
    } else {
        // Player entity currently has no asset
        entityItem.assetID = 0
    }
}
is_valid_quaternion :: proc(q: glsl.quat) -> bool {
    len_sq := q.x*q.x + q.y*q.y + q.z*q.z + q.w*q.w

    return len_sq > 0.000001 && abs(len_sq - 1.0) < 0.001
}

copy_entity_to_game :: proc (entityItem: ^WorldFormat_Entity, entity: ^Entity) {
    entity.pos = entityItem.pos
    entity.scale = entityItem.scale
    entity.rot = entityItem.rot
    entity.vel = entityItem.vel
    entity.force = entityItem.force
    entity.flags = entityItem.flags
    entity.type = entityItem.type
    entity.asset = nil

    if !is_valid_quaternion(entity.rot) {
        entity.rot = linalg.QUATERNIONF32_IDENTITY
    }
}
