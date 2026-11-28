// The stats window: drawn only from RenderInterface (Openplanet overlay shown) and only while open.
// Data is loaded by StatsData coroutines; this file only draws cached strings and arrays.
// Hidden maps never appear unless revealed through the confirmation, and the reveal ends when the
// Hidden tab is left, the window is closed or the overlay is closed.
namespace StatsWindow {
    array<string> COL_HEADERS = {"Map", "Author", "Medal", "Time on map", "Driving time", "Race time", "Runs",
                                 "Finishes", "Resets", "Respawns", "Best", "Avg finish", "Finish rate",
                                 "World rank", "First played", "Last played", "Tags", "Best no-respawn"};
    array<string> RUN_HEADERS = {"Date", "End", "Duration", "Finish", "No-respawn", "Max CP", "Respawns", "PB", "World", "Driving", "Distance"};
    array<string> EVENT_HEADERS = {"Type", "CP", "Lap", "Race time", "Speed", "Front speed", "Position"};
    array<string> CP_HEADERS = {"CP", "Passed", "Best split", "Average split", "Average speed", "Best speed", "Resets", "Respawns"};
    array<string> SESSION_HEADERS = {"Date", "Mode", "Game mode", "Server", "Time on map", "Driving", "Runs", "Finishes"};
    const string TITLE = "\\$3af" + Icons::BarChart + "\\$z Stats++###statspp_stats";
    const string REVEAL_POPUP = "Show hidden maps?###statspp_reveal";

    const int TAB_MAPS = 0;
    const int TAB_HIDDEN = 1;
    const int TAB_OPTIONS = 2;

    bool wasOpen = false;
    bool autoFollow = true;     // view tracks the game (loaded map, or the list in the menu)
    bool showingLoaded = false; // the shown map is the loaded one (updated on navigation / map change)
    string shownUid;            // "" = the list view (tabs)
    MapsData@ maps;             // shown maps
    MapsData@ hiddenMaps;       // hidden maps, only while revealed
    MapData@ map;
    bool dirty = false;
    bool mapChanged = false;
    uint64 nextReload = 0;
    uint64 lastFrame = 0;

    // tabs and the reveal
    int curTab = TAB_MAPS;
    int forceTab = -1;          // select this tab on the next frame
    int returnTab = TAB_MAPS;   // tab to go back to from a map page
    bool revealed = false;
    bool askReveal = false;
    string revealTarget;        // map to open after the confirmation ("" = Hidden tab)

    // map list filtering / sorting
    string filter;
    array<string> selTags;      // lower-case tags that must all be present
    array<uint> order;          // visible rows of the shown list (filtered, sorted)
    array<uint> hiddenOrder;
    array<int> visCols;         // column ids shown, COL_NAME first

    // editing
    string newTag;

    // graphs: x axis names (XMODE_*) and the positions view in degrees, kept across reloads of one map
    array<string> XMODE_NAMES = {"Date", "Run #", "Finish #"};
    const float DRAG_DEG_PER_PX = 0.5f;
    string posViewUid;
    float posYaw = 0;
    float posPitch = 90;
    bool posDrag = false;
    float posYaw0 = 0;
    float posPitch0 = 90;
    bool posHovered = false;    // previous frame
    float posPlotW = 0;         // plot area in pixels, previous frame
    float posPlotH = 0;

    // accent for toggle buttons that are on
    vec4 NORESP_COLOR = vec4(0.95f, 0.55f, 0.20f, 1.0f);   // PB plot: no-respawn markers
    vec4 PATH_COLOR = vec4(0.62f, 0.66f, 0.72f, 0.55f);    // positions plot: driven line
    vec4 CP_COLOR = vec4(0.90f, 0.75f, 0.25f, 1.0f);       // positions plot: CP markers
    vec4 START_COLOR = vec4(0.25f, 0.75f, 0.52f, 1.0f);    // positions plot: start
    vec4 RESET_COLOR = vec4(0.200f, 0.549f, 0.929f, 1.0f); // positions plot: resets (viewer --series-1 #338ced)
    vec4 RESPAWN_COLOR = vec4(0.906f, 0.400f, 0.141f, 1.0f); // positions plot: respawns (viewer --series-2 #e76624)
    vec4 GRID_COLOR = vec4(0.55f, 0.60f, 0.66f, 0.22f);     // positions plot: ground grid
    vec4 ON = vec4(0.16f, 0.45f, 0.82f, 1.0f);
    vec4 ON_HOVER = vec4(0.22f, 0.53f, 0.90f, 1.0f);

    // ---- notifications (cheap; may come from the tracker) ----
    void OnMapChanged() { mapChanged = true; }

    void OnDataWritten(const string &in uid) {
        if (!S_StatsWindowOpen) return;
        if (shownUid.Length == 0 || uid == shownUid) dirty = true;
    }

    // hide state of a map changed (stats window or Plugins menu)
    void OnHiddenChanged(const string &in uid, bool hidden) {
        if (g_map.active && g_map.meta.uid == uid) g_map.meta.hidden = hidden;
        if (!S_StatsWindowOpen) return;
        if (hidden && !revealed && shownUid == uid) {
            GoToList(TAB_MAPS);
            return;
        }
        ReloadAll();
    }

    void OnMapsLoaded(MapsData@ d) {
        if (d.hidden) {
            if (!revealed) return;
            @hiddenMaps = d;
        } else {
            @maps = d;
            // drop filter tags that no longer exist
            for (int i = int(selTags.Length) - 1; i >= 0; i--) {
                if (d.tagKeys.Find(selTags[uint(i)]) < 0) selTags.RemoveAt(uint(i));
            }
        }
        RebuildOrder();
    }

    void OnMapLoaded(MapData@ d) {
        if (d.uid != shownUid) return;
        if (d.hidden && !revealed) {
            GoToList(TAB_MAPS);
            return;
        }
        // another map: back to the top view (the load projected it so)
        if (d.uid != posViewUid) {
            posViewUid = d.uid;
            posYaw = 0;
            posPitch = 90;
            posDrag = false;
        }
        // keep the selected run across reloads
        if (map !is null && map.uid == d.uid && map.selRun >= 0 && uint(map.selRun) < map.runIds.Length) {
            int idx = d.runIds.Find(map.runIds[uint(map.selRun)]);
            if (idx >= 0) {
                d.selRun = idx;
                d.events = map.events;
            }
        }
        @map = d;
    }

    void OnEventsLoaded(int64 runId, array<TextRow@>@ rows) {
        if (map is null || map.selRun < 0 || uint(map.selRun) >= map.runIds.Length) return;
        if (map.runIds[uint(map.selRun)] != runId) return;
        map.events = rows;
    }

    // ---- navigation ----
    void GoToList(int tab) {
        shownUid = "";
        showingLoaded = false;
        forceTab = tab;
        StatsData::LoadMaps(false);
        if (tab == TAB_HIDDEN && revealed) StatsData::LoadMaps(true);
    }

    void ShowMaps() { GoToList(TAB_MAPS); }

    void ShowMap(const string &in uid) {
        if (map !is null && map.uid != uid) @map = null;
        shownUid = uid;
        showingLoaded = g_map.active && uid == g_map.meta.uid;
        StatsData::LoadMap(uid);
    }

    // Show what the game has loaded: the map, or the list in the main menu. Hidden maps are never
    // followed, and following always ends a reveal.
    void Follow() {
        if (revealed) EndReveal();
        if (g_map.active && !g_map.meta.hidden) ShowMap(g_map.meta.uid);
        else ShowMaps();
    }

    void Reload() {
        if (shownUid.Length == 0) {
            StatsData::LoadMaps(false);
            if (revealed) StatsData::LoadMaps(true);
        } else {
            StatsData::LoadMap(shownUid);
        }
    }

    // after an edit: refresh everything that is loaded
    void ReloadAll() {
        StatsData::LoadMaps(false);
        if (revealed) StatsData::LoadMaps(true);
        if (shownUid.Length > 0) StatsData::LoadMap(shownUid);
    }

    void EndReveal() {
        bool wasRevealed = revealed;
        revealed = false;
        askReveal = false;
        revealTarget = "";
        @hiddenMaps = null;
        hiddenOrder.Resize(0);
        if (!wasRevealed) return;
        if (map !is null && map.hidden && shownUid == map.uid) {
            @map = null;
            GoToList(TAB_MAPS);
        } else if (shownUid.Length == 0 && curTab == TAB_HIDDEN) {
            forceTab = TAB_MAPS;
        }
    }

    void OnOpen() {
        autoFollow = true;
        RebuildColumns();
        Follow();
    }

    // called every frame the overlay is shown while the window is closed: cheap
    void OnClosed() {
        if (!wasOpen) return;
        wasOpen = false;
        EndReveal();
    }

    // ---- edits (one small statement each, on the click) ----
    void SetHidden(const string &in uid, bool hidden) {
        if (!Db::SetHidden(uid, hidden)) return;
        OnHiddenChanged(uid, hidden);
    }

    void ToggleTag(const string &in uid, const string &in tag, bool has) {
        bool ok = has ? Db::RemoveTag(uid, tag) : Db::AddTag(uid, tag);
        if (ok) ReloadAll();
    }

    void AddNewTag(const string &in uid) {
        string tag = newTag.Trim();
        if (tag.Length < 1 || tag.Length > 32) return;
        newTag = "";
        if (Db::AddTag(uid, tag)) ReloadAll();
    }

    // ---- map list columns, filtering, sorting (only on change) ----
    void RebuildColumns() {
        visCols.Resize(0);
        visCols.InsertLast(COL_NAME);
        if (S_ColAuthor) visCols.InsertLast(COL_AUTHOR);
        if (S_ColMedal) visCols.InsertLast(COL_MEDAL);
        if (S_ColWall) visCols.InsertLast(COL_WALL);
        if (S_ColActive) visCols.InsertLast(COL_ACTIVE);
        if (S_ColRace) visCols.InsertLast(COL_RACE);
        if (S_ColRuns) visCols.InsertLast(COL_RUNS);
        if (S_ColFinishes) visCols.InsertLast(COL_FIN);
        if (S_ColResets) visCols.InsertLast(COL_RESETS);
        if (S_ColRespawns) visCols.InsertLast(COL_RESPAWNS);
        if (S_ColBest) visCols.InsertLast(COL_BEST);
        if (S_ColNoResp) visCols.InsertLast(COL_NORESP);
        if (S_ColAvg) visCols.InsertLast(COL_AVG);
        if (S_ColRate) visCols.InsertLast(COL_RATE);
        if (S_ColRank) visCols.InsertLast(COL_RANK);
        if (S_ColFirst) visCols.InsertLast(COL_FIRST);
        if (S_ColLast) visCols.InsertLast(COL_LAST);
        if (S_ColTags) visCols.InsertLast(COL_TAGS);
    }

    int CmpS(const string &in a, const string &in b) { return a < b ? -1 : (a > b ? 1 : 0); }
    int CmpI(int64 a, int64 b) { return a < b ? -1 : (a > b ? 1 : 0); }

    int Cmp(MapListRow@ a, MapListRow@ b) {
        int col = S_SortCol;
        if (col == COL_NAME) return CmpS(a.nameKey, b.nameKey);
        if (col == COL_AUTHOR) return CmpS(a.authorKey, b.authorKey);
        if (col == COL_TAGS) return CmpS(a.tagsKey, b.tagsKey);
        if (col < 0 || col >= NB_COLS) return 0;
        return CmpI(a.keys[uint(col)], b.keys[uint(col)]);
    }

    void SortRows(MapsData@ d, array<uint>@ ord) {
        if (S_SortCol < 0) return;  // SQL order: last played, newest first
        // shell sort; runs only when the sort, filter or data change
        for (uint gap = ord.Length / 2; gap > 0; gap /= 2) {
            for (uint i = gap; i < ord.Length; i++) {
                uint tmp = ord[i];
                uint j = i;
                while (j >= gap) {
                    int c = Cmp(d.rows[tmp], d.rows[ord[j - gap]]);
                    if (S_SortAsc ? c >= 0 : c <= 0) break;
                    ord[j] = ord[j - gap];
                    j -= gap;
                }
                ord[j] = tmp;
            }
        }
    }

    void Filter(MapsData@ d, array<uint>@ ord, bool useTags) {
        ord.Resize(0);
        if (d is null) return;
        string f = filter.ToLower();
        for (uint i = 0; i < d.rows.Length; i++) {
            MapListRow@ r = d.rows[i];
            if (f.Length > 0 && !r.nameKey.Contains(f) && !r.authorKey.Contains(f) && !r.tagsKey.Contains(f)) continue;
            bool all = true;
            if (useTags) {
                for (uint t = 0; t < selTags.Length; t++) {
                    if (!r.HasTag(selTags[t])) { all = false; break; }
                }
            }
            if (all) ord.InsertLast(i);
        }
        SortRows(d, ord);
    }

    void RebuildOrder() {
        Filter(maps, order, true);
        Filter(hiddenMaps, hiddenOrder, false);
    }

    // ---- drawing ----
    void Render() {
        uint64 frame = Time::FrameCount;
        if (wasOpen && lastFrame > 0 && frame > lastFrame + 1) EndReveal();  // the overlay was closed
        lastFrame = frame;
        if (!wasOpen) {
            wasOpen = true;
            mapChanged = false;
            OnOpen();
        }
        if (mapChanged) {
            mapChanged = false;
            if (autoFollow) Follow();
            else showingLoaded = g_map.active && shownUid.Length > 0 && shownUid == g_map.meta.uid;
        }
        uint64 now = Time::Now;
        if (dirty && now >= nextReload) {
            dirty = false;
            nextReload = now + 2000;
            Reload();
        }

        UI::SetNextWindowSize(900, 620, UI::Cond::FirstUseEver);
        if (UI::Begin(TITLE, S_StatsWindowOpen)) {
            if (shownUid.Length == 0) DrawLists();
            else DrawMap();
            DrawRevealPopup();
        }
        UI::End();
    }

    int TableFlags() {
        return UI::TableFlags::RowBg | UI::TableFlags::ScrollY | UI::TableFlags::BordersInnerV
             | UI::TableFlags::SizingFixedFit;
    }

    void SetupColumns(array<string>@ headers) {
        UI::TableSetupScrollFreeze(0, 1);
        for (uint i = 0; i < headers.Length; i++) UI::TableSetupColumn(headers[i]);
        UI::TableHeadersRow();
    }

    void DrawTextTable(const string &in id, array<string>@ headers, array<TextRow@>@ rows, float height) {
        if (UI::BeginTable(id, int(headers.Length), TableFlags(), vec2(0, height))) {
            SetupColumns(headers);
            UI::ListClipper clip(int(rows.Length));
            while (clip.Step()) {
                for (int i = clip.DisplayStart; i < clip.DisplayEnd; i++) {
                    TextRow@ r = rows[uint(i)];
                    UI::TableNextRow();
                    for (uint k = 0; k < r.c.Length; k++) {
                        UI::TableNextColumn();
                        UI::Text(r.c[k]);
                    }
                }
            }
            UI::EndTable();
        }
    }

    bool Toggle(const string &in label, bool on) {
        if (on) {
            UI::PushStyleColor(UI::Col::Button, ON);
            UI::PushStyleColor(UI::Col::ButtonHovered, ON_HOVER);
            UI::PushStyleColor(UI::Col::ButtonActive, ON_HOVER);
        }
        bool clicked = UI::Button(label);
        if (on) UI::PopStyleColor(3);
        return clicked;
    }

    // "Current map": only when a map is loaded and another view is shown. A hidden map asks first.
    void DrawCurrentMapButton() {
        if (!g_map.active || showingLoaded) return;
        UI::SameLine();
        if (UI::Button("Current map")) {
            if (g_map.meta.hidden && !revealed) {
                revealTarget = g_map.meta.uid;
                askReveal = true;
            } else {
                autoFollow = !g_map.meta.hidden;
                ShowMap(g_map.meta.uid);
            }
        }
    }

    void DrawRevealPopup() {
        if (askReveal) {
            askReveal = false;
            UI::OpenPopup(REVEAL_POPUP);
        }
        if (UI::BeginPopupModal(REVEAL_POPUP, UI::WindowFlags::AlwaysAutoResize)) {
            if (UI::Button("Show")) {
                revealed = true;
                StatsData::LoadMaps(true);
                if (revealTarget.Length > 0) {
                    autoFollow = false;
                    returnTab = TAB_HIDDEN;
                    ShowMap(revealTarget);
                }
                revealTarget = "";
                UI::CloseCurrentPopup();
            }
            UI::SameLine();
            if (UI::Button("Cancel")) {
                revealTarget = "";
                if (shownUid.Length == 0) forceTab = TAB_MAPS;
                UI::CloseCurrentPopup();
            }
            UI::EndPopup();
        }
    }

    int TabFlags(int tab) {
        return forceTab == tab ? int(UI::TabItemFlags::SetSelected) : int(UI::TabItemFlags::None);
    }

    void DrawLists() {
        if (UI::Button("Refresh")) Reload();
        DrawCurrentMapButton();

        int cur = -1;
        UI::BeginTabBar("statspp_tabs");
        if (UI::BeginTabItem("Maps", TabFlags(TAB_MAPS))) {
            cur = TAB_MAPS;
            DrawMapsTab(maps, order, false);
            UI::EndTabItem();
        }
        if (UI::BeginTabItem("Hidden", TabFlags(TAB_HIDDEN))) {
            cur = TAB_HIDDEN;
            if (revealed) {
                DrawMapsTab(hiddenMaps, hiddenOrder, true);
            } else {
                if (curTab != TAB_HIDDEN) {
                    revealTarget = "";
                    askReveal = true;   // the tab was just selected: ask
                }
                if (UI::Button("Show hidden maps")) {
                    revealTarget = "";
                    askReveal = true;
                }
            }
            UI::EndTabItem();
        }
        if (UI::BeginTabItem("Options", TabFlags(TAB_OPTIONS))) {
            cur = TAB_OPTIONS;
            DrawOptions();
            UI::EndTabItem();
        }
        UI::EndTabBar();
        forceTab = -1;
        if (cur >= 0 && cur != curTab) {
            if (curTab == TAB_HIDDEN) EndReveal();
            curTab = cur;
        }
    }

    void DrawTotals(MapsData@ d) {
        if (!S_ShowTotals || d.totValues.Length != d.totLabels.Length) return;
        if (UI::BeginTable("statspp_totals", int(d.totLabels.Length), UI::TableFlags::BordersInnerV | UI::TableFlags::SizingFixedFit)) {
            for (uint i = 0; i < d.totLabels.Length; i++) UI::TableSetupColumn(d.totLabels[i]);
            UI::TableHeadersRow();
            UI::TableNextRow();
            for (uint i = 0; i < d.totValues.Length; i++) {
                UI::TableNextColumn();
                UI::Text(d.totValues[i]);
            }
            UI::EndTable();
        }
    }

    void DrawMapsTab(MapsData@ d, array<uint>@ ord, bool hiddenTab) {
        if (d is null) return;
        DrawTotals(d);

        bool changed = false;
        UI::SetNextItemWidth(250);
        string f = UI::InputText("Filter", filter, changed);
        if (changed) {
            filter = f;
            RebuildOrder();
        }
        if (!hiddenTab) {
            for (uint t = 0; t < d.tagNames.Length; t++) {
                if (t > 0) UI::SameLine();
                int si = selTags.Find(d.tagKeys[t]);
                if (Toggle(d.tagBtnIds[t], si >= 0)) {
                    if (si >= 0) selTags.RemoveAt(uint(si));
                    else selTags.InsertLast(d.tagKeys[t]);
                    RebuildOrder();
                }
            }
        }

        int flags = TableFlags() | UI::TableFlags::Sortable;
        if (UI::BeginTable(hiddenTab ? "statspp_hidden" : "statspp_maps", int(visCols.Length), flags, vec2(0, UI::GetContentRegionAvail().y))) {
            UI::TableSetupScrollFreeze(1, 1);
            for (uint k = 0; k < visCols.Length; k++) {
                int c = visCols[k];
                int cf = UI::TableColumnFlags::None;
                if (c == S_SortCol) {
                    cf |= UI::TableColumnFlags::DefaultSort;
                    if (S_SortAsc) cf |= UI::TableColumnFlags::PreferSortAscending;
                    else cf |= UI::TableColumnFlags::PreferSortDescending;
                }
                UI::TableSetupColumn(COL_HEADERS[uint(c)], cf, 0.0f, uint(c));
            }
            UI::TableHeadersRow();
            UI::TableSortSpecs@ specs = UI::TableGetSortSpecs();
            if (specs !is null && specs.Dirty) {
                auto ss = specs.Specs;
                if (ss.Length > 0) {
                    S_SortCol = int(ss[0].ColumnUserID);
                    S_SortAsc = ss[0].SortDirection == UI::SortDirection::Ascending;
                    RebuildOrder();
                }
                specs.Dirty = false;
            }
            UI::ListClipper clip(int(ord.Length));
            while (clip.Step()) {
                for (int i = clip.DisplayStart; i < clip.DisplayEnd; i++) {
                    MapListRow@ r = d.rows[ord[uint(i)]];
                    UI::TableNextRow();
                    UI::TableNextColumn();
                    if (UI::Selectable(r.selId, false, UI::SelectableFlags::SpanAllColumns)) {
                        returnTab = hiddenTab ? TAB_HIDDEN : TAB_MAPS;
                        ShowMap(r.uid);
                        autoFollow = showingLoaded && !r.hidden;  // the loaded map's row resumes following
                    }
                    if (UI::BeginPopupContextItem(r.ctxId)) {
                        DrawRowMenu(r, d);
                        UI::EndPopup();
                    }
                    UI::SameLine();
                    UI::Text(r.cells[COL_NAME]);
                    for (uint k = 1; k < visCols.Length; k++) {
                        UI::TableNextColumn();
                        UI::Text(r.cells[uint(visCols[k])]);
                    }
                }
            }
            UI::EndTable();
        }
    }

    // right-click menu of a map row: hide / unhide and tags
    void DrawRowMenu(MapListRow@ r, MapsData@ d) {
        if (UI::MenuItem(r.hidden ? "Unhide" : "Hide")) SetHidden(r.uid, !r.hidden);
        if (d.tagNames.Length > 0) UI::Separator();
        for (uint t = 0; t < d.tagNames.Length; t++) {
            bool has = r.HasTag(d.tagKeys[t]);
            if (UI::MenuItem(d.tagMenuIds[t], "", has)) ToggleTag(r.uid, d.tagNames[t], has);
        }
        UI::Separator();
        DrawTagInput(r.uid);
    }

    void DrawTagInput(const string &in uid) {
        bool changed = false;
        UI::SetNextItemWidth(160);
        string t = UI::InputText("##statspp_newtag", newTag, changed);
        if (changed) newTag = t;
        UI::SameLine();
        if (UI::Button("Add tag")) AddNewTag(uid);
    }

    // fingerprint of the column options, to rebuild the column list only when one changes
    uint ColMask() {
        uint m = 0;
        if (S_ColAuthor) m |= 1;
        if (S_ColMedal) m |= 2;
        if (S_ColWall) m |= 4;
        if (S_ColActive) m |= 8;
        if (S_ColRace) m |= 16;
        if (S_ColRuns) m |= 32;
        if (S_ColFinishes) m |= 64;
        if (S_ColResets) m |= 128;
        if (S_ColRespawns) m |= 256;
        if (S_ColBest) m |= 512;
        if (S_ColAvg) m |= 1024;
        if (S_ColRate) m |= 2048;
        if (S_ColRank) m |= 4096;
        if (S_ColFirst) m |= 8192;
        if (S_ColLast) m |= 16384;
        if (S_ColTags) m |= 32768;
        if (S_ColNoResp) m |= 65536;
        return m;
    }

    void DrawOptions() {
        UI::SeparatorText("Columns");
        uint before = ColMask();
        S_ColAuthor = UI::Checkbox("Author", S_ColAuthor);
        S_ColMedal = UI::Checkbox("Medal", S_ColMedal);
        S_ColWall = UI::Checkbox("Time on map", S_ColWall);
        S_ColActive = UI::Checkbox("Driving time", S_ColActive);
        S_ColRace = UI::Checkbox("Race time", S_ColRace);
        S_ColRuns = UI::Checkbox("Runs", S_ColRuns);
        S_ColFinishes = UI::Checkbox("Finishes", S_ColFinishes);
        S_ColResets = UI::Checkbox("Resets", S_ColResets);
        S_ColRespawns = UI::Checkbox("Respawns", S_ColRespawns);
        S_ColBest = UI::Checkbox("Best", S_ColBest);
        S_ColNoResp = UI::Checkbox("Best no-respawn", S_ColNoResp);
        S_ColAvg = UI::Checkbox("Average finish", S_ColAvg);
        S_ColRate = UI::Checkbox("Finish rate", S_ColRate);
        S_ColRank = UI::Checkbox("World rank", S_ColRank);
        S_ColFirst = UI::Checkbox("First played", S_ColFirst);
        S_ColLast = UI::Checkbox("Last played", S_ColLast);
        S_ColTags = UI::Checkbox("Tags", S_ColTags);
        if (ColMask() != before) RebuildColumns();

        UI::SeparatorText("Display");
        S_ShowTotals = UI::Checkbox("Totals row", S_ShowTotals);
        bool dates = S_DateWithTime;
        S_DateWithTime = UI::Checkbox("Dates with time", S_DateWithTime);
        if (dates != S_DateWithTime) ReloadAll();

        UI::SeparatorText("Performance");
        S_PerfMonitor = UI::Checkbox("Performance monitor", S_PerfMonitor);
        if (!S_PerfMonitor) return;
        if (UI::BeginTable("statspp_perf_frames", 4, UI::TableFlags::SizingFixedFit | UI::TableFlags::RowBg)) {
            UI::TableSetupColumn("Per frame");
            UI::TableSetupColumn("Average");
            UI::TableSetupColumn("Maximum");
            UI::TableSetupColumn("Frames / 5 s");
            UI::TableHeadersRow();
            PerfFrameRow(Perf::update);
            PerfFrameRow(Perf::hud);
            PerfFrameRow(Perf::window);
            UI::EndTable();
        }
        if (UI::BeginTable("statspp_perf_events", 4, UI::TableFlags::SizingFixedFit | UI::TableFlags::RowBg)) {
            UI::TableSetupColumn("Database");
            UI::TableSetupColumn("Last");
            UI::TableSetupColumn("Maximum");
            UI::TableSetupColumn("Count");
            UI::TableHeadersRow();
            PerfEventRow(Perf::runWrite);
            PerfEventRow(Perf::sessionSave);
            PerfEventRow(Perf::windowLoad);
            PerfEventRow(Perf::windowChunk);
            UI::EndTable();
        }
    }

    void PerfFrameRow(PerfFrame@ p) {
        UI::TableNextRow();
        UI::TableNextColumn();
        UI::Text(p.name);
        UI::TableNextColumn();
        UI::Text(p.avgText);
        UI::TableNextColumn();
        UI::Text(p.maxText);
        UI::TableNextColumn();
        UI::Text(p.framesText);
    }

    void PerfEventRow(PerfEvent@ p) {
        UI::TableNextRow();
        UI::TableNextColumn();
        UI::Text(p.name);
        UI::TableNextColumn();
        UI::Text(p.lastText);
        UI::TableNextColumn();
        UI::Text(p.maxText);
        UI::TableNextColumn();
        UI::Text(p.countText);
    }

    void DrawMap() {
        if (UI::Button("Maps")) {
            autoFollow = false;
            GoToList(returnTab == TAB_HIDDEN && revealed ? TAB_HIDDEN : TAB_MAPS);
            return;
        }
        UI::SameLine();
        if (UI::Button("Refresh")) Reload();
        DrawCurrentMapButton();
        if (map is null) return;
        UI::SameLine();
        if (UI::Button(map.hidden ? "Unhide" : "Hide")) {
            SetHidden(map.uid, !map.hidden);
            if (shownUid.Length == 0) return;  // hidden without a reveal: back to the list
        }
        UI::Text(map.titleUi);
        UI::Text(map.authorUi);
        DrawMapTags();

        UI::BeginTabBar("statspp_map_tabs");
        if (UI::BeginTabItem("Summary")) {
            DrawSummary();
            UI::EndTabItem();
        }
        if (UI::BeginTabItem("Runs")) {
            DrawRuns();
            UI::EndTabItem();
        }
        if (UI::BeginTabItem("Checkpoints")) {
            DrawTextTable("statspp_cps", CP_HEADERS, map.cps, UI::GetContentRegionAvail().y);
            UI::EndTabItem();
        }
        if (UI::BeginTabItem("Sessions")) {
            DrawTextTable("statspp_sessions", SESSION_HEADERS, map.sessions, UI::GetContentRegionAvail().y);
            UI::EndTabItem();
        }
        if (UI::BeginTabItem("Graphs")) {
            DrawGraphs();
            UI::EndTabItem();
        }
        UI::EndTabBar();
    }

    // the map's tags (click to remove), tags known from the list (click to add), a new tag
    void DrawMapTags() {
        bool any = false;
        for (uint t = 0; t < map.tags.Length; t++) {
            if (any) UI::SameLine();
            any = true;
            if (Toggle(map.tagRemoveIds[t], true)) {
                ToggleTag(map.uid, map.tags[t], true);
                return;
            }
        }
        MapsData@ known = map.hidden ? hiddenMaps : maps;
        if (known !is null) {
            for (uint t = 0; t < known.tagNames.Length; t++) {
                if (map.tagKeys.Find(known.tagKeys[t]) >= 0) continue;
                if (any) UI::SameLine();
                any = true;
                if (Toggle(known.tagBtnIds[t], false)) {
                    ToggleTag(map.uid, known.tagNames[t], false);
                    return;
                }
            }
        }
        if (any) UI::SameLine();
        DrawTagInput(map.uid);
    }

    void DrawSummary() {
        if (UI::BeginTable("statspp_summary", 2, UI::TableFlags::SizingFixedFit | UI::TableFlags::RowBg)) {
            for (uint i = 0; i < map.sumLabels.Length; i++) {
                UI::TableNextRow();
                UI::TableNextColumn();
                UI::Text(map.sumLabels[i]);
                UI::TableNextColumn();
                UI::Text(map.sumValues[i]);
            }
            UI::EndTable();
        }
    }

    void DrawRuns() {
        float avail = UI::GetContentRegionAvail().y;
        float h = map.selRun >= 0 ? avail * 0.6f : avail;
        if (UI::BeginTable("statspp_runs", int(RUN_HEADERS.Length), TableFlags(), vec2(0, h))) {
            SetupColumns(RUN_HEADERS);
            UI::ListClipper clip(int(map.runs.Length));
            while (clip.Step()) {
                for (int i = clip.DisplayStart; i < clip.DisplayEnd; i++) {
                    TextRow@ r = map.runs[uint(i)];
                    UI::TableNextRow();
                    UI::TableNextColumn();
                    if (UI::Selectable(map.runSel[uint(i)], i == map.selRun, UI::SelectableFlags::SpanAllColumns)) {
                        map.selRun = i;
                        map.events.Resize(0);
                        StatsData::LoadEvents(map.runIds[uint(i)]);
                    }
                    for (uint k = 1; k < r.c.Length; k++) {
                        UI::TableNextColumn();
                        UI::Text(r.c[k]);
                    }
                }
            }
            UI::EndTable();
        }
        if (map.selRun >= 0) {
            DrawTextTable("statspp_events", EVENT_HEADERS, map.events, UI::GetContentRegionAvail().y);
        }
    }

    uint XMode() {
        return S_PlotXMode >= 0 && S_PlotXMode < int(NB_XMODES) ? uint(S_PlotXMode) : XMODE_DATE;
    }

    void DrawGraphs() {
        int single = Plots::FLAGS_STATIC | UI::Plot::PlotFlags::NoLegend;

        // x axis of the PB and rank plots
        uint xm = XMode();
        UI::SetNextItemWidth(140);
        if (UI::BeginCombo("X axis", XMODE_NAMES[xm])) {
            for (uint i = 0; i < NB_XMODES; i++) {
                if (UI::Selectable(XMODE_NAMES[i], i == xm)) S_PlotXMode = int(i);
            }
            UI::EndCombo();
        }
        xm = XMode();

        UI::Text("PB progression");
        if (map.pbOk) {
            S_PlotNoResp = UI::Checkbox("No-respawn times", S_PlotNoResp);
            bool nr = S_PlotNoResp && map.pbNoResp.tips.Length > 0;
            if (UI::Plot::BeginPlot("##statspp_pb", vec2(-1, Plots::Height(240)), Plots::FLAGS_STATIC)) {
                PlotAxis@ xAxis = map.pbX.m[xm];
                Plots::SetupAxis(UI::Plot::Axis::X1, xAxis);
                PlotAxis@ yAxis = map.pbY;
                if (nr) @yAxis = map.pbYNoResp;
                Plots::SetupAxis(UI::Plot::Axis::Y1, yAxis);
                PlotSeries@ line = map.pbLine.m[xm];
                PlotSeries@ fins = map.pbFinishes.m[xm];
                PlotSeries@ nrs = map.pbNoResp.m[xm];
                UI::Plot::PlotStairs("PB", @line.xs, @line.ys);
                UI::Plot::SetNextMarkerStyle(UI::Plot::Marker::Circle, 4.0f);
                UI::Plot::PlotScatter("Finish", @fins.xs, @fins.ys);
                if (nr) {
                    UI::Plot::SetNextMarkerStyle(UI::Plot::Marker::Up, 5.0f, NORESP_COLOR, 1.0f, NORESP_COLOR);
                    UI::Plot::PlotScatter("No-respawn", @nrs.xs, @nrs.ys);
                }
                if (Plots::BeginHover(xAxis, yAxis)) {
                    int i = Plots::Nearest(fins);
                    float di = Plots::bestD2;
                    int j = nr ? Plots::Nearest(nrs) : -1;
                    if (j >= 0 && (i < 0 || Plots::bestD2 < di)) Plots::Tooltip(map.pbNoResp.tips[uint(j)]);
                    else if (i >= 0) Plots::Tooltip(map.pbFinishes.tips[uint(i)]);
                }
                UI::Plot::EndPlot();
            }
        } else {
            UI::Text("-");
        }

        UI::Text("Leaderboard position");
        if (map.rankPlots.Length == 0) UI::Text("-");
        for (uint i = 0; i < map.rankPlots.Length; i++) {
            RankPlot@ p = map.rankPlots[i];
            UI::Text(p.zone);
            UI::PushID(int(i));
            if (UI::Plot::BeginPlot("##statspp_rank", vec2(-1, Plots::Height(150)), single)) {
                PlotAxis@ xAxis = p.x.m[xm];
                PlotSeries@ s = p.s.m[xm];
                Plots::SetupAxis(UI::Plot::Axis::X1, xAxis);
                Plots::SetupAxis(UI::Plot::Axis::Y1, p.y, UI::Plot::AxisFlags::Invert);
                UI::Plot::SetNextMarkerStyle(UI::Plot::Marker::Circle, 4.0f);
                UI::Plot::PlotLine("Position", @s.xs, @s.ys);
                if (Plots::BeginHover(xAxis, p.y)) {
                    int k = Plots::Nearest(s);
                    if (k >= 0) Plots::Tooltip(p.s.tips[uint(k)]);
                }
                UI::Plot::EndPlot();
            }
            UI::PopID();
        }

        UI::Text("Resets by highest CP");
        if (map.resetsOk) {
            if (UI::Plot::BeginPlot("##statspp_resets", vec2(-1, Plots::Height(180)), single)) {
                Plots::SetupAxis(UI::Plot::Axis::X1, map.resetsX);
                Plots::SetupAxis(UI::Plot::Axis::Y1, map.resetsY);
                UI::Plot::PlotBars("Resets", @map.resets.xs, @map.resets.ys, 0.6);
                if (Plots::BeginHover(map.resetsX, map.resetsY)) {
                    int k = Plots::BarAt(map.resets.xs.Length, 0.6f);
                    if (k >= 0) Plots::Tooltip(map.resetsTips[uint(k)]);
                }
                UI::Plot::EndPlot();
            }
        } else {
            UI::Text("-");
        }

        UI::Text("Respawns by CP");
        if (map.respawnsOk) {
            if (UI::Plot::BeginPlot("##statspp_respawns", vec2(-1, Plots::Height(180)), single)) {
                Plots::SetupAxis(UI::Plot::Axis::X1, map.respawnsX);
                Plots::SetupAxis(UI::Plot::Axis::Y1, map.respawnsY);
                UI::Plot::PlotBars("Respawns", @map.respawns.xs, @map.respawns.ys, 0.6);
                if (Plots::BeginHover(map.respawnsX, map.respawnsY)) {
                    int k = Plots::BarAt(map.respawns.xs.Length, 0.6f);
                    if (k >= 0) Plots::Tooltip(map.respawnsTips[uint(k)]);
                }
                UI::Plot::EndPlot();
            }
        } else {
            UI::Text("-");
        }

        UI::Text("Reset and respawn positions");
        if (map.posCaption.Length > 0) UI::TextDisabled(map.posCaption);
        if (map.posOk) {
            if (UI::Button("Top view")) {
                posYaw = 0;
                posPitch = 90;
                posDrag = false;
            }
            DrawPositions();
        } else {
            UI::Text("-");
        }
    }

    // 3D positions: our own orthographic projection (StatsData::Project), no tick labels. Left-drag rotates
    // (yaw from horizontal, pitch from vertical movement since the drag started); the arrays are re-projected
    // only when the view changed. The limits fit the projected bounds at equal scale, computed here (O(1))
    // from the plot's pixel size of the previous frame: ImPlot's Equal cannot adjust range-locked axes.
    void DrawPositions() {
        // rotation first, with the previous frame's hover, so points and limits match this frame
        if (posHovered && UI::IsMouseClicked(UI::MouseButton::Left)) {
            posDrag = true;
            posYaw0 = posYaw;
            posPitch0 = posPitch;
        }
        if (posDrag) {
            if (!UI::IsMouseDown(UI::MouseButton::Left)) {
                posDrag = false;
            } else {
                vec2 dd = UI::GetMouseDragDelta(UI::MouseButton::Left, 0.0f);
                // grab: the near side (lower half) follows the cursor. d(screen x)/d(yaw) = -dz there, so
                // yaw falls when dragging right; dragging up (dd.y < 0) lowers the pitch toward the horizon
                posYaw = posYaw0 - dd.x * DRAG_DEG_PER_PX;
                posPitch = Math::Clamp(posPitch0 + dd.y * DRAG_DEG_PER_PX, 0.0f, 90.0f);
            }
        }
        if (posYaw != map.projYaw || posPitch != map.projPitch) StatsData::Project(map, posYaw, posPitch);

        // units per pixel: the projected spans (at least 64 m) fit in the plot, plus a margin
        float w = posPlotW;
        float h = posPlotH;
        if (w < 8.0f || h < 8.0f) {
            w = 16.0f;  // first frame or collapsed plot: assume 16:9
            h = 9.0f;
        }
        ProjBounds@ pb = map.projB;
        float wx = Math::Max(pb.x1 - pb.x0, 64.0f);
        float wy = Math::Max(pb.y1 - pb.y0, 64.0f);
        float u = Math::Max(wx / w, wy / h) * 1.06f;
        double cx = (pb.x0 + pb.x1) / 2;
        double cy = (pb.y0 + pb.y1) / 2;
        double xlo = cx - u * w / 2;
        double xhi = cx + u * w / 2;
        double ylo = cy - u * h / 2;
        double yhi = cy + u * h / 2;

        if (!UI::Plot::BeginPlot("##statspp_positions", vec2(-1, Plots::Height(360)), Plots::FLAGS_STATIC)) {
            posHovered = false;
            return;
        }
        int axf = Plots::AXIS_FIXED | UI::Plot::AxisFlags::NoDecorations;
        UI::Plot::SetupAxis(UI::Plot::Axis::X1, "", axf);
        UI::Plot::SetupAxisLimits(UI::Plot::Axis::X1, xlo, xhi, UI::Plot::Cond::Always);
        // screen y grows downwards (top view: z down, as in the viewer)
        UI::Plot::SetupAxis(UI::Plot::Axis::Y1, "", axf | UI::Plot::AxisFlags::Invert);
        UI::Plot::SetupAxisLimits(UI::Plot::Axis::Y1, ylo, yhi, UI::Plot::Cond::Always);
        vec2 size = UI::Plot::GetPlotSize();
        posPlotW = size.x;
        posPlotH = size.y;
        bool hov = Plots::BeginHover(xlo, xhi, ylo, yhi);
        posHovered = hov;

        UI::Plot::SetNextLineStyle(GRID_COLOR, 1.0f);
        UI::Plot::PlotLine("##grid", @map.posGridX.p.xs, @map.posGridX.p.ys);
        UI::Plot::SetNextLineStyle(GRID_COLOR, 1.0f);
        UI::Plot::PlotLine("##grid", @map.posGridZ.p.xs, @map.posGridZ.p.ys);
        // one label for every segment: one legend entry and colour
        for (uint i = 0; i < map.posPath.Length; i++) {
            UI::Plot::SetNextLineStyle(PATH_COLOR, 1.5f);
            UI::Plot::PlotLine("Driven line", @map.posPath[i].p.xs, @map.posPath[i].p.ys);
        }
        if (map.posCps.x.Length > 0) {
            UI::Plot::SetNextMarkerStyle(UI::Plot::Marker::Square, 4.0f, CP_COLOR, 1.0f, CP_COLOR);
            UI::Plot::PlotScatter("CP", @map.posCps.p.xs, @map.posCps.p.ys);
        }
        if (map.posStart.x.Length > 0) {
            UI::Plot::SetNextMarkerStyle(UI::Plot::Marker::Up, 6.0f, START_COLOR, 1.0f, START_COLOR);
            UI::Plot::PlotScatter("Start", @map.posStart.p.xs, @map.posStart.p.ys);
        }
        if (map.posResets.x.Length > 0) {
            UI::Plot::SetNextMarkerStyle(UI::Plot::Marker::Circle, 4.0f, RESET_COLOR, 1.0f, RESET_COLOR);
            UI::Plot::PlotScatter("Reset", @map.posResets.p.xs, @map.posResets.p.ys);
        }
        if (map.posRespawns.x.Length > 0) {
            UI::Plot::SetNextMarkerStyle(UI::Plot::Marker::Diamond, 5.0f, RESPAWN_COLOR, 1.0f, RESPAWN_COLOR);
            UI::Plot::PlotScatter("Respawn", @map.posRespawns.p.xs, @map.posRespawns.p.ys);
        }

        if (hov && !posDrag) {
            // nearest of the dots, CP markers and start (later series win ties)
            PosSeries@ best = null;
            int bi = -1;
            float bd = 0;
            for (uint k = 0; k < 4; k++) {
                PosSeries@ s = map.posRespawns;
                if (k == 0) @s = map.posCps;
                else if (k == 1) @s = map.posStart;
                else if (k == 2) @s = map.posResets;
                int i = Plots::Nearest(s.p);
                if (i >= 0 && (bi < 0 || Plots::bestD2 <= bd)) {
                    @best = s;
                    bi = i;
                    bd = Plots::bestD2;
                }
            }
            if (best !is null) Plots::Tooltip(best.tips[uint(bi)]);
        }
        UI::Plot::EndPlot();
    }
}
