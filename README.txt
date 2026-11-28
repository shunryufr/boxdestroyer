BoxDestroyer Advanced 2.1.0 - FFXI Retail / Windower 4

INSTALLATION
1. Extract the folder "boxdestroyer" into Windower/addons/.
2. Confirm that the folder contains boxdestroyer.lua, messages.lua,
   search_settings.lua and the data folder.
3. In game, run: //lua load boxdestroyer
4. Examine/click a brown Treasure Casket. The addon reads the lock feedback
   from incoming game packets and updates its remaining candidate numbers.

FEATURES
- Retains the original packet-based BoxDestroyer brown-casket solver.
- Displays a movable in-game text window (when Windower's texts library loads).
- Shows the number of remaining combinations and a concise candidate preview.
- Recommends whether to examine the lock again or try a number.
- Adds commands for help, show/hide, status, candidate listing and reset.
- Guards against missing zone message IDs and missing casket mob data.
- Saves the window visibility setting through Windower config.

COMMANDS
//boxdestroyer help       Show commands
//boxdestroyer show       Show the window
//boxdestroyer hide       Hide the window
//boxdestroyer toggle     Toggle the window
//boxdestroyer status     Show remaining combinations
//boxdestroyer list       Print all remaining combinations
//boxdestroyer reset      Reset the active casket solver
//boxdestroyer reset all  Reset all tracked caskets

NOTES
- This version handles brown Treasure Caskets with the original 10-99 lock puzzle.
  Gold Treasure Caskets use a different puzzle and are not supported.
- Zone message lookup is restricted to the active entries supplied in
  search_settings.lua. The addon generates data/message_ids.lua from the local
  FFXI DAT files on first load (or after a game version change).
- The first-load DAT scan can fail if a configured DAT is absent or the FFXI
  installation path is inaccessible. In that case, check search_settings.lua.
- The solver only recommends a number; it does not enter combinations or
  automate interaction with the game.
- Windower bundled libraries used: pack, tables, chat, config, bit, strings,
  lists, files, and (optionally) texts.

Original BoxDestroyer copyright and BSD license notice are retained in the Lua file.
