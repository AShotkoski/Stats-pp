enum StatVisibility {
    Always,
    OpenplanetOverlayOnly,
    Hidden
}

enum RankFetchMode {
    Off,
    PBsOnly,
    EveryFinish
}

// Order in which the leaderboard API returns zones.
enum RankZone {
    World,
    Continent,
    Country,
    Region
}

enum OutlineMode {
    Off,
    Window,
    EachRow
}

[Setting category="General" name="Enabled"]
bool S_Enabled = true;

[Setting category="General" name="Track online play" description="Also record maps played on servers."]
bool S_TrackOnline = true;

[Setting category="General" name="Hide new maps automatically" description="Maps seen for the first time start hidden in the stats window and the viewer. Tracking and the HUD are not affected."]
bool S_HideNewMaps = false;

[Setting category="General" name="Hide HUD when the game UI is hidden"]
bool S_HideWithGameUI = true;

[Setting category="General" name="Lock HUD position"]
bool S_LockWindow = false;

[Setting category="General" name="HUD: show session value next to total"]
bool S_ShowSession = false;

[Setting category="General" name="HUD: show map name"]
bool S_ShowMapName = false;

[Setting hidden]
bool S_WindowVisible = true;

[Setting hidden]
bool S_StatsWindowOpen = false;

[Setting hidden]
StatVisibility S_VisWall = StatVisibility::Always;

[Setting hidden]
StatVisibility S_VisActive = StatVisibility::Always;

[Setting hidden]
StatVisibility S_VisRace = StatVisibility::OpenplanetOverlayOnly;

[Setting hidden]
StatVisibility S_VisRuns = StatVisibility::OpenplanetOverlayOnly;

[Setting hidden]
StatVisibility S_VisFinishes = StatVisibility::OpenplanetOverlayOnly;

[Setting hidden]
StatVisibility S_VisResets = StatVisibility::OpenplanetOverlayOnly;

[Setting hidden]
StatVisibility S_VisRespawns = StatVisibility::OpenplanetOverlayOnly;

[Setting hidden]
StatVisibility S_VisPb = StatVisibility::OpenplanetOverlayOnly;

[Setting hidden]
StatVisibility S_VisNoResp = StatVisibility::OpenplanetOverlayOnly;

[Setting hidden]
StatVisibility S_VisFirstFinish = StatVisibility::OpenplanetOverlayOnly;

[Setting hidden]
StatVisibility S_VisLastFinish = StatVisibility::OpenplanetOverlayOnly;

[Setting hidden]
StatVisibility S_VisAvgFinish = StatVisibility::OpenplanetOverlayOnly;

[Setting hidden]
StatVisibility S_VisWorldRank = StatVisibility::OpenplanetOverlayOnly;

[Setting category="Format" name="Timer decimals" min=0 max=3 description="Decimals for the HUD timers: time on map, driving time and race time."]
int S_TimerDecimals = 0;

[Setting category="Format" name="Finish time decimals" min=0 max=3 description="Decimals for the HUD finish times: PB, first / last / average finish and the rank row's time."]
int S_FinishDecimals = 3;

[Setting category="Format" name="Always show hours on HUD timers"]
bool S_TimerHours = false;

[Setting category="Format" name="Show HUD row labels"]
bool S_ShowLabels = true;

[Setting category="Format" name="Show date of first finish"]
bool S_FirstFinishDate = true;

[Setting category="Format" name="Rank row zone"]
RankZone S_RankZone = RankZone::World;

[Setting category="Format" name="HUD background opacity" min=0 max=1]
float S_BgOpacity = 0.85f;

[Setting category="Format" name="HUD font size" min=8 max=40]
float S_FontSize = 16.0f;

[Setting color category="Format" name="HUD label colour"]
vec4 S_LabelColor = vec4(0.75f, 0.77f, 0.80f, 1.0f);

[Setting color category="Format" name="HUD value colour"]
vec4 S_ValueColor = vec4(1.0f, 1.0f, 1.0f, 1.0f);

[Setting category="Format" name="HUD outline" description="Off, a border around the HUD window, or lines around each row (rows are always 1 px)."]
OutlineMode S_OutlineMode = OutlineMode::Off;

[Setting color category="Format" name="HUD outline colour"]
vec4 S_OutlineColor = vec4(1.0f, 1.0f, 1.0f, 1.0f);

[Setting category="Format" name="HUD outline width (px)" min=1 max=8]
float S_OutlineWidth = 1.0f;

[Setting category="Format" name="HUD outline opacity" min=0 max=1]
float S_OutlineOpacity = 0.5f;

[Setting category="Leaderboard" name="Fetch leaderboard position" description="After a finish, look up your leaderboard position (World and your zones). This is one background web request to Nadeo per finish (Every finish) or per PB (PBs only)."]
RankFetchMode S_RankFetch = RankFetchMode::EveryFinish;

[Setting category="Driving time" name="Idle speed" min=0 max=50 description="Driving time pauses when the car's speed stays below this value for longer than the idle delay (same rule as Grinding Stats)."]
float S_IdleSpeed = 2.0f;

[Setting category="Driving time" name="Idle delay (seconds)" min=0 max=60]
uint S_IdleDelay = 5;

[Setting category="Driven line" name="Record driven line" description="Record the car's path during each run and keep the path of the fastest finish per map for the positions graph. Nothing is recorded on a map until it has a finish (its track length). Off: no path work while driving; stored lines are still shown."]
bool S_RecordPath = true;

[Setting category="Driven line" name="Points per track" min=50 max=2000 description="Points over the track length (the shortest recorded finish of the map). Applies from the next run."]
int S_PathPoints = 500;

[Setting category="Driven line" name="Extra points" min=0 max=2000 description="Headroom for runs longer than the shortest finish (respawns, detours). A run that needs more points is not kept. Applies from the next run."]
int S_PathExtra = 150;

[Setting category="Driven line" name="Track length from no-respawn finishes only" description="Take the track length only from finishes without respawns. Nothing is recorded on a map until it has one."]
bool S_PathCleanLength = false;

[Setting category="Storage" name="Disk save interval (seconds, 0 = off)" min=0 max=600 description="Time on map and driving time are always saved when a run ends, when you leave the map and when the plugin unloads; runs themselves are never lost. This interval only adds saves in between. At 0, a game crash loses at most the timer time since the last run ended."]
uint S_DiskSaveSec = 60;

[Setting category="Debug" name="Debug logging" description="Trace every detected run event with the raw MLFeed values."]
bool S_Debug = false;

[Setting category="Debug" name="Performance monitor" description="Measure the plugin's own per-frame cost and database work; the numbers are shown in the stats window, Options tab."]
bool S_PerfMonitor = false;

// ---- stats window options (Options tab) ----
[Setting hidden]
bool S_ColAuthor = true;
[Setting hidden]
bool S_ColMedal = true;
[Setting hidden]
bool S_ColWall = true;
[Setting hidden]
bool S_ColActive = true;
[Setting hidden]
bool S_ColRace = false;
[Setting hidden]
bool S_ColRuns = true;
[Setting hidden]
bool S_ColFinishes = true;
[Setting hidden]
bool S_ColResets = false;
[Setting hidden]
bool S_ColRespawns = false;
[Setting hidden]
bool S_ColBest = true;
[Setting hidden]
bool S_ColNoResp = false;
[Setting hidden]
bool S_ColAvg = false;
[Setting hidden]
bool S_ColRate = false;
[Setting hidden]
bool S_ColRank = false;
[Setting hidden]
bool S_ColFirst = false;
[Setting hidden]
bool S_ColLast = true;
[Setting hidden]
bool S_ColTags = false;
[Setting hidden]
int S_SortCol = 15;        // column id (see StatsWindow COL_*), -1 = none
[Setting hidden]
bool S_SortAsc = false;
[Setting hidden]
bool S_ShowTotals = true;
[Setting hidden]
bool S_DateWithTime = true;
[Setting hidden]
bool S_PlotNoResp = false;  // Graphs tab: no-respawn times on the PB plot
[Setting hidden]
int S_PlotXMode = 0;        // Graphs tab: x axis of the PB and rank plots (XMODE_*)
