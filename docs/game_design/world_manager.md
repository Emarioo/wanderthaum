

How do you manage worlds in the game.

In the world forge.

A world is a folder in `userdata/saves`.

When a folder is added or removed there it is recognized and updated in the game.
Updated means removing portals for worlds that no longer exist and adding
portals for worlds that are new.

We use a file watcher to detect changes in the saves folder.
These changes may not represent the state on the disk because they could be out of date.
In theory a folder could have been added, moved, deleted before we polled the file watcher.


When changing list of worlds we have input tick thread checking it
