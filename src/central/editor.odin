/*

    We have three camera modes that do the following:

    NONE
        Normal player camera view.
        Our camera position and rotation is set to the player entity's position and rotation.
        The player rotation is set to the input_rotation which changes when moving the mouse.
    
    FREECAM
        Player position and rotation is unaffected in this mode.
        The editor camera has it's own position and rotation which is updated according to WASD
        and input_rotation.
    
    FIXED
        Editor camera's position and rotation is untoched in this mode.
        The render camera's position and rotation is set to the editor's camera.
        The player position and rotation is updated as in the NONE mode.

    The transitions:
        NONE -> FREECAM
            Set input rotation to editor cameras rotation
        NONE -> FIXED
            Nothing
        FREECAM -> NONE
            Set input_rotation to player's rotation
        FREECAM -> FIXED
            Set input_rotation to player's rotation
        FIXED -> NONE
            Nothing
        FIXED -> FREECAM
            Set input_rotation to editors's rotation




*/

package central

import "core:fmt"

import "core:math/linalg"
import "core:math/linalg/glsl"
import "core:math"
import "core:time"
import "../engine"

import gl "vendor:OpenGL"


SINGLE_CLICK_DELAY :: 130 * time.Millisecond

Editor_Mode :: enum {
    NONE,
    FREECAM,
    FIXED,
}

Editor_Tool :: enum {
    SELECT,
    MOVE,
    SCALE,
    ROTATE,
    ASSET_PICKER,
}

Editor_Axis_Mode :: enum {
    AXIS_CAMERA,
    AXIS_X,
    AXIS_Y,
    AXIS_Z,
    PLANE_XZ,
    PLANE_XY,
    PLANE_YZ,
}

Editor_Event_Type :: enum {
    MOVE_OBJECT,
    SCALE_OBJECT,
    ROTATE_OBJECT,
    CHANGE_ASSET_OBJECT,
    CREATE_OBJECT,
    DELETE_OBJECT,
}

Editor_Event_Data :: struct {
    entityID: engine.EntityID,
    // use union here
    dataPoint: union {
        vec3,
        glsl.quat,
        ^engine.Asset,
    }
}

Editor_Event :: struct {
    eventType: Editor_Event_Type,
    affectedObjects: [dynamic]Editor_Event_Data,
}

Editor_State :: struct {
    editorMode: Editor_Mode,
    enabledHitboxes: bool,

    tool: Editor_Tool,
    axisMode: Editor_Axis_Mode,
    dragging: bool,
    clickStartTime: time.Time,

    averageObjectPos: vec3,
    origin_editorPos: vec3,
    true_startDragPoint: vec3,
    startDragPoint: vec3,
    
    selectedObjects: [dynamic]engine.EntityID,

    eventHistory: [dynamic]Editor_Event,
    latestEvent: Editor_Event,
    eventHistoryIndex: int,

    editorCamera_pos: vec3,
    editorCamera_vel: vec3,
    editorCamera_rot: vec3,

    asset_index_f32: f32,
    asset_index: int,
    asset_max: int,
    assetsToPick: [dynamic]^engine.Asset,

}

begin_event :: proc (gameState: ^GameState, eventType: Editor_Event_Type) {
    editor := &gameState.editor
    editor.latestEvent.eventType = eventType
}
push_event_datapoint :: proc {
    push_event_datapoint_vec3,
    push_event_datapoint_quat,
    push_event_datapoint_asset,
}
push_event_datapoint_vec3 :: proc (gameState: ^GameState, entityID: engine.EntityID, dataPoint: vec3) {
    editor := &gameState.editor
    event := &editor.latestEvent
    append(&event.affectedObjects, { entityID = entityID, dataPoint = dataPoint})
}
push_event_datapoint_quat :: proc (gameState: ^GameState, entityID: engine.EntityID, dataPoint: glsl.quat) {
    editor := &gameState.editor
    event := &editor.latestEvent
    append(&event.affectedObjects, { entityID = entityID, dataPoint = dataPoint })
}
push_event_datapoint_asset :: proc (gameState: ^GameState, entityID: engine.EntityID, asset: ^engine.Asset) {
    editor := &gameState.editor
    event := &editor.latestEvent
    append(&event.affectedObjects, { entityID = entityID, dataPoint = asset })
}
push_event_empty :: proc (gameState: ^GameState, entityID: engine.EntityID) {
    editor := &gameState.editor
    event := &editor.latestEvent
    append(&event.affectedObjects, { entityID = entityID })
}
end_event :: proc (gameState: ^GameState) {
    editor := &gameState.editor
    if len(editor.latestEvent.affectedObjects) > 0 {
        // @TODO Put a limit on undo history
        
        // If we undo-ed a bunch and then cause an event this will
        // clear future history that you could have redo-ed.
        for editor.eventHistoryIndex < len(editor.eventHistory) {
            delete(editor.eventHistory[len(editor.eventHistory)-1].affectedObjects)
            pop(&editor.eventHistory)
        }
        append(&editor.eventHistory, editor.latestEvent)
        editor.eventHistoryIndex = len(editor.eventHistory)
    }
    editor.latestEvent.affectedObjects = {}
}

calculate_move_pos :: proc (gameState: ^GameState) -> (bool, vec3) {
    editor := &gameState.editor

    look_mat := glsl.mat4Rotate(vec3{0,1,0}, editor.editorCamera_rot.y) *
                glsl.mat4Rotate(vec3{1,0,0}, editor.editorCamera_rot.x)
    look_vector := glsl.normalize_vec3(look_mat[2].xyz) * -1

    if editor.axisMode == .AXIS_CAMERA {
        distance := glsl.length(editor.averageObjectPos - editor.origin_editorPos)
        return true, editor.editorCamera_pos + look_vector * distance
    }

    plane_normal: vec3
    #partial switch editor.axisMode {
        case .PLANE_XY: plane_normal = {0,0,1}
        case .PLANE_XZ: plane_normal = {0,1,0}
        case .PLANE_YZ: plane_normal = {1,0,0}
        case .AXIS_X:   plane_normal = {0,0,1}
        case .AXIS_Y:   plane_normal = {1,0,1}
        case .AXIS_Z:   plane_normal = {0,1,0}
    }

    hit: bool
    intersect_point: vec3
    hit, intersect_point = ray_plane_intersection(editor.editorCamera_pos, look_vector, editor.averageObjectPos, plane_normal)
    
    if !hit {
        return false, {}
    }

    #partial switch editor.axisMode {
        case .AXIS_X: intersect_point = {intersect_point.x,0,0}
        case .AXIS_Y: intersect_point = {0,intersect_point.y,0}
        case .AXIS_Z: intersect_point = {0,0,intersect_point.z}
    }

    return true, intersect_point
}

calculate_intersect_point :: proc (gameState: ^GameState) -> (bool, vec3) {
    editor := &gameState.editor

    look_mat := glsl.mat4Rotate(vec3{0,1,0}, editor.editorCamera_rot.y) *
                glsl.mat4Rotate(vec3{1,0,0}, editor.editorCamera_rot.x)
    look_vector := glsl.normalize_vec3(look_mat[2].xyz) * -1

    if editor.axisMode == .AXIS_CAMERA {
        distance := glsl.length(editor.averageObjectPos - editor.origin_editorPos)
        return true, editor.editorCamera_pos + look_vector * distance
    }

    plane_normal: vec3
    #partial switch editor.axisMode {
        case .PLANE_XY: plane_normal = {1,0,0}
        case .PLANE_XZ: plane_normal = {0,1,0}
        case .PLANE_YZ: plane_normal = {0,0,1}
        case .AXIS_X:   plane_normal = {1,0,0}
        case .AXIS_Y:   plane_normal = {0,1,0}
        case .AXIS_Z:   plane_normal = {0,0,1}
    }

    hit: bool
    intersect_point: vec3
    hit, intersect_point = ray_plane_intersection(editor.editorCamera_pos, look_vector, editor.averageObjectPos, plane_normal)
    
    if !hit {
        return false, {}
    }

    return true, intersect_point
}

average_object_pos :: proc (gameState: ^GameState) -> vec3 {
    editor := &gameState.editor

    if len(editor.selectedObjects) == 0 {
        return {}
    }

    world := engine.get_world(&gameState.engineState, gameState.activeWorldId)

    entity_count := 0
    pos: vec3
    for i in 0..<len(editor.selectedObjects) {
        id := editor.selectedObjects[i]
        entity := engine.get_entity(&gameState.engineState, world, id)
        // if !valid_entity(&gameState.engineState, entity) {
        //     continue
        // }
        pos += entity.pos
        entity_count += 1
    }
    return pos / cast(f32)entity_count
}

tick_editor :: proc (gameState: ^GameState) {
    editor := &gameState.editor
    actor := &gameState.engineState.inputState.actors[0]

    world := engine.get_world(&gameState.engineState, gameState.activeWorldId)

    player := engine.get_entity(&gameState.engineState, world, gameState.player_id)

    prev_mode := editor.editorMode

    if isKeyPressed(actor, .EDITOR_FREECAM_TOGGLE) {
        // fmt.println("Toggle editor")
        end_event(gameState)
        editor.dragging = false
        if editor.editorMode == .FREECAM {
            editor.editorMode = .NONE
        } else {
            editor.editorMode = .FREECAM
        }
    }
    if isKeyPressed(actor, .EDITOR_FIXED_TOGGLE) {
        // fmt.println("Toggle editor")
        end_event(gameState)
        editor.dragging = false
        if editor.editorMode == .FIXED {
            editor.editorMode = .NONE
        } else {
            editor.editorMode = .FIXED
        }
    }
    if isKeyPressed(actor, .TOGGLE_HITBOX) {
        editor.enabledHitboxes = !editor.enabledHitboxes
    }

    if prev_mode != editor.editorMode {
        if editor.editorMode == .FREECAM {
            gameState.engineState.render_state.input_rotation = editor.editorCamera_rot
        } else if (prev_mode == .FREECAM) {
            gameState.engineState.render_state.input_rotation = engine.euler_from_entity_rot(player)
        }
    }


    if isKeyPressed(actor, .EDITOR_TOOL0) {
        end_event(gameState)
        editor.tool = .SELECT
        editor.dragging = false
    } else if isKeyPressed(actor, .EDITOR_TOOL1) {
        end_event(gameState)
        editor.tool = .MOVE
        editor.dragging = false
        begin_event(gameState, .MOVE_OBJECT)
    } else if isKeyPressed(actor, .EDITOR_TOOL2) {
        end_event(gameState)
        editor.tool = .SCALE
        editor.dragging = false
        begin_event(gameState, .SCALE_OBJECT)
    } else if isKeyPressed(actor, .EDITOR_TOOL3) {
        end_event(gameState)
        editor.tool = .ROTATE
        editor.dragging = false
        begin_event(gameState, .ROTATE_OBJECT)
    } else if isKeyPressed(actor, .EDITOR_TOOL4) {
        end_event(gameState)
        editor.tool = .ASSET_PICKER
        editor.dragging = false
        begin_event(gameState, .CHANGE_ASSET_OBJECT)
        
        clear(&editor.assetsToPick)
        editor.asset_index_f32 = 0
        editor.asset_index = cast(int)editor.asset_index_f32

        currentAsset: ^engine.Asset = nil
        if len(editor.selectedObjects) > 0 {
            id := editor.selectedObjects[len(editor.selectedObjects)-1]
            entity := engine.get_entity(&gameState.engineState, world, id)
            currentAsset = entity.asset
        }

        index := 0
        for _, asset in gameState.engineState.storage.assets_by_name {
            if asset.type != .MODEL {
                continue
            }
            append(&editor.assetsToPick, asset)
            if asset == currentAsset {
                editor.asset_index_f32 = cast(f32)index
                editor.asset_index = cast(int)editor.asset_index_f32
            }
            index += 1
        }
        editor.asset_max = len(editor.assetsToPick)
        // fmt.println(editor.assetsToPick)
    } else if isKeyPressed(actor, .EDITOR_TOOL5) {
        end_event(gameState)
        // editor.dragging = false
        
        begin_event(gameState, .CREATE_OBJECT)

        for i in 0..<len(editor.selectedObjects) {
            id := editor.selectedObjects[i]
            entity := engine.get_entity(&gameState.engineState, world, id)
            if !engine.valid_entity(&gameState.engineState, entity) {
                continue
            }
            
            new_entity := engine.create_entity(&gameState.engineState, world)
            engine.copy_entity_data(&gameState.engineState, entity, new_entity)

            push_event_empty(gameState, cast(u64)new_entity.id)
        }

        end_event(gameState)
    }

    if editor.editorMode == .FREECAM {

        look_mat := glsl.mat4Rotate(vec3{0,1,0}, editor.editorCamera_rot.y) *
                    glsl.mat4Rotate(vec3{1,0,0}, editor.editorCamera_rot.x)
        look_vector_normal := glsl.normalize_vec3(look_mat[2].xyz) * -1
        // @TODO If cursor isn't locked then we calculate look vector differently
        
        if isKeyPressed(actor, .EDITOR_DELETE) {
            end_event(gameState)
            
            begin_event(gameState, .DELETE_OBJECT)

            for i in 0..<len(editor.selectedObjects) {
                id := editor.selectedObjects[i]
                entity := engine.get_entity(&gameState.engineState, world, id)
                if !engine.valid_entity(&gameState.engineState, entity) {
                    continue
                }
                engine.kill_entity(&gameState.engineState, entity)
                push_event_empty(gameState, cast(u64)id)

                if engine.is_movable_entity(entity) {
                    engine.set_entity_gravity(entity, true)
                }
            }
            clear(&editor.selectedObjects)

            end_event(gameState)
        }

        if editor.tool == .SELECT {
            if isKeyDown(actor, .PRIMARY_ACTION) {
                pressed := isKeyPressed(actor, .PRIMARY_ACTION)
                if pressed {
                    editor.clickStartTime = time.now()
                }
                if !isKeyDown(actor, .EDITOR_APPEND_SELECT) && pressed {
                    for i in 0..<len(editor.selectedObjects) {
                        id := editor.selectedObjects[i]
                        entity := engine.get_entity(&gameState.engineState, world, id)
                        if !engine.valid_entity(&gameState.engineState, entity) {
                            continue
                        }
                        if engine.is_movable_entity(entity) {
                            engine.set_entity_gravity(entity, true)
                        }
                    }
                    clear(&editor.selectedObjects)
                }

                timeDelay := time.diff(editor.clickStartTime, time.now())

                // fmt.println("Times", timeDelay, pressed, SINGLE_CLICK_DELAY, timeDelay > SINGLE_CLICK_DELAY)
                if timeDelay > SINGLE_CLICK_DELAY || pressed {

                    closest_entityID: engine.EntityID = engine.INVALID_ENTITY_ID
                    closest_entity: ^engine.Entity = nil
                    closest_distance: f32 = 99999.0

                    for ei in 0..<engine.get_entity_count(&gameState.engineState, world) {
                        entity := engine.get_entity_by_index(&gameState.engineState, world, ei)
                        if !engine.valid_entity(&gameState.engineState, entity) {
                            continue
                        }
                        entityID := entity.id
                        
                        min_pos, max_pos := get_min_max_point(entity)
                        hit, distance := ray_aabb_intersection(editor.editorCamera_pos, look_vector_normal, min_pos, max_pos)

                        if hit && distance > 0.7 && distance < 60 {
                            alreadyExists := false
                            // @TODO Maintain sorted list of selected objects
                            for si in 0..<len(editor.selectedObjects) {
                                if editor.selectedObjects[si] == entityID {
                                    alreadyExists = true
                                    break
                                }
                            }
                            if pressed {
                                if distance < closest_distance {
                                    closest_distance = distance
                                    if !alreadyExists {
                                        closest_entityID = entityID
                                        closest_entity = entity
                                    }
                                }
                            } else {
                                if !alreadyExists {
                                    append(&editor.selectedObjects, entityID)
                                    engine.set_entity_gravity(entity, false)
                                    entity.force = {}
                                    entity.vel = {}
                                }
                            }
                        }
                    }

                    if closest_entityID != engine.INVALID_ENTITY_ID {
                        append(&editor.selectedObjects, closest_entityID)
                        engine.set_entity_gravity(closest_entity, false)
                        closest_entity.force = {}
                        closest_entity.vel = {}
                    }
                }
            }
        }

        updateAxisMode :: proc (editor: ^Editor_State, actor: ^engine.Input_Actor) {
            if isKeyPressed(actor, .EDITOR_PLANE_XZ) {
                editor.axisMode = .PLANE_XZ
            }
            if isKeyPressed(actor, .EDITOR_PLANE_XY) {
                editor.axisMode = .PLANE_XY
            }
            if isKeyPressed(actor, .EDITOR_PLANE_YZ) {
                editor.axisMode = .PLANE_YZ
            }
            if isKeyPressed(actor, .EDITOR_AXIS_X) {
                editor.axisMode = .AXIS_X
            }
            if isKeyPressed(actor, .EDITOR_AXIS_Y) {
                editor.axisMode = .AXIS_Y
            }
            if isKeyPressed(actor, .EDITOR_AXIS_Z) {
                editor.axisMode = .AXIS_Z
            }
            if isKeyPressed(actor, .EDITOR_AXIS_CAMERA) {
                editor.axisMode = .AXIS_CAMERA
            }
        }

        if editor.tool == .MOVE {
            // @TODO When scrolling and axis mode is camera increase, decrease the distance from the camera.

            if isKeyPressed(actor, .PRIMARY_ACTION) {
                editor.averageObjectPos = average_object_pos(gameState)
                editor.origin_editorPos = editor.editorCamera_pos
                valid: bool
                valid, editor.startDragPoint = calculate_move_pos(gameState)
                if valid {
                    editor.dragging = true
                }
            }
            
            updateAxisMode(editor, actor)

            if editor.dragging {
                if !isKeyDown(actor, .PRIMARY_ACTION) {
                    end_event(gameState)
                    editor.dragging = false
                }
                valid, dragPoint := calculate_move_pos(gameState)
                if valid {
                    move_diff := dragPoint - editor.startDragPoint

                    if (len(editor.latestEvent.affectedObjects) == 0 && glsl.length(move_diff) > 0.001) {
                        for i in 0..<len(editor.selectedObjects) {
                            id := editor.selectedObjects[i]
                            entity := engine.get_entity(&gameState.engineState, world, id)
                            if !engine.valid_entity(&gameState.engineState, entity) {
                                continue
                            }
                            push_event_datapoint(gameState, id, entity.pos)
                        }
                    }

                    for i in 0..<len(editor.selectedObjects) {
                        id := editor.selectedObjects[i]
                        entity := engine.get_entity(&gameState.engineState, world, id)
                        if !engine.valid_entity(&gameState.engineState, entity) {
                            continue
                        }
                        entity.pos += move_diff
                    }
                    editor.startDragPoint = dragPoint
                }
            }
        }
        
        if editor.tool == .ROTATE {

            if isKeyPressed(actor, .PRIMARY_ACTION) {
                editor.averageObjectPos = average_object_pos(gameState)
                editor.origin_editorPos = editor.editorCamera_pos
                valid: bool
                valid, editor.startDragPoint = calculate_intersect_point(gameState)
                editor.true_startDragPoint = editor.startDragPoint
                if valid {
                    editor.dragging = true
                }
            }

            updateAxisMode(editor, actor)

            if editor.dragging {
                if !isKeyDown(actor, .PRIMARY_ACTION) {
                    end_event(gameState)
                    editor.dragging = false
                }
                valid, dragPoint := calculate_intersect_point(gameState)
                if valid {
                    axis_normal: vec3
                    {
                        look_mat := glsl.mat4Rotate(vec3{0,1,0}, editor.editorCamera_rot.y) *
                                    glsl.mat4Rotate(vec3{1,0,0}, editor.editorCamera_rot.x)
                        look_vector := glsl.normalize_vec3(look_mat[2].xyz) * -1

                        if editor.axisMode == .AXIS_CAMERA {
                            distance := glsl.length(editor.averageObjectPos - editor.origin_editorPos)
                            axis_normal = look_vector
                        }

                        #partial switch editor.axisMode {
                            case .PLANE_XY: axis_normal = {1,0,0}
                            case .PLANE_XZ: axis_normal = {0,1,0}
                            case .PLANE_YZ: axis_normal = {0,0,1}
                            case .AXIS_X:   axis_normal = {1,0,0}
                            case .AXIS_Y:   axis_normal = {0,1,0}
                            case .AXIS_Z:   axis_normal = {0,0,1}
                        }
                    }
                    original_dir := glsl.normalize(editor.true_startDragPoint - editor.averageObjectPos)
                    previous_dir := glsl.normalize(editor.startDragPoint - editor.averageObjectPos)
                    current_dir := glsl.normalize(dragPoint - editor.averageObjectPos)

                    angle := math.atan2(
                        glsl.dot(axis_normal, glsl.cross(previous_dir, current_dir)),
                        glsl.dot(previous_dir, current_dir)
                    )
                    total_angle := math.atan2(
                        glsl.dot(axis_normal, glsl.cross(original_dir, current_dir)),
                        glsl.dot(original_dir, current_dir)
                    )

                    snapping := isKeyDown(actor, .EDITOR_APPEND_SELECT)

                    if (len(editor.latestEvent.affectedObjects) == 0 && angle > 0.001) {
                        for i in 0..<len(editor.selectedObjects) {
                            id := editor.selectedObjects[i]
                            entity := engine.get_entity(&gameState.engineState, world, id)
                            if !engine.valid_entity(&gameState.engineState, entity) {
                                continue
                            }
                            push_event_datapoint(gameState, id, entity.rot)
                        }
                    }

                    delta_rot := glsl.quatAxisAngle(axis_normal, angle)

                    for i in 0..<len(editor.selectedObjects) {
                        id := editor.selectedObjects[i]
                        entity := engine.get_entity(&gameState.engineState, world, id)
                        if !engine.valid_entity(&gameState.engineState, entity) {
                            continue
                        }
                        if snapping {
                            rz, rx, ry := linalg.euler_angles_zxy_from_quaternion_f32(entity.rot)

                            snapped_angle := math.round(total_angle / (math.PI / 4.0)) * (math.PI / 4.0)

                            if editor.axisMode == .AXIS_X || editor.axisMode == .PLANE_YZ {
                                rx = snapped_angle
                            } else if editor.axisMode == .AXIS_Y || editor.axisMode == .PLANE_XZ {
                                ry = snapped_angle
                            } else if editor.axisMode == .AXIS_Z || editor.axisMode == .PLANE_XY {
                                rz = snapped_angle
                            }

                            final_rot := linalg.quaternion_from_euler_angles_f32(rz, rx, ry, .ZXY)
                            entity.rot = final_rot
                        } else {
                            entity.rot = delta_rot * entity.rot
                        }
                    }
                    editor.startDragPoint = dragPoint
                }
            }
        }

        if editor.tool == .SCALE {

            if isKeyPressed(actor, .PRIMARY_ACTION) {
                editor.averageObjectPos = average_object_pos(gameState)
                editor.origin_editorPos = editor.editorCamera_pos
                valid: bool
                valid, editor.startDragPoint = calculate_move_pos(gameState)
                editor.true_startDragPoint = editor.startDragPoint
                if valid {
                    editor.dragging = true
                }
            }

            updateAxisMode(editor, actor)

            if editor.dragging {
                if !isKeyDown(actor, .PRIMARY_ACTION) {
                    end_event(gameState)
                    editor.dragging = false
                }
                valid, dragPoint := calculate_move_pos(gameState)
                if valid {
                    move_diff := dragPoint - editor.startDragPoint

                    if (len(editor.latestEvent.affectedObjects) == 0 && glsl.length(move_diff) > 0.001) {
                        for i in 0..<len(editor.selectedObjects) {
                            id := editor.selectedObjects[i]
                            entity := engine.get_entity(&gameState.engineState, world, id)
                            if !engine.valid_entity(&gameState.engineState, entity) {
                                continue
                            }
                            push_event_datapoint(gameState, id, entity.scale)
                        }
                    }
                    factor: f32
                    if editor.axisMode == .AXIS_CAMERA {
                        scale_direction := glsl.normalize(editor.true_startDragPoint - editor.averageObjectPos)
                        dot_product := glsl.dot(move_diff, scale_direction)
                        handle_distance := glsl.length(editor.true_startDragPoint - editor.averageObjectPos)
                        factor = 1.0 + dot_product / handle_distance
                        factor = max(factor, 0.001)
                    } else {
                        if editor.true_startDragPoint.x < editor.averageObjectPos.x {
                            move_diff.x *= -1
                        }
                        if editor.true_startDragPoint.y < editor.averageObjectPos.y {
                            move_diff.y *= -1
                        }
                        if editor.true_startDragPoint.z < editor.averageObjectPos.z {
                            move_diff.z *= -1
                        }
                    }


                    for i in 0..<len(editor.selectedObjects) {
                        id := editor.selectedObjects[i]
                        entity := engine.get_entity(&gameState.engineState, world, id)
                        if !engine.valid_entity(&gameState.engineState, entity) {
                            continue
                        }
                        
                        if editor.axisMode == .AXIS_CAMERA {
                            entity.scale *= factor
                        } else {
                            entity.scale += 2*move_diff
                        }
                    }
                    editor.startDragPoint = dragPoint
                }
            }
        }
        
        if editor.tool == .ASSET_PICKER {
            scroll := getScrolledY(actor)

            if (len(editor.latestEvent.affectedObjects) == 0 && scroll != 0) {
                for i in 0..<len(editor.selectedObjects) {
                    id := editor.selectedObjects[i]
                    entity := engine.get_entity(&gameState.engineState, world, id)
                    if !engine.valid_entity(&gameState.engineState, entity) {
                        continue
                    }
                    push_event_datapoint(gameState, id, entity.asset)
                }
            }

            x := editor.asset_index_f32 + scroll
            y := cast(f32)editor.asset_max
            editor.asset_index_f32 = x - y * math.floor(x / y)
            editor.asset_index = cast(int)math.floor(editor.asset_index_f32)
            asset := editor.assetsToPick[editor.asset_index]
            for ei in editor.selectedObjects {
                entity := engine.get_entity(&gameState.engineState, world, ei)
                if !engine.valid_entity(&gameState.engineState, entity) {
                    continue
                }
                entity.asset = asset
            }
        }

        if isKeyPressed(actor, .EDITOR_SPAWN_CUBE) {
            end_event(gameState)
            // create entity 5 m in front of camera
            // fmt.printfln("Spawn cube")

            begin_event(gameState, .CREATE_OBJECT)
            
            entity := engine.create_entity(&gameState.engineState, world)
            entity.asset = gameState.engineState.render_state.cube_asset

            look_mat := glsl.mat4Rotate(vec3{0,1,0}, editor.editorCamera_rot.y) *
                        glsl.mat4Rotate(vec3{1,0,0}, editor.editorCamera_rot.x)
            look_vector := glsl.normalize_vec3(look_mat[2].xyz) * -1
            
            entity.pos = editor.editorCamera_pos + look_vector * 5

            if isKeyDown(actor, .EDITOR_APPEND_SELECT) {
                entity.type = .MONSTER
                entity.flags |= engine.ENTITY_FLAG_MOVABLE
            } else {
                entity.type = .STATIC
            }

            push_event_empty(gameState, entity.id)

            end_event(gameState)
        }
        
        if isKeyPressed(actor, .EDITOR_TOGGLE_MOVABLE) {
            end_event(gameState)

            for i in 0..<len(editor.selectedObjects) {
                id := editor.selectedObjects[i]
                entity := engine.get_entity(&gameState.engineState, world, id)
                if !engine.valid_entity(&gameState.engineState, entity) {
                    continue
                }
                entity.flags ~= engine.ENTITY_FLAG_MOVABLE
            }
        }
        
        if isKeyPressed(actor, .EDITOR_UNDO) {
            end_event(gameState)

            if editor.eventHistoryIndex > 0 {
                editor.eventHistoryIndex -= 1
                lastEvent := &editor.eventHistory[editor.eventHistoryIndex]
                for i in 0..<len(lastEvent.affectedObjects) {
                    point := &lastEvent.affectedObjects[i]
                    entity := engine.get_entity(&gameState.engineState, world, point.entityID)
                    #partial switch lastEvent.eventType {
                        case .MOVE_OBJECT:
                            tmp := entity.pos
                            entity.pos = point.dataPoint.(vec3)
                            point.dataPoint = tmp
                        case .ROTATE_OBJECT:
                            tmp := entity.rot
                            entity.rot = point.dataPoint.(glsl.quat)
                            point.dataPoint = tmp
                        case .SCALE_OBJECT:
                            tmp := entity.scale
                            entity.scale = point.dataPoint.(vec3)
                            point.dataPoint = tmp
                        case .CHANGE_ASSET_OBJECT:
                            tmp := entity.asset
                            entity.asset = point.dataPoint.(^engine.Asset)
                            point.dataPoint = tmp
                        case .CREATE_OBJECT:
                            engine.set_killed_entity(entity, true)
                        case .DELETE_OBJECT:
                            engine.set_killed_entity(entity, false)
                    }
                }
            }
        }

        if isKeyPressed(actor, .EDITOR_REDO) {
            end_event(gameState)

            if editor.eventHistoryIndex < len(editor.eventHistory) {
                lastEvent := &editor.eventHistory[editor.eventHistoryIndex]
                for i in 0..<len(lastEvent.affectedObjects) {
                    point := &lastEvent.affectedObjects[i]
                    entity := engine.get_entity(&gameState.engineState, world, point.entityID)
                    #partial switch lastEvent.eventType {
                        case .MOVE_OBJECT:
                            tmp := entity.pos
                            entity.pos = point.dataPoint.(vec3)
                            point.dataPoint = tmp
                        case .ROTATE_OBJECT:
                            tmp := entity.rot
                            entity.rot = point.dataPoint.(glsl.quat)
                            point.dataPoint = tmp
                        case .SCALE_OBJECT:
                            tmp := entity.scale
                            entity.scale = point.dataPoint.(vec3)
                            point.dataPoint = tmp
                        case .CHANGE_ASSET_OBJECT:
                            tmp := entity.asset
                            entity.asset = point.dataPoint.(^engine.Asset)
                            point.dataPoint = tmp
                        case .CREATE_OBJECT:
                            engine.set_killed_entity(entity, false)
                        case .DELETE_OBJECT:
                            engine.set_killed_entity(entity, true)
                    }
                }
                editor.eventHistoryIndex += 1
            }
        }
    }

}






render_editor :: proc (gameState: ^GameState) {
    editor := &gameState.editor
    // UI stuff
    // Lines and axis for cube and resize things


    world := engine.get_world(&gameState.engineState, gameState.activeWorldId)



    if editor.editorMode != .NONE {

        wireframe_color: vec3 = {1,0.1,0.1}
        
        for i in 0..<len(editor.selectedObjects) {
            id := editor.selectedObjects[i]
            entity := engine.get_entity(&gameState.engineState, world, id)
            if !engine.valid_entity(&gameState.engineState, entity) {
                continue
            }

            pos, scale := get_pos_scale(entity)
            scale += vec3{0.01,0.01,0.01}
            
            transform := glsl.mat4Translate(pos) * glsl.mat4Scale(scale)
            // Wireframes get squished for some reason
            // transform := glsl.mat4Translate(pos) * glsl.mat4Scale(scale) * glsl.mat4FromQuat(entity.rot)

            engine.submit_wireframe(&gameState.engineState, transform, wireframe_color)
        }
        
        origin_color: vec3 = {0.7,0.0,0.0}
        

        transform := linalg.MATRIX4F32_IDENTITY
        engine.submit_wireframe(&gameState.engineState, transform, origin_color)



        // Render asset choices

        crosshair_color: [4]f32 = { 0.1, 0.9, 0.1, 1 }
        w : f32 = cast(f32)gameState.engineState.render_state.width
        h : f32 = cast(f32)gameState.engineState.render_state.height
        crosshair_size : f32 = 4

        engine.submit_rect(&gameState.engineState, w/2 - crosshair_size/2, h/2 - crosshair_size/2, crosshair_size, crosshair_size, crosshair_color)


    }

    if editor.enabledHitboxes {
        hitbox_color: vec3 = {1.0, 0.8, 0.1}
        
        for ei in 0..<engine.get_entity_count(&gameState.engineState, world) {
            entity := engine.get_entity_by_index(&gameState.engineState, world, ei)
            if !engine.valid_entity(&gameState.engineState, entity) {
                continue
            }
            if engine.is_hidden_entity(entity) {
                continue
            }

            if entity.asset != nil && entity.asset.model != nil && len(entity.asset.model.colliders) > 0 {
                
                for &col in entity.asset.model.colliders {
                    min_pos, max_pos := get_min_max_point_collider(entity, &col)
                    
                    // get_pos_scale :: proc (entity: ^engine.Entity) -> (vec3, vec3) {
                    pos   := (max_pos + min_pos)/2
                    scale := max_pos - min_pos
                    //     min_pos, max_pos := get_min_max_point(entity)
                    //     return pos, scale
                    // }
                    // pos, scale := get_pos_scale(entity)
                    scale += vec3{0.01,0.01,0.01}

                    transform := glsl.mat4Translate(pos) * glsl.mat4Scale(scale)
                    // Wireframes get squished for some reason
                    // transform := glsl.mat4Translate(pos) * glsl.mat4Scale(scale) * glsl.mat4FromQuat(entity.rot)

                    engine.submit_wireframe(&gameState.engineState, transform, hitbox_color)
                }
            } else {
                pos, scale := get_pos_scale(entity)
                scale += vec3{0.01,0.01,0.01}

                transform := glsl.mat4Translate(pos) * glsl.mat4Scale(scale)
                // Wireframes get squished for some reason
                // transform := glsl.mat4Translate(pos) * glsl.mat4Scale(scale) * glsl.mat4FromQuat(entity.rot)

                engine.submit_wireframe(&gameState.engineState, transform, hitbox_color)
            }


            
        }
    }

}
quaternion_angle_on_axis :: proc(q: glsl.quat, axis: vec3) -> f32 {
    // Project quaternion's vector part onto the axis.
    projected := glsl.dot(q.xyz, axis)

    return 2.0 * math.atan2(projected, q.w)
}
quaternion_rotate_vec3 :: proc(q: glsl.quat, v: vec3) -> vec3 {
    qv := vec3{q.x, q.y, q.z}

    t := 2.0 * glsl.cross(qv, v)

    return v + q.w * t + glsl.cross(qv, t)
}
vec3_min :: proc(a, b: vec3) -> vec3 {
    return {
        min(a.x, b.x),
        min(a.y, b.y),
        min(a.z, b.z),
    }
}

vec3_max :: proc(a, b: vec3) -> vec3 {
    return {
        max(a.x, b.x),
        max(a.y, b.y),
        max(a.z, b.z),
    }
}
get_min_max_point :: proc (entity: ^engine.Entity) -> (vec3, vec3) {
    min_pos : vec3
    max_pos : vec3 
    if entity.asset != nil && entity.asset.model != nil {
        // Get bounding box and consider rotation.
        // @TODO I would say this is quite expensive.
        //   Might be worth caching the bounding box.
        min_pos = {max(f32), max(f32), max(f32)}
        max_pos = {min(f32), min(f32), min(f32)}
        local_x: [2]f32 = { entity.asset.model.min_point.x, entity.asset.model.max_point.x }
        local_y: [2]f32 = { entity.asset.model.min_point.y, entity.asset.model.max_point.y }
        local_z: [2]f32 = { entity.asset.model.min_point.z, entity.asset.model.max_point.z }
        model_correction := glsl.quatAxisAngle(vec3{0, 1, 0}, math.PI)

        for x in 0..<2 {
            for y in 0..<2 {
                for z in 0..<2 {
                    corner := vec3{local_x[x], local_y[y], local_z[z]}
                    corner *= entity.scale

                    rotated := quaternion_rotate_vec3(entity.rot * model_correction, corner)
                    world := entity.pos + rotated

                    min_pos = vec3_min(min_pos, world)
                    max_pos = vec3_max(max_pos, world)
                }
            }
        }

        // Ignore rotation
        // min_pos = entity.pos + entity.asset.model.min_point * entity.scale
        // max_pos = entity.pos + entity.asset.model.max_point * entity.scale
    } else {
        min_pos = entity.pos - entity.scale/2
        max_pos = entity.pos + entity.scale/2
    }
    return min_pos, max_pos
    // return vec3_min(min_pos, max_pos), vec3_max(min_pos, max_pos)
}

get_min_max_point_collider :: proc (entity: ^engine.Entity, collider: ^engine.Collider) -> (vec3, vec3) {
    min_pos : vec3
    max_pos : vec3 
    
    // @TODO I would say this is quite expensive.
    //   Might be worth caching the bounding box.
    min_pos = {max(f32), max(f32), max(f32)}
    max_pos = {min(f32), min(f32), min(f32)}
    local_x: [2]f32 = { collider.min_point.x, collider.max_point.x }
    local_y: [2]f32 = { collider.min_point.y, collider.max_point.y }
    local_z: [2]f32 = { collider.min_point.z, collider.max_point.z }
    model_correction := glsl.quatAxisAngle(vec3{0, 1, 0}, math.PI)

    for x in 0..<2 {
        for y in 0..<2 {
            for z in 0..<2 {
                corner := vec3{local_x[x], local_y[y], local_z[z]}
                corner *= entity.scale

                rotated := quaternion_rotate_vec3(entity.rot * model_correction, corner)
                world := entity.pos + rotated

                min_pos = vec3_min(min_pos, world)
                max_pos = vec3_max(max_pos, world)
            }
        }
    }


    // min_pos = max(f32), max(f32), max(f32)}
    // max_pos = 

    // Ignore rotation
    // min_pos = entity.pos + entity.asset.model.min_point * entity.scale
    // max_pos = entity.pos + entity.asset.model.max_point * entity.scale

    return min_pos, max_pos
    // return vec3_min(min_pos, max_pos), vec3_max(min_pos, max_pos)
}

get_pos_scale :: proc (entity: ^engine.Entity) -> (vec3, vec3) {
    min_pos, max_pos := get_min_max_point(entity)
    pos   := (max_pos + min_pos)/2
    scale := max_pos - min_pos
    return pos, scale
}


ray_sphere_intersection :: proc(
    origin: vec3,
    direction: vec3, // Must be normalized
    center: vec3,
    radius: f32,
) -> (hit: bool, distance: f32) {
    // min_distance : f32 = 2.0 / 0.25 // make this a parameter if we have more use cases for this function
    // max_distance : f32 = 10.0 / 0.25

    // // Closest point on ray
    // t := glsl.dot(center - origin, direction)

    // // filter out close objects, for example the player/editor entity where the ray is coming from
    // if t < min_distance {
    //     return false
    // }
    // if t > max_distance {
    //     return false
    // }

    // closest := origin + direction * t
    // distance_sq := glsl.dot(center - closest, center - closest)

    // if distance_sq > radius * radius {
    //     return false
    // }
    // return true
    oc := center - origin

    t := glsl.dot(oc, direction)

    if t < 0 {
        return false, 0
    }

    closest := origin + direction * t
    distance_sq := glsl.dot(center - closest, center - closest)

    if distance_sq > radius * radius {
        return false, 0
    }

    thc_sq := radius * radius - distance_sq
    thc := glsl.sqrt(thc_sq)

    return true, t - thc
}

ray_plane_intersection :: proc(
    origin: vec3,
    direction: vec3,
    plane_point: vec3,
    plane_normal: vec3,
) -> (hit: bool, position: vec3) {
    denom := glsl.dot(direction, plane_normal)

    if abs(denom) < 0.0001 {
        return false, {}
    }

    t := glsl.dot(plane_point - origin, plane_normal) / denom

    if t < 0 {
        return false, {}
    }

    return true, origin + direction * t
}

ray_aabb_intersection :: proc(
    origin: vec3,
    direction: vec3, // Must be normalized
    box_min: vec3,
    box_max: vec3,
) -> (hit: bool, distance: f32) {
    t_min : f32 = 0.0
    t_max := max(f32)

    for axis in 0..<3 {
        if direction[axis] == 0 {
            // Ray is parallel to this pair of planes.
            if origin[axis] < box_min[axis] || origin[axis] > box_max[axis] {
                return false, 0
            }
            continue
        }

        t1 := (box_min[axis] - origin[axis]) / direction[axis]
        t2 := (box_max[axis] - origin[axis]) / direction[axis]

        t_near := min(t1, t2)
        t_far  := max(t1, t2)

        t_min = max(t_min, t_near)
        t_max = min(t_max, t_far)

        if t_min > t_max {
            return false, 0
        }
    }

    return true, t_min
}
