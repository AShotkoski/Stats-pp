// Gives all the options for the plugin.

enum e_StatVis {
    Always,
    OpenplanetOverlayOnly,
    Hidden
}

enum OutlineMode {
    Off,
    Window,
    EachRow
}

// ------------------  GENERAL ---------------------------

[Setting category="General" name="Enabled"]
bool S_Enabled = true;

[Setting category="General" name="Track online play" description="Record maps played online"]
bool S_TrackOnline = true;

[Setting category="General" name="Hide HUD when the game UI is hidden"]
bool S_HideWithGameUI = true;

[Setting category="General" name="Lock HUD position"]
bool S_LockWindow = false;

[Setting category="General" name="HUD: show session value next to total"]
bool S_ShowSession = false;

[Setting category="General" name="HUD: show map name"]
bool S_ShowMapName = false;

// ------------------  HIDDEN  ---------------------------

[Setting hidden]
bool S_WindowVisible = true;

[Setting hidden]
e_StatVis S_VisWall = e_StatVis::Always;

[Setting hidden]
e_StatVis S_VisActive = e_StatVis::Always;

[Setting hidden]
e_StatVis S_VisRace = e_StatVis::OpenplanetOverlayOnly;

[Setting hidden]
e_StatVis S_VisRuns = e_StatVis::OpenplanetOverlayOnly;

[Setting hidden]
e_StatVis S_VisFinishes = e_StatVis::OpenplanetOverlayOnly;

[Setting hidden]
e_StatVis S_VisResets = e_StatVis::OpenplanetOverlayOnly;

[Setting hidden]
e_StatVis S_VisRespawns = e_StatVis::OpenplanetOverlayOnly;

[Setting hidden]
e_StatVis S_VisPb = e_StatVis::OpenplanetOverlayOnly;

[Setting hidden]
e_StatVis S_VisNoResp = e_StatVis::OpenplanetOverlayOnly;

[Setting hidden]
e_StatVis S_VisFirstFinish = e_StatVis::OpenplanetOverlayOnly;

[Setting hidden]
e_StatVis S_VisLastFinish = e_StatVis::OpenplanetOverlayOnly;

[Setting hidden]
e_StatVis S_VisAvgFinish = e_StatVis::OpenplanetOverlayOnly;

// ------------------  FORMAT TAB ---------------------------

[Setting category="Format" name="Timer decimals" min=0 max=3 description="Number of decimals for the hud timers"]
int S_TimerDecimals = 2;

[Setting category="Format" name="Finish time decimals" min=0 max=3 description="Decimals for the HUD finish times"]
int S_FinishDecimals = 3;

[Setting category="Format" name="Always show hours on HUD timers"]
bool S_TimerHours = false;

[Setting category="Format" name="Show HUD labels"]
bool S_ShowLabels = true;

[Setting category="Format" name="Show date of first recorded finish"]
bool S_FirstFinishDate = true;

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

[Setting category="Driving time" name="Idle speed" min=0 max=50 description="Driving time pauses when the car's speed stays below this value for longer than the idle delay (same rule as Grinding Stats)."]
float S_IdleSpeed = 2.0f;

[Setting category="Driving time" name="Idle delay (seconds)" min=0 max=60]
uint S_IdleDelay = 5;

[Setting category="Storage" name="Disk save interval (seconds, 0 = off)" min=0 max=600 description="Time on map and driving time are always saved when a run ends, when you leave the map and when the plugin unloads; runs themselves are never lost. This interval only adds saves in between. At 0, a game crash loses at most the timer time since the last run ended."]
uint S_DiskSaveSec = 300;

[Setting category="Debug" name="Debug logging" description="Trace every detected run event with the raw MLFeed values."]
bool S_Debug = false;
