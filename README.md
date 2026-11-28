# Stats++ (0.8.0)

Openplanet plugin for Trackmania (2020), formerly "Trackmania Stats", then "Statmania". It records per-map
stats into SQLite, shows a small HUD and a stats window, and comes with an offline web viewer (`viewer/`).

## What is recorded

- **Sessions**: one row each time you are on a map: mode (`solo` / `online`), game mode, server name and
  login (online), time on map (`wall_ms`, real time including pauses, menus and alt-tab) and driving time
  (`active_ms`, Grinding Stats rules: window focused, not paused and on the playing screen, not the end-of-race screen (solo only), past the countdown, not
  spectating, not idle).
- **Runs**: one row per attempt: end reason (`finish` / `reset` / `leave`), start and end time, duration,
  finish time, highest CP, respawns, PB flag, driving time and distance driven during the run, and the
  car's last position and speed (for non-finish runs). In solo a run begins only on the playing
  screen, so the end-of-race screen after a finish is not a run. A respawn before CP1 restarts the run in
  Trackmania; it is recorded as a run ending in `reset` (same as Grinding Stats). A `leave` run with no
  CP, no events and either no running clock or less than 20 m driven is not a run and is not recorded.
  Any other run that ends without a finish after less than 20 m driven (sitting at the start, then
  resetting) is recorded with `duration_ms = 0`, so it adds no race time; its driving time and distance
  are kept.
- **No-respawn time** of each finished run: the finish time minus the time lost to respawns, the same
  rule as MLFeed (and the No-Respawn Timer plugin). For every CP c the run respawned at, the loss is
  (last respawn's race time at c - split of c) + 1000 ms (0 ms before CP1); no respawn = the finish time.
- **Events** for each run: every CP (race time, lap, speed and front speed in km/h, and from 0.6.0 the car's
  position), every respawn (CP, race time, position and speed just before the teleport) and the finish
  (with its position from 0.6.0).
- **Driven line** of each map, from its fastest finish: the car's path, split into segments at every
  respawn so no line crosses a teleport, taken only while the race clock runs. Track length L = the
  shortest distance of a finished run of the map (optionally of finishes without respawns), loaded on map
  enter and updated after each finish. Each run gets step = L / points per track (at least 0.5 m) and room
  for points per track + extra points, both fixed at the run's start. Without L nothing is recorded, so the
  first finish on a map has no line. A full buffer stops recording and that run is not kept; so is a run
  picked up with its clock already running (plugin loaded mid-run) or one during which recording was off
  at any moment. A finish replaces the stored line when there is none, when the stored one is from an
  unfinished run (0.6 / 0.7 kept those; they are still drawn until replaced) or when it is faster. Recorded
  in memory and written in the run's transaction, only when it replaces the stored line.
- **Maps**: name, author, medal times, CPs per lap, laps, first/last seen, game PB at the first visit.
- **Ranks**: leaderboard position after a finish, one row per zone (World, continent, country, region).
- **Hidden flag and tags** per map (set in the stats window, see below).

Writes happen on map enter, at the end of each run (one transaction), at the disk save interval
(default 60 s), on map leave, on plugin unload, and when you hide a map or change its tags. Nothing is
written per frame.

Database: `OpenplanetNext/PluginStorage/stats-pp/stats.db` (WAL mode; checkpointed on map leave and
unload). Coming from an earlier name (Trackmania Stats: `PluginStorage/TrackmaniaStats/`; Statmania:
`PluginStorage/Statmania/`), move `stats.db` there by hand.

## Online play

Maps played on servers are tracked too (setting *General > Track online play*, default on). The tracking
gate is `ShouldTrack()`: solo when the game has a local `PlaygroundScript`, online otherwise, never in the
editor. Online-only rules:
- the pause check of driving time does not apply (as in Grinding Stats);
- a run ends as `reset` at its last race time when you stop racing (eliminated, gave up, spectating);
- no runs are started during warm-up (time on map still counts).

## Settings

| Category | Setting | Default |
|---|---|---|
| General | Enabled; Track online play; Hide new maps automatically; Hide HUD when the game UI is hidden; Lock HUD position; HUD: show session value next to total; HUD: show map name | on; on; off; on; off; off; off |
| Overlay (own tab) | One line per HUD row with **Always** / **F3 only** / **Hidden** buttons | time on map and driving time Always, the rest F3 only |
| Format | Timer decimals (0-3); Finish time decimals (0-3: PB, first / last / average finish, rank time); Always show hours on HUD timers; Show HUD row labels; Show date of first finish; Rank row zone (World / Continent / Country / Region); HUD background opacity; HUD font size; HUD label colour; HUD value colour; HUD outline (Off / Window / Each row) with colour, width and opacity | 0; 3; off; on; on; World; 0.85; 16; light grey; white; Off |
| Leaderboard | Fetch leaderboard position: `Off`, `PBsOnly`, `EveryFinish` (one background request per finish / PB) | EveryFinish |
| Driving time | Idle speed; Idle delay (seconds) | 2; 5 |
| Driven line | Record driven line; Points per track (50-2000); Extra points (0-2000); Track length from no-respawn finishes only | on; 500; 150; off |
| Storage | Disk save interval (seconds, 0 = off): timers are always saved when a run ends, when you leave the map and when the plugin unloads; the interval only adds saves in between. At 0 a crash loses at most the timer time since the last run ended; runs are never lost | 60 |
| Debug | Debug logging; Performance monitor | off; off |

The outline width applies to the window outline; row lines are always 1 px (ImGui table borders).

## HUD rows

Time on map, Driving time, Race time, Runs, Finishes, Resets, Respawns, PB (min of game PB and best
recorded finish), Best no-respawn, First finish (with date), Last finish, Avg finish, Rank (latest position in the chosen
zone and the time it belongs to). Strings are rebuilt only when a shown value or a format setting changes.

## Stats window

*Plugins > Stats++ > Stats window* (only while the Openplanet overlay is open). It opens on the map you
are playing, or on the map list in the main menu, and follows when you change maps. "Current map" goes
back to the loaded map.
- **Maps** tab: totals; text filter; tag filter buttons (several = maps with all of them); a sortable table
  (columns chosen in Options; the sort is remembered). Click a row to open the map; right-click for
  Hide / tags.
- **Hidden** tab: asks "Show hidden maps?" first. Hidden maps never appear anywhere else in the window
  (rows, totals, tag lists, auto-follow). The reveal ends when you switch tab, close the window or
  close the overlay.
- **Options** tab: columns (Author, Medal, Time on map, Driving time, Race time, Runs, Finishes, Resets,
  Respawns, Best, Best no-respawn, Average finish, Finish rate, World rank, First played, Last played, Tags), totals row,
  dates with or without time, and the performance monitor's numbers.
- **Map** page: Hide / Unhide, tags (click a tag to remove it, a known tag to add it, or type a new one),
  and the tabs Summary, Runs, Checkpoints, Sessions, Graphs. Runs and Summary show the no-respawn time;
  the PB progression graph can add each respawned finish at its no-respawn time ("No-respawn times").
  *X axis* (Date / Run # / Finish #, remembered) sets the x axis of the PB and leaderboard graphs: run # is
  the run's place among all runs of the map, finish # among its finishes. Hovering a point or bar shows its
  values (time, date, run # and finish #; position; count; CP and speed).
  The reset and respawn positions graph is a 3D view of the map's driven line, the mean CP positions
  (lap 1), the start and a ground grid on 32 m blocks at the lowest altitude, fitted to the plot at equal
  scale for the current view: drag to rotate, *Top view* for the top-down view (z down, as in the viewer);
  it opens in the top view for each map. When a line is stored, a line under the title says which run it is from.

Hiding also works from *Plugins > Stats++ > Hide current map* without opening the window. Hidden maps
are still tracked and the HUD is unchanged. The medal is a coloured dot for the best known time (best
recorded finish or game PB at the first visit) against the medal times.

Data is read from the database in a coroutine when the window opens, when you pick a map, when you press
Refresh, and at most every 2 s after a run or rank is saved for the shown map.

## Performance monitor

*Debug > Performance monitor* (or the checkbox in the window's Options tab). It times `Update()`, the HUD
render and the stats-window render with `Time::MicroStamp` (average and maximum over ~5 s windows) and
each run-end write, session save and stats-window load (total and largest single-frame chunk). The
numbers are in the stats window, Options tab. When off, each hook pays one bool test.

## Schema (v7)

```sql
CREATE TABLE meta     (key TEXT PRIMARY KEY, value TEXT);          -- schema_version
CREATE TABLE maps     (uid TEXT PRIMARY KEY, name TEXT, author TEXT, cps_per_lap INT, laps INT,
                       author_time INT, gold_time INT, silver_time INT, bronze_time INT,
                       first_seen INT, last_seen INT, game_pb_at_first_seen INT,
                       hidden INT NOT NULL DEFAULT 0);                                     -- v4
CREATE TABLE sessions (id INTEGER PRIMARY KEY, map_uid TEXT NOT NULL, mode TEXT, started_at INT,
                       ended_at INT, wall_ms INT DEFAULT 0, active_ms INT DEFAULT 0, plugin_version TEXT,
                       game_mode TEXT, server_name TEXT, server_login TEXT);              -- v3
CREATE TABLE runs     (id INTEGER PRIMARY KEY, session_id INT NOT NULL, map_uid TEXT NOT NULL,
                       started_at INT, end_reason TEXT, duration_ms INT, finish_ms INT, max_cp INT,
                       respawns INT, is_pb INT DEFAULT 0, end_x REAL, end_y REAL, end_z REAL, end_speed REAL,
                       ended_at INT,                                                       -- v2
                       active_ms INT, distance REAL,                                       -- v3
                       no_respawn_ms INT);                                                 -- v6
CREATE TABLE events   (run_id INT NOT NULL, seq INT NOT NULL, type TEXT NOT NULL,  -- cp|respawn|finish
                       cp INT, lap INT, race_ms INT, speed REAL, front_speed REAL,
                       x REAL, y REAL, z REAL, extra TEXT);
CREATE TABLE ranks    (run_id INT NOT NULL, map_uid TEXT NOT NULL, fetched_at INT NOT NULL,   -- v2
                       requested_score INT, score INT, zone_id TEXT, zone_name TEXT, position INT, length INT);
CREATE TABLE map_tags (map_uid TEXT NOT NULL, tag TEXT NOT NULL COLLATE NOCASE,                -- v4
                       PRIMARY KEY (map_uid, tag));
CREATE TABLE map_paths (map_uid TEXT PRIMARY KEY, run_id INT, finished INT NOT NULL, finish_ms INT,  -- v7
                        max_cp INT, distance REAL, step REAL, n INT, updated_at INT, points TEXT NOT NULL);
```

`map_paths.points`: segments separated by `|`, points by `;`, each point `x,y,z` in metres with one
decimal (`512.3,40.0,611.8;516.1,40.0,612.0|...`); `step` is the point spacing of that run (from
0.8.0 the track length / points per track; before, the final spacing of a 4 m step that doubled when full),
`n` the number of points. Segments of a single point are left out.

Migrations: v1 -> v2 adds `runs.ended_at`, `ranks` and removes zero-length `leave` runs; v2 -> v3 adds the
run and session columns above (NULL for older rows) and removes idle `leave` runs written by 0.1/0.2
(`leave`, no CP, no respawn, end speed below 5 km/h, no events); v3 -> v4 adds `maps.hidden` and
`map_tags`, and sets `duration_ms = 0` on non-finish runs with less than 20 m driven; v4 -> v5 deletes the phantom
`reset` rows 0.4.0 wrote after a finish (no CP, under 20 m, no events, previous run in the session a finish);
v5 -> v6 adds `runs.no_respawn_ms` and fills it for every finished run from its stored events (NULL when
a needed CP split is missing); v6 -> v7 adds `map_paths` (empty: older runs have no path, and their CP
events no position).

Timestamps (`*_at`, `first_seen`, `last_seen`) are unix seconds. Times are in ms, speeds in km/h,
distances in metres. Runs reset during the countdown have `duration_ms = 0`.

## Viewer

`viewer/viewer.html` is a single offline page: open it in Chrome (double-click, `file://` is fine), click
*Open stats.db* and pick the file above. Chrome remembers the file (*Reopen stats.db*); *Refresh* re-reads
it. The file is never written. It opens schema v1 to v7 files (for files before v6 the no-respawn time is
computed from the events with the same rule; files before v7 have no driven line). The map page has the
same *X axis* choice for the PB and leaderboard charts (kept until reload), tooltips with run # and
finish #, and the positions panel as a rotatable 3D view (pointer drag, *Top view*) of the driven line,
CP marks, start and ground grid under the reset and respawn dots. Hidden maps are listed only after
*Hidden maps* and a confirmation, and are left out of the overview totals and tag filters; reloading
forgets the reveal. Tags show on map rows and pages, with filter chips on the overview.

To change the viewer, edit `viewer/src/` and rebuild with `python viewer/build.py` (it inlines the CSS,
JS and the vendored sql.js from `viewer/vendor/`).

## Install for development

1. Install the dependencies from the Openplanet plugin manager: **MLHook** and **MLFeed: Race Data**
   (VehicleState and NadeoServices come with Openplanet).
2. Copy this folder to `C:\Users\<you>\OpenplanetNext\Plugins\stats-pp` (keep `info.toml` at the top
   of the folder).
3. In game, open the Openplanet overlay (F3), then use Developer > Load plugin (or reload it after
   changes) and pick Stats++. Check the Openplanet log for errors.
4. Turn on Settings > Stats++ > Debug > Debug logging to trace each detected event.
