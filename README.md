# Stats++ (0.9.0)

Openplanet plugin for Trackmania (2020), formerly "Trackmania Stats", then "Statmania". It records per-map
stats into SQLite and shows them in a small HUD. An offline web viewer for the database is in `viewer/`.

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
- **Maps**: name, author, medal times, CPs per lap, laps, first/last seen, game PB at the first visit.

Writes happen on map enter, at the end of each run (one transaction), at the disk save interval
(default 60 s), on map leave and on plugin unload. Nothing is written per frame. The plugin makes no
network requests.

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
| General | Enabled; Track online play; Hide HUD when the game UI is hidden; Lock HUD position; HUD: show session value next to total; HUD: show map name | on; on; on; off; off; off |
| Overlay (own tab) | One line per HUD row with **Always** / **F3 only** / **Hidden** buttons | time on map and driving time Always, the rest F3 only |
| Format | Timer decimals (0-3); Finish time decimals (0-3: PB, best no-respawn, first / last / average finish); Always show hours on HUD timers; Show HUD row labels; Show date of first finish; HUD background opacity; HUD font size; HUD label colour; HUD value colour; HUD outline (Off / Window / Each row) with colour, width and opacity | 0; 3; off; on; on; 0.85; 16; light grey; white; Off |
| Driving time | Idle speed; Idle delay (seconds) | 2; 5 |
| Storage | Disk save interval (seconds, 0 = off): timers are always saved when a run ends, when you leave the map and when the plugin unloads; the interval only adds saves in between. At 0 a crash loses at most the timer time since the last run ended; runs are never lost | 60 |
| Debug | Debug logging | off |

The outline width applies to the window outline; row lines are always 1 px (ImGui table borders).

## HUD rows

Time on map, Driving time, Race time, Runs, Finishes, Resets, Respawns, PB (min of game PB and best
recorded finish), Best no-respawn, First finish (with date), Last finish, Avg finish. Strings are rebuilt
only when a shown value or a format setting changes. *Plugins > Stats++* shows or hides the HUD.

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

`ranks`, `map_tags`, `map_paths` and `maps.hidden` were written by versions up to 0.8.0 (leaderboard
position, tags, driven line, hidden maps). From 0.9.0 the plugin no longer writes them; existing rows are
kept.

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
it. The file is never written. Leaderboard positions, driven lines, tags and hidden maps appear only for
data recorded up to 0.8.0.

To change the viewer, edit `viewer/src/` and rebuild with `python viewer/build.py` (it inlines the CSS,
JS and the vendored sql.js from `viewer/vendor/`).

## Install for development

1. Install the dependencies from the Openplanet plugin manager: **MLHook** and **MLFeed: Race Data**
   (VehicleState comes with Openplanet).
2. Copy this folder to `C:\Users\<you>\OpenplanetNext\Plugins\stats-pp` (keep `info.toml` at the top
   of the folder).
3. In game, open the Openplanet overlay (F3), then use Developer > Load plugin (or reload it after
   changes) and pick Stats++. Check the Openplanet log for errors.
4. Turn on Settings > Stats++ > Debug > Debug logging to trace each detected event.
