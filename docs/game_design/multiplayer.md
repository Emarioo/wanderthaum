


# Servers in worldforge

This file `userdata/saves/servers.txt` specifies which servers The World Forge should query for worlds.

The world forge will ask the servers what worlds they provide and create portals for each
one on the platform.

Example of `servers.txt`:

```
[localhost]
address = "127.0.0.1"
port = 8879

[Home server]
address = "192.168.0.100"
port = 8879

[Friend's server]
address = "80.16.23.60"
port = 8879
```

