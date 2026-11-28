// String formatting shared by the HUD and the stats window. Called only when a value changes or
// when data is loaded, never per frame.
namespace Fmt {
    // "\$z" resets Openplanet text formatting so a styled name cannot leak into following text.
    const string RESET = "\\$z";

    // Map / author name with its Trackmania format codes rendered.
    string Name(const string &in raw) {
        return Text::OpenplanetFormatCodes(raw) + RESET;
    }

    // Plain lower-case text for sorting / filtering.
    string Key(const string &in raw) {
        return Text::StripFormatCodes(raw).ToLower();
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

    string Count(int64 n) {
        if (n < 0) return "-";
        return "" + n;
    }

    string Distance(double m) {
        if (m < 0) return "-";
        if (m >= 1000) return Text::Format("%.2f", m / 1000.0) + " km";
        return Text::Format("%.0f", m) + " m";
    }

    string Speed(double kmh) {
        if (kmh < 0) return "-";
        return Text::Format("%.0f", kmh) + " km/h";
    }

    string Date(int64 stamp) {
        if (stamp <= 0) return "-";
        return Time::FormatString("%Y-%m-%d", stamp);
    }

    string DateTime(int64 stamp) {
        if (stamp <= 0) return "-";
        return Time::FormatString("%Y-%m-%d %H:%M", stamp);
    }

    // date, or date and time, following the stats window's option
    string Stamp(int64 stamp) {
        return S_DateWithTime ? DateTime(stamp) : Date(stamp);
    }

    string Percent(int64 part, int64 whole) {
        if (whole <= 0) return "-";
        return "" + (part * 100 / whole) + "%";
    }
}
