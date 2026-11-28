// Built-in performance monitor (setting "Performance monitor"). When off, every hook pays one bool test.
// Times are wall-clock microseconds from Time::MicroStamp. Display strings are rebuilt only when a
// value changes (every ~5 s for per-frame hooks, on each event otherwise).

// Per-frame hook: average and maximum over a rolling window of ~5 s (a few integers, no allocation).
class PerfFrame {
    string name;
    int64 winStart = 0;
    int64 sum = 0;
    int64 n = 0;
    int64 mx = 0;
    int64 avg = -1;     // last complete window
    int64 max = -1;
    int64 frames = 0;
    string avgText = "-";
    string maxText = "-";
    string framesText = "-";

    PerfFrame(const string &in label) { name = label; }

    void Add(int64 us) {
        int64 now = Time::MicroStamp;
        if (winStart == 0) winStart = now;
        sum += us;
        n++;
        if (us > mx) mx = us;
        if (now - winStart >= 5000000) {
            avg = sum / n;
            max = mx;
            frames = n;
            sum = 0; n = 0; mx = 0;
            winStart = now;
            avgText = Perf::Us(avg);
            maxText = Perf::Us(max);
            framesText = "" + frames;
        }
    }
}

// Event (database work): last and maximum duration, count.
class PerfEvent {
    string name;
    int64 last = -1;
    int64 max = -1;
    int64 count = 0;
    string lastText = "-";
    string maxText = "-";
    string countText = "0";

    PerfEvent(const string &in label) { name = label; }

    void Add(int64 us) {
        last = us;
        if (us > max) max = us;
        count++;
        lastText = Perf::Us(last);
        maxText = Perf::Us(max);
        countText = "" + count;
    }
}

namespace Perf {
    PerfFrame@ update = PerfFrame("Update (tracking)");
    PerfFrame@ hud = PerfFrame("HUD render");
    PerfFrame@ window = PerfFrame("Stats window render");
    PerfEvent@ runWrite = PerfEvent("Run end write");
    PerfEvent@ sessionSave = PerfEvent("Session save");
    PerfEvent@ windowLoad = PerfEvent("Stats window load (total)");
    PerfEvent@ windowChunk = PerfEvent("Stats window load (largest frame)");

    int64 Now() { return Time::MicroStamp; }

    // "123 us" below 10 ms, "12.3 ms" above
    string Us(int64 us) {
        if (us < 0) return "-";
        if (us < 10000) return "" + us + " us";
        return Text::Format("%.1f", double(us) / 1000.0) + " ms";
    }
}
