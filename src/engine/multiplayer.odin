package central;

import "../engine"
import "core:net"
import "core:fmt"
import "core:os"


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


NetworkState :: struct {
    endpoint: net.Endpoint,

}

connect_to_server :: proc (state: ^NetworkState, address: string, port: u16) {
    address, ok := net.parse_ip4_address("127.0.0.1")
    if !ok {
        return
    }

    socket, err := net.dial_tcp_from_address_and_port(
        address,
        cast(int)port,
    )
    if err != nil {
        fmt.println("Connection failed:", err)
        return
    }
    fmt.println("I am connected!")

    // defer net.close(socket)


    message := "Hello server!"

    sent, send_err := net.send_tcp(socket, transmute([]u8)message)
    if send_err != nil {
        fmt.println("Send failed:", send_err)
    }

    buffer: [1024]u8

    received, recv_err := net.recv_tcp(socket, buffer[:])
    if recv_err != nil {
        fmt.println("Receive failed:", recv_err)
    }

    data := buffer[:received]

}


start_server :: proc (state: ^NetworkState, port: u16) {

    address, ok := net.parse_ip4_address("0.0.0.0")
    if !ok {
        fmt.println("ERROR: Could not parse ipv4 address")
        os.exit(1)
    }

    endpoint := net.Endpoint {
        address = address,
        port = cast(int)port
    }
    
    listener, err := net.listen_tcp(endpoint)
    if err != nil {
        fmt.printfln("ERROR: Cannot listen, %v", err)
        os.exit(1)
    }

    fmt.printfln("Listening on port %v", port)

    // @TODO Spawn listener thread

    // @TODO Spawn thread for each connection.
    //   In the future we may do it differently but it'll do for now.

    for {
        client, remote, err := net.accept_tcp(listener)
        if err != nil {
            fmt.println("Accept failed:", err)
            continue
        }

        fmt.println("Client connected:", remote)

        // Handle client.
        // defer net.close(client)
    
        buffer: [1024]u8
        for {
            received, recv_err := net.recv_tcp(client, buffer[:])
            if recv_err != nil {
                fmt.println("Receive failed:", recv_err)
                break
            }

            data := buffer[:received]

            fmt.printfln("CLIENT: %v", transmute(string)data)
        }
    }
    
}
