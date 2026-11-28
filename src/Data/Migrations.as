// Ordered schema migrations: entry i upgrades schema_version i -> i+1.
// Each entry is a list of statements separated by ';' (no ';' inside statements).
// To add v2, append one more entry.
array<string> MIGRATIONS = {
"""
CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE maps (uid TEXT PRIMARY KEY, name TEXT, author TEXT,
                   cps_per_lap INT, laps INT,
                   author_time INT, gold_time INT, silver_time INT, bronze_time INT,
                   first_seen INT, last_seen INT, game_pb_at_first_seen INT);
CREATE TABLE sessions (id INTEGER PRIMARY KEY, map_uid TEXT NOT NULL, mode TEXT,
                       started_at INT, ended_at INT,
                       wall_ms INT DEFAULT 0, active_ms INT DEFAULT 0,
                       plugin_version TEXT);
CREATE TABLE runs (id INTEGER PRIMARY KEY, session_id INT NOT NULL, map_uid TEXT NOT NULL,
                   started_at INT, end_reason TEXT,
                   duration_ms INT, finish_ms INT,
                   max_cp INT, respawns INT, is_pb INT DEFAULT 0,
                   end_x REAL, end_y REAL, end_z REAL, end_speed REAL);
CREATE TABLE events (run_id INT NOT NULL, seq INT NOT NULL,
                     type TEXT NOT NULL,
                     cp INT, lap INT, race_ms INT,
                     speed REAL, front_speed REAL,
                     x REAL, y REAL, z REAL,
                     extra TEXT);
CREATE INDEX sessions_map ON sessions(map_uid);
CREATE INDEX runs_map ON runs(map_uid, started_at);
CREATE INDEX events_run ON events(run_id, seq)
""",
// v2: runs.ended_at, phantom 'leave' runs from 0.1.0 removed, leaderboard positions
"""
ALTER TABLE runs ADD COLUMN ended_at INT;
UPDATE runs SET ended_at = started_at + duration_ms / 1000 WHERE ended_at IS NULL;
DELETE FROM events WHERE run_id IN (SELECT id FROM runs WHERE end_reason = 'leave' AND duration_ms = 0 AND max_cp = 0);
DELETE FROM runs WHERE end_reason = 'leave' AND duration_ms = 0 AND max_cp = 0;
CREATE TABLE ranks (run_id INT NOT NULL, map_uid TEXT NOT NULL, fetched_at INT NOT NULL,
                    requested_score INT, score INT,
                    zone_id TEXT, zone_name TEXT, position INT, length INT);
CREATE INDEX ranks_map ON ranks(map_uid, fetched_at);
CREATE INDEX ranks_run ON ranks(run_id)
""",
// v3: per-run driving time and distance, session mode details, idle 'leave' rows from 0.1/0.2 removed
"""
ALTER TABLE runs ADD COLUMN active_ms INT;
ALTER TABLE runs ADD COLUMN distance REAL;
ALTER TABLE sessions ADD COLUMN game_mode TEXT;
ALTER TABLE sessions ADD COLUMN server_name TEXT;
ALTER TABLE sessions ADD COLUMN server_login TEXT;
CREATE TEMP TABLE idle_runs AS SELECT r.id AS id FROM runs r WHERE r.end_reason = 'leave' AND r.max_cp = 0 AND r.respawns = 0 AND (r.end_speed IS NULL OR r.end_speed < 5) AND NOT EXISTS (SELECT 1 FROM events e WHERE e.run_id = r.id);
DELETE FROM ranks WHERE run_id IN (SELECT id FROM idle_runs);
DELETE FROM events WHERE run_id IN (SELECT id FROM idle_runs);
DELETE FROM runs WHERE id IN (SELECT id FROM idle_runs);
DROP TABLE idle_runs
""",
// v4: hidden maps, user tags (case-insensitive), idle resets carry no race time
"""
ALTER TABLE maps ADD COLUMN hidden INT NOT NULL DEFAULT 0;
CREATE TABLE map_tags (map_uid TEXT NOT NULL, tag TEXT NOT NULL COLLATE NOCASE, PRIMARY KEY (map_uid, tag));
CREATE INDEX map_tags_tag ON map_tags(tag);
UPDATE runs SET duration_ms = 0 WHERE end_reason <> 'finish' AND distance IS NOT NULL AND distance < 20
""",
// v5: cleanup only: phantom resets begun on the end-of-race screen after a finish (0.4.0, solo)
"""
CREATE TEMP TABLE phantom_runs AS SELECT r.id AS id FROM runs r WHERE r.end_reason = 'reset' AND r.max_cp = 0 AND r.distance IS NOT NULL AND r.distance < 20 AND NOT EXISTS (SELECT 1 FROM events e WHERE e.run_id = r.id) AND (SELECT p.end_reason FROM runs p WHERE p.session_id = r.session_id AND p.id < r.id ORDER BY p.id DESC LIMIT 1) = 'finish';
DELETE FROM ranks WHERE run_id IN (SELECT id FROM phantom_runs);
DELETE FROM events WHERE run_id IN (SELECT id FROM phantom_runs);
DELETE FROM runs WHERE id IN (SELECT id FROM phantom_runs);
DROP TABLE phantom_runs
""",
// v6: no-respawn time of finished runs, backfilled from the stored events (same rule as RunTracker::NoRespawnMs)
"""
ALTER TABLE runs ADD COLUMN no_respawn_ms INT;
CREATE TEMP TABLE nr_cp AS SELECT e.run_id AS run_id, e.cp AS cp, MAX(e.race_ms) AS r FROM events e JOIN runs u ON u.id = e.run_id WHERE u.end_reason = 'finish' AND e.type = 'respawn' AND e.cp IS NOT NULL AND e.cp >= 0 GROUP BY e.run_id, e.cp;
CREATE TEMP TABLE nr_lost AS SELECT n.run_id AS run_id, CASE WHEN n.cp = 0 THEN MAX(0, n.r) ELSE 1000 + MAX(0, n.r - (SELECT c.race_ms FROM events c WHERE c.run_id = n.run_id AND c.type = 'cp' AND c.cp = n.cp ORDER BY c.seq DESC LIMIT 1)) END AS lost FROM nr_cp n;
UPDATE runs SET no_respawn_ms = finish_ms - (SELECT CASE WHEN COUNT(*) = COUNT(l.lost) THEN COALESCE(SUM(l.lost), 0) END FROM nr_lost l WHERE l.run_id = runs.id) WHERE end_reason = 'finish' AND finish_ms IS NOT NULL;
DROP TABLE nr_cp;
DROP TABLE nr_lost
""",
// v7: driven line of the best run so far, one row per map (points: "x,y,z" joined by ';', segments by '|')
"""
CREATE TABLE map_paths (map_uid TEXT PRIMARY KEY, run_id INT, finished INT NOT NULL, finish_ms INT,
                        max_cp INT, distance REAL, step REAL, n INT, updated_at INT, points TEXT NOT NULL)
"""
};
