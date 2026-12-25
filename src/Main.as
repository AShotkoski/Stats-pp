void Main()
{
    Db::Open();
}

uint g_updateErrors = 0;

void DebugLog(const string &in message)
{
    if (S_Debug)
        trace("[Stats++] " + message);
}
const string MENU_HUD = "\\$3af" + Icons::BarChart + "\\$z Stats++";
const string MENU_OVERVIEW = "\\$3af" + Icons::LineChart + "\\$z Stats++ Overview";

void Update(float dt)
{
    try {
        g_map.Update();
    } catch {
        // Update runs every frame. Cap the log so a persistent error stays readable.
        g_updateErrors++;
        if (g_updateErrors <= 5)
            error("[Stats++] Update: " + getExceptionInfo());
    }
}

void Render()
{
    Overlay::Render();
}

void RenderInterface()
{
    Overview::Render();
}

void RenderMenu()
{
    if (UI::MenuItem(MENU_HUD, "", S_WindowVisible))
        S_WindowVisible = !S_WindowVisible;
    if (g_map.active && UI::MenuItem(MENU_OVERVIEW, "", Overview::open))
        Overview::Toggle();
}

void OnDisabled()
{
    g_map.Leave(Time::Now);
}

void OnDestroyed()
{
    g_map.Leave(Time::Now);
    Db::Close();
}
