// Plot data for the stats window: series and explicit, labelled axis ticks, all computed once at
// load time (never while rendering).

// One axis: limits plus tick positions and their labels.
class PlotAxis {
    double lo = 0;
    double hi = 1;
    array<double> v;
    array<string> l;
}

// Values in plot units. X of time plots = seconds since `t0` (unix seconds do not fit a float).
class PlotSeries {
    array<float> xs;
    array<float> ys;
}

namespace Ticks {
    const int TARGET = 5;

    // 1, 2, 2.5, 5 x 10^k: the smallest such step giving at most `target` intervals.
    double NiceStep(double range, int target) {
        if (range <= 0) return 1;
        double raw = range / double(target);
        double p = Math::Pow(10.0f, Math::Floor(Math::Log10(float(raw))));
        double n = raw / p;
        double m = n <= 1.0 ? 1.0 : n <= 2.0 ? 2.0 : n <= 2.5 ? 2.5 : n <= 5.0 ? 5.0 : 10.0;
        return m * p;
    }

    // Race-time axis in milliseconds, labelled m:ss(.ddd) with as many decimals as the step needs.
    void Race(double dmin, double dmax, PlotAxis@ ax) {
        double pad = (dmax - dmin) * 0.08;
        if (pad < 50) pad = 50;
        ax.lo = dmin - pad;
        ax.hi = dmax + pad;
        if (ax.lo < 0) ax.lo = 0;
        double step = NiceStep(ax.hi - ax.lo, TARGET);
        if (step < 1) step = 1;
        // as many decimals as the step needs (2.5 s steps keep one decimal)
        int64 istep = int64(step + 0.5);
        int dec = istep % 1000 == 0 ? 0 : istep % 100 == 0 ? 1 : istep % 10 == 0 ? 2 : 3;
        ax.v.Resize(0);
        ax.l.Resize(0);
        for (double t = Math::Ceil(float(ax.lo / step)) * step; t <= ax.hi; t += step) {
            ax.v.InsertLast(t);
            ax.l.InsertLast(Fmt::Race(int64(t + 0.5), dec));
        }
    }

    // Integer axis (counts, ranks, CP numbers, metres).
    void Int(double lo, double hi, PlotAxis@ ax, double minStep = 1) {
        ax.lo = lo;
        ax.hi = hi;
        double step = NiceStep(hi - lo, TARGET);
        step = Math::Ceil(float(step));
        if (step < minStep) step = minStep;
        ax.v.Resize(0);
        ax.l.Resize(0);
        for (double t = Math::Ceil(float(lo / step)) * step; t <= hi; t += step) {
            ax.v.InsertLast(t);
            ax.l.InsertLast("" + int64(t));
        }
    }

    // Date axis over unix seconds [tmin, tmax]; plot values are seconds since t0.
    // Clock times (HH:MM) when the range lies within one local day, dates (MM-DD) otherwise.
    void Date(int64 t0, int64 tmin, int64 tmax, PlotAxis@ ax) {
        int64 span = tmax - tmin;
        int64 pad = span / 20;
        if (pad < 300) pad = 300;
        int64 lo = tmin - pad;
        int64 hi = tmax + pad;
        ax.lo = double(lo - t0);
        ax.hi = double(hi - t0);
        ax.v.Resize(0);
        ax.l.Resize(0);

        // local midnight before `lo`
        int secOfDay = Text::ParseInt(Time::FormatString("%H", lo)) * 3600
                     + Text::ParseInt(Time::FormatString("%M", lo)) * 60
                     + Text::ParseInt(Time::FormatString("%S", lo));
        int64 midnight = lo - secOfDay;
        bool oneDay = hi - midnight <= 86400;

        if (oneDay) {
            array<int64> steps = {60, 120, 300, 600, 900, 1800, 3600, 7200, 10800, 21600};
            int64 step = steps[steps.Length - 1];
            for (uint i = 0; i < steps.Length; i++) {
                if ((hi - lo) / steps[i] <= TARGET) { step = steps[i]; break; }
            }
            int64 first = midnight + ((lo - midnight + step - 1) / step) * step;
            for (int64 t = first; t <= hi; t += step) {
                ax.v.InsertLast(double(t - t0));
                ax.l.InsertLast(Time::FormatString("%H:%M", t));
            }
        } else {
            array<int64> days = {1, 2, 3, 7, 14, 30, 61, 91, 182, 365, 730};
            int64 step = days[days.Length - 1];
            for (uint i = 0; i < days.Length; i++) {
                if ((hi - lo) / (days[i] * 86400) <= TARGET) { step = days[i]; break; }
            }
            int64 day = 0;
            for (int64 t = midnight; t <= hi; t = midnight + day * 86400) {
                if (t >= lo) {
                    ax.v.InsertLast(double(t - t0));
                    ax.l.InsertLast(Time::FormatString(hi - lo > 300 * 86400 ? "%Y-%m-%d" : "%m-%d", t));
                }
                day += step;
            }
        }
    }
}

namespace Plots {
    // Inputs stay on (ImPlot skips its input update with NoInputs, so IsPlotHovered would stay false);
    // pan and zoom are inert: limits are set with Cond::Always and the axes are locked.
    const int FLAGS_STATIC = UI::Plot::PlotFlags::NoMenus | UI::Plot::PlotFlags::NoBoxSelect
                           | UI::Plot::PlotFlags::NoMouseText;
    const int AXIS_FIXED = UI::Plot::AxisFlags::NoMenus | UI::Plot::AxisFlags::Lock;
    const float HOVER_PX = 10.0f;

    void SetupAxis(UI::Plot::Axis axis, PlotAxis@ ax, int flags = UI::Plot::AxisFlags::None) {
        UI::Plot::SetupAxis(axis, "", flags | AXIS_FIXED);
        UI::Plot::SetupAxisLimits(axis, ax.lo, ax.hi, UI::Plot::Cond::Always);
        UI::Plot::SetupAxisTicks(axis, @ax.v, @ax.l, false);
    }

    // Plot height in pixels, following Openplanet's UI scale.
    float Height(float h) {
        return h * UI::GetScale();
    }

    // ---- hover: per frame only while the plot is hovered, no allocation ----
    bool hovered = false;
    vec2 mouse;             // plot units
    float kx = 1;           // pixels per plot unit
    float ky = 1;
    float bestD2 = 0;       // squared pixel distance of the last Nearest() hit

    // Call after the axes are set up, with the limits passed to them. False when the plot is not hovered.
    bool BeginHover(double xlo, double xhi, double ylo, double yhi) {
        hovered = UI::Plot::IsPlotHovered();
        if (!hovered) return false;
        mouse = UI::Plot::GetPlotMousePos();
        vec2 a = UI::Plot::PlotToPixels(xlo, ylo);
        vec2 b = UI::Plot::PlotToPixels(xhi, yhi);
        kx = xhi > xlo ? Math::Abs(b.x - a.x) / float(xhi - xlo) : 1.0f;
        ky = yhi > ylo ? Math::Abs(b.y - a.y) / float(yhi - ylo) : 1.0f;
        return true;
    }

    bool BeginHover(PlotAxis@ ax, PlotAxis@ ay) {
        return BeginHover(ax.lo, ax.hi, ay.lo, ay.hi);
    }

    // Index of the point nearest to the mouse within HOVER_PX, or -1. O(n).
    int Nearest(PlotSeries@ s) {
        int best = -1;
        float r2 = HOVER_PX * HOVER_PX * UI::GetScale() * UI::GetScale();
        for (uint i = 0; i < s.xs.Length; i++) {
            float dx = (s.xs[i] - mouse.x) * kx;
            float dy = (s.ys[i] - mouse.y) * ky;
            float d2 = dx * dx + dy * dy;
            if (d2 <= r2) {
                r2 = d2;
                best = int(i);
            }
        }
        bestD2 = r2;
        return best;
    }

    // Bar under the mouse (bars at x = 0, 1, 2, ... of width `width`), or -1.
    int BarAt(uint count, float width) {
        int i = int(Math::Floor(mouse.x + 0.5f));
        if (i < 0 || uint(i) >= count || Math::Abs(mouse.x - float(i)) > width / 2) return -1;
        return i;
    }

    void Tooltip(const string &in text) {
        UI::BeginTooltip();
        UI::Text(text);
        UI::EndTooltip();
    }
}
