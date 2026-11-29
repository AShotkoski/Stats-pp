// HUD string formatting. Called only when a value changes, never per frame.
namespace Fmt {
    // "\$z" resets Openplanet text formatting so a styled name cannot leak into following text.
    const string RESET = "\\$z";

    // Map name with its Trackmania format codes rendered.
    string Name(const string &in raw) {
        return Text::OpenplanetFormatCodes(raw) + RESET;
    }

    // Fraction digits of a millisecond value, truncated (not rounded) like the game does.
    string Frac(int64 ms, int decimals) {
        if (decimals <= 0) return "";
        if (decimals > 3) decimals = 3;
        return "." + Text::Format("%03d", int(ms % 1000)).SubStr(0, decimals);
    }

    // Timer: H:MM:SS(.d); hours only when non-zero unless forced.
    string Timer(int64 ms, int decimals = 0, bool forceHours = false) {
        if (ms < 0) ms = 0;
        int64 sec = ms / 1000;
        int64 h = sec / 3600;
        int m = int((sec / 60) % 60);
        int s = int(sec % 60);
        string r;
        if (h > 0 || forceHours) r = "" + h + ":" + Text::Format("%02d", m) + ":" + Text::Format("%02d", s);
        else r = "" + m + ":" + Text::Format("%02d", s);
        return r + Frac(ms, decimals);
    }

    // Race time: m:ss.mmm (h:mm:ss.mmm past an hour), "-" when unknown.
    string Race(int64 ms, int decimals = 3) {
        if (ms < 0) return "-";
        int64 sec = ms / 1000;
        int64 h = sec / 3600;
        int m = int((sec / 60) % 60);
        int s = int(sec % 60);
        string r;
        if (h > 0) r = "" + h + ":" + Text::Format("%02d", m) + ":" + Text::Format("%02d", s);
        else r = "" + m + ":" + Text::Format("%02d", s);
        return r + Frac(ms, decimals);
    }
}
