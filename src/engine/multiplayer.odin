package engine;

import "core:net"
import "core:fmt"
import "core:os"
import "core:thread"
import "core:sync"

import "core:container/xar"

WanderPacket_CreateEntity :: struct {
    id: EntityID,
    position: vec3,
    scale: vec3,
    rotation: vec3,
    vel: vec3,

    type: EntityType,
    flags: EntityFlag,
    assetId: AssetID,

    worldID: WorldID,
}

WanderPacket_Position :: struct {
    entityId: EntityID,
    position: vec3,
    rotation: vec3,
}

WanderPacket :: struct {
    // We can put some flags and metadata here if we want.
    content: union {
        WanderPacket_CreateEntity,
        WanderPacket_Position,
    }
}

NetworkConnection :: struct {
    isClientConnection: bool, // If TRUE then it is a connection to a client. The socket came from accept function.
                              // If FALSE then it is a server connection, a client which connected to a server.
    thr: ^thread.Thread,
    socket: net.TCP_Socket,
    endpoint: net.Endpoint,

    networkState: ^NetworkState,
}

NetworkState :: struct {
    // Common
    connections_mutex: sync.Mutex,
    num_threads_in_handler: u32,

    // Client fields
    serverConnections: xar.Array(NetworkConnection, 4),

    // Server fields
    endpoint: net.Endpoint,
    listenerSocket: net.TCP_Socket,
    listener_thr: ^thread.Thread,

    clientConnections: xar.Array(NetworkConnection, 16),

    message_handler: proc(connection: ^NetworkConnection, data: []u8),
}

// Note that these thread procedures will rarely change.
// Therefore it's fine if we do not hotreload them.
// What matters is the message_handler procedures which
// keep in network state struct and replace when DLL reloads.

listener_thread :: proc (thr: ^thread.Thread) {
    state := cast(^NetworkState)thr.data

    // @TODO We spawn thread for each connected client.
    //   For 100+ connections that's a lot of threads and
    //   it might not be so efficient. epoll or something like that
    //   might be better. But we keep it simple for now.

    for {
        clientSocket, remote, err := net.accept_tcp(state.listenerSocket)
        if err != nil {
            fmt.println("Accept failed:", err)
            continue
        }

        sync.mutex_lock(&state.connections_mutex)
        defer sync.mutex_unlock(&state.connections_mutex)

        clientConnection, xar_err := xar.push_back_elem_and_get_ptr(&state.clientConnections, {})
        if xar_err != nil {
            panic("listener_thread: xar.push_back_elem_and_get_ptr failed, out of memory?")
        }
        clientConnection.isClientConnection = true
        clientConnection.networkState = state
        clientConnection.socket = clientSocket
        clientConnection.endpoint = remote

        fmt.println("Client connected:", remote)

        {
            thr := thread.create(clientcon_handler_thread)
            thr.data = clientConnection
            clientConnection.thr = thr
            thread.start(thr)
        }

    }

    net.close(state.listenerSocket) 
}

clientcon_handler_thread :: proc (thr: ^thread.Thread) {
    clientConnection := cast(^NetworkConnection)thr.data
    networkState := clientConnection.networkState

    buffer: [1500]u8
    for {
        receivedBytes, recv_err := net.recv_tcp(clientConnection.socket, buffer[:])
        if receivedBytes == 0 {
            break
        }
        if recv_err != nil {
            fmt.println("Receive failed:", recv_err)
            break
        }

        data := buffer[:receivedBytes]

        sync.atomic_add(&networkState.num_threads_in_handler, 1)
        handler := sync.atomic_load(&networkState.message_handler)
        if handler != nil {
            handler(clientConnection, data)
        }
        sync.atomic_sub(&networkState.num_threads_in_handler, 1)
    }

    // @TODO Cleanup

    net.close(clientConnection.socket)
}

servercon_handler_thread :: proc (thr: ^thread.Thread) {
    serverConnection := cast(^NetworkConnection)thr.data
    networkState := serverConnection.networkState

    buffer: [1500]u8
    for {
        receivedBytes, recv_err := net.recv_tcp(serverConnection.socket, buffer[:])
        if receivedBytes == 0 {
            break
        }
        if recv_err != nil {
            fmt.println("Receive failed:", recv_err)
            break
        }

        data := buffer[:receivedBytes]

        sync.atomic_add(&networkState.num_threads_in_handler, 1)
        handler := sync.atomic_load(&networkState.message_handler)
        if handler != nil {
            handler(serverConnection, data)
        }
        sync.atomic_sub(&networkState.num_threads_in_handler, 1)
    }

    // @TODO Cleanup

    net.close(serverConnection.socket)

    // message := "Hello server!"

    // sent, send_err := net.send_tcp(socket, transmute([]u8)message)
    // if send_err != nil {
    //     fmt.println("Send failed:", send_err)
    // }

    // buffer: [1024]u8

    // received, recv_err := net.recv_tcp(socket, buffer[:])
    // if recv_err != nil {
    //     fmt.println("Receive failed:", recv_err)
    // }

    // data := buffer[:received]
}

// @TODO Implement a way to send messages.
// send_message :: proc (connection: ^NetworkConnection, data: [u8]) { }

// The message handler does not care whether the connection is TCP or UDP.
message_handler :: proc (connection: ^NetworkConnection, data: []u8) {
    if connection.isClientConnection {
        fmt.printfln("FROM CLIENT: %v", transmute(string)data)
    } else {
        fmt.printfln("FROM SERVER: %v", transmute(string)data)
    }


}

// Not thread safe. Should only be called once when server game instance starts. (from engine_init)
start_server :: proc (state: ^NetworkState, port: u16) {


    address, ok := net.parse_ip4_address("0.0.0.0")
    if !ok {
        fmt.println("ERROR: Could not parse ipv4 address")
        os.exit(1)
    }

    state.endpoint = net.Endpoint {
        address = address,
        port = cast(int)port
    }
    
    err: net.Network_Error
    state.listenerSocket, err = net.listen_tcp(state.endpoint)
    if err != nil {
        fmt.printfln("ERROR: Cannot listen, %v", err)
        os.exit(1)
    }

    fmt.printfln("Listening on port %v", port)

    {
        thr := thread.create(listener_thread)
        thr.data = state
        state.listener_thr = thr
        thread.start(thr)
    }

    // @TODO Handle shutdown/cleanup of listener thread somwehere

}

// Returns true if connected OR if already connected.
connect_to_server :: proc (state: ^NetworkState, address: string, port: u16) -> bool {

    address, ok := net.parse_ip4_address("127.0.0.1")
    if !ok {
        return false
    }

    endpoint := net.Endpoint {
        address = address,
        port = cast(int)port,
    }

    sync.mutex_lock(&state.connections_mutex)
    defer sync.mutex_unlock(&state.connections_mutex)

    iter := xar.array_iterator(&state.serverConnections)
    for {
        ptr, idx, ok := xar.iterate_by_val(&iter)
        if !ok {
            break
        }

        if ptr.endpoint.address == address && ptr.endpoint.port == cast(int)port {
            // Already connected.
            // @TODO Check if connection was shutdown.
            //   We don't remove them if they are currently.
            //   Perhaps we shouldn't. Perhaps we should reuse if it is shutdown here.
            //   No way to tell if it is at the moment.
            return false
        }
    }

    socket, err := net.dial_tcp_from_endpoint(endpoint)
    if err != nil {
        fmt.println("Connection failed:", err)
        return false
    }


    serverConnection, xar_err := xar.push_back_elem_and_get_ptr(&state.serverConnections, {})
    if xar_err != nil {
        panic("connect_to_server: xar.push_back_elem_and_get_ptr failed, out of memory?")
    }
    serverConnection.networkState = state
    serverConnection.socket = socket
    serverConnection.endpoint = endpoint

    fmt.printfln("Connected to %v:%v", address, port)

    {
        thr := thread.create(servercon_handler_thread)
        thr.data = serverConnection
        serverConnection.thr = thr
        thread.start(thr)
    }

    return true
}
