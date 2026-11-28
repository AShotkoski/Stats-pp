const uint PATH_MAX = 4000;             // most points per track + most extra points (settings maxima)
const float PATH_MIN_STEP = 0.5f;       // metres
const uint PATH_CHUNK = 64;             // points per string chunk in Encode

// Downsampled trace of the active run's path (struct of arrays, preallocated once, never reallocated).
// A point is stored every `step` metres (track length / points per track, fixed for the run); a teleport
// (respawn) or a sampling gap starts a new segment. When `cap` points are stored, storing stops and the run
// is flagged (overflow): its line is never kept.
class PathBuf {
    uint count = 0;
    uint segStart = 0;          // index of the current segment's first point
    float step = 4.0f;
    uint cap = 0;
    bool overflow = false;
    bool brk = false;           // teleport or gap seen: the next point starts a segment
    array<float> x;
    array<float> y;
    array<float> z;
    array<bool> seg;            // point starts a segment

    PathBuf() {
        x.Resize(PATH_MAX); y.Resize(PATH_MAX); z.Resize(PATH_MAX); seg.Resize(PATH_MAX);
    }

    void Clear() {
        count = 0;
        segStart = 0;
        overflow = false;
        brk = false;
    }

    // Run start: spacing and capacity for this run.
    void Begin(float runStep, uint runCap) {
        Clear();
        step = runStep;
        cap = runCap > PATH_MAX ? PATH_MAX : runCap;
    }

    // Per frame, O(1). rec: a run is active and its clock is running.
    void Feed(VehicleSampler@ vs, bool rec) {
        if (vs.teleported) brk = true;
        if (overflow || !rec || !vs.prevValid) return;
        if (count == 0 || brk) {
            BeginSegment(vs.prevPos);
            return;
        }
        uint last = count - 1;
        float dx = vs.prevPos.x - x[last];
        float dy = vs.prevPos.y - y[last];
        float dz = vs.prevPos.z - z[last];
        if (dx * dx + dy * dy + dz * dz < step * step) return;
        Store(vs.prevPos, false);
    }

    // The finish position, so a finished line ends on the finish (called from EndRun).
    void AddFinal(VehicleSampler@ vs) {
        if (count == 0 || overflow || brk || vs.teleported || !vs.prevValid) return;
        uint last = count - 1;
        if (Math::Distance(vs.prevPos, vec3(x[last], y[last], z[last])) < 0.5f) return;
        Store(vs.prevPos, false);
    }

    // A segment of a single point draws nothing: the new segment replaces it.
    void BeginSegment(const vec3 &in p) {
        if (count > 0 && segStart == count - 1) count--;
        if (Store(p, true)) brk = false;
    }

    bool Store(const vec3 &in p, bool start) {
        if (count >= cap) {
            overflow = true;
            return false;
        }
        x[count] = p.x; y[count] = p.y; z[count] = p.z;
        seg[count] = start;
        if (start) segStart = count;
        count++;
        return true;
    }

    // map_paths.points: segments split by '|', points by ';', "x,y,z" with one decimal. Segments of a
    // single point are left out; n = points written. Built in chunks of PATH_CHUNK points (run end only).
    string Encode(uint &out n) {
        n = 0;
        array<string> chunks;
        string cur;
        uint inChunk = 0;
        bool first = true;
        uint i = 0;
        while (i < count) {
            uint e = i + 1;
            while (e < count && !seg[e]) e++;
            if (e - i >= 2) {
                for (uint k = i; k < e; k++) {
                    if (k > i) cur += ";";
                    else if (!first) cur += "|";
                    cur += Text::Format("%.1f", double(x[k])) + "," + Text::Format("%.1f", double(y[k])) + "," + Text::Format("%.1f", double(z[k]));
                    n++;
                    inChunk++;
                    if (inChunk == PATH_CHUNK) {
                        chunks.InsertLast(cur);
                        cur = "";
                        inChunk = 0;
                    }
                }
                first = false;
            }
            i = e;
        }
        chunks.InsertLast(cur);
        return Text::Join(chunks, "");
    }
}
