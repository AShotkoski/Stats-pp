void Main() {
    Db::Open();
}

uint g_updateErrors = 0;

void Update(float dt) {
    try {
        g_map.Update();
    } catch {
        // never let an exception escape the frame path; log only the first few
        g_updateErrors++;
        if (g_updateErrors <= 5) error("[Stats++] Update: " + getExceptionInfo());
    }
}

void Render() {
    Overlay::Render();
}

// Plugins menu: toggles the HUD (icon idiom from the Dashboard plugin)
const string MENU_HUD = "\\$3af" + Icons::BarChart + "\\$z Stats++";

void RenderMenu() {
    // Toggle the HUD
    if (UI::MenuItem(MENU_HUD, "", S_WindowVisible)) {
        S_WindowVisible = !S_WindowVisible;
    }
}
// Called when the plugin is disabled (e.g. via the menu)
void OnDisabled() {
    g_map.Leave(Time::Now);
}
// Called when the plugin is unloaded (e.g. game exit)
void OnDestroyed() {
    g_map.Leave(Time::Now);
    Db::Close();
}
