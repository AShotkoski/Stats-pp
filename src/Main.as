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

void RenderMenu()
{
    if (UI::MenuItem(MENU_HUD, "", S_WindowVisible))
        S_WindowVisible = !S_WindowVisible;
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
