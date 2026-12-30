
Non-player characters.

If i am making the ART then it will suck. It will likely not be immersive and feel like a real world.
SO lets put a little extra effort into making the NPCs feel real.

The plan is that we only have entities. Entities are controlled by either a player or the AI system.
Entities whether controlled by the player or the AI system can interract with the same stuff in the world
in the same way.

An AI-controlled entity as well as a player can buy an item, craft a weapon, enter dungeon, cast spells.
The cooldown of crafting and ingredients required are all the same.

What might differ is that AI does not submit WASD keys to the entities as movement like a player does.
Each individual entity would then require an Actor instance which we could do but if we consider
100 goblins or citizens in a town we need something more efficient.


