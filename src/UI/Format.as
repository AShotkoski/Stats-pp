// HUD string formatting. Called when a value is changed

namespace Fmt 
{
    // "\$z" stops name leaking into the next str
    const string RESET = "\\$z";

    // Map name with retained formatting
    string Name(const string &in raw) {
        return Text::OpenplanetFormatCodes(raw) + RESET;
    }

    // Fraction digits of a millisecond value, truncated 
    string Frac(int64 ms, int decimals) 
    {
        if (decimals <= 0)
            return "";
        if (decimals > 3)
            decimals = 3;
        return "." + Text::Format("%03d", int(ms % 1000)).SubStr(0, decimals);
    }

    // Timer: H:MM:SS(.d);
    string Timer(int64 ms, int decimals = 0, bool forceHours = false) 
    {
        if (ms < 0)
            ms = 0;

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
    string Race(int64 ms, int decimals = 3) 
    {
        if (ms < 0)
            return "-";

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
