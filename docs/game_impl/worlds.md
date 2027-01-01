
Wanderthaum is a game.

The game is a program that runs on Linux and Windows.

The program creates a window which shows pixels and pressing keys and mouse makes you interract with it.

The window is the view into the Wanderthaum universe.

The universe has multiple worlds.

The view is a camera positioned somewhere in one of the worlds.

You can move to different worlds through portals.

Looking at a portal gives you a peek of the entities on the other side of it, a glimse into the world.

The program runs a simulation of the world.

A world is idle when no program simulates the world. Or when no camera views the world.

**What does this mean for the game?**

- The game can load and simulate multiple worlds at once.
- The renderer can draw multiple worlds. One world is generally the active world and other worlds are glimses.
- If world is local then the game owns the simulation of that world.
- If the world is remote then the simulation is shared by another game instance which owns the simulation.