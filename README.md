# Stats++

An openplanet plugin for Trackmania 2020.

Records detailed stats per map, including all core functionality of Grinding Stats in addition to logging speeds at each cp for every run, where you respawn/reset, and much more. A hud displays some information like time on map and best no-respawn time, but the meat of the plugin is in the detailed race data recorded to a local database file. 

## What it tracks

Each session on a map is recorded with time on map, driving time and whether you are solo or online (including the game mode and server).

Within a session, every attempt is saved as a run. A run records how it ended (fin, reset, leaving map), its race time and finish time, your no-respawn time, the highest cp you reached, how many respawns you had, and how far you drove. For runs that don't finish, it additionally logs where the car was and how fast it was going when you reset. Every checkpoint split is also logged along with the speed and position when you crossed it. Each respawn logs the cp you returned to, plus where you were and how fast you were going just before.

## Privacy

There are no network requests within this plugin and all data is saved on your local computer, meaning there is no risk to reveal secret records or maps.

## In game

HUD overlay with whatever stats you want shown with the option for in-game, F3 (openplanet overlay) only, or not shown.

Possible stats to display include:
- Wall time
- Driving time (same rules as Grinding Stats)
- Race time (literally the timer in game summed up over all runs, including afk time and stuff)
- Run count
- Finish count
- Reset count
- Respawn count
- PB time
- Best no-respawn time
- First finish time 
- Previous finish time
- Average finish time


## Data parsing

Everything is stored in a single SQLite file (`PluginStorage/stats-pp/stats.db`). Future versions will add an in-game viewer, but for now you can view detailed stats using the ai-generated viewer in this plugin's github, or by parsing the file in any way you see fit.

The viewer (`viewer/viewer.html`) only reads the file. Tags you give maps there are kept in your browser, not in `stats.db`; use Export and Import in the Tags box to back them up or move them to another browser.

## Requirements

- [MLHook](https://openplanet.dev/plugin/mlhook)
- [MLFeed: Race Data](https://openplanet.dev/plugin/mlfeedracedata)


Source and viewer: https://github.com/AShotkoski/stats-pp