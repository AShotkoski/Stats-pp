const uint PATH_CAP = 2048;
const float PATH_STEP = 4.0f;           // metres between stored points at the start of a run
const uint PATH_CHUNK = 64;             // points per string chunk in Encode

// Downsampled trace of the active run's path (struct of arrays, preallocated, never reallocated).
// A point is stored every `step` metres; a teleport (respawn) or a sampling gap starts a new segment.
// When full, every other point of each segment is dropped and the step doubles.
class PathBuf {
    uint count = 0;
    uint segStart = 0;          // index of the current segment's first point
    float step = PATH_STEP;
    bool brk = false;           // teleport or gap seen: the next point starts a segment
    array<float> x;
    array<float> y;
    array<float> z;
    array<bool> seg;            // point starts a segment

    PathBuf() {
        x.Resize(PATH_CAP); y.Resize(PATH_CAP); z.Resize(PATH_CAP); seg.Resize(PATH_CAP);
    }

    void Clear() {
        count = 0;
        segStart = 0;
        step = PATH_STEP;
        brk = false;
    }

    // Per frame, O(1). rec: a run is active and its clock is running.
    void Feed(VehicleSampler@ vs, bool rec) {
        if (vs.teleported) brk = true;
        if (!rec || !vs.prevValid) return;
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
        if (count == 0 || brk || vs.teleported || !vs.prevValid) return;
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
        if (count >= PATH_CAP) {
            Compact();
            step *= 2.0f;
            if (count >= PATH_CAP) return false;
        }
        x[count] = p.x; y[count] = p.y; z[count] = p.z;
        seg[count] = start;
        if (start) segStart = count;
        count++;
        return true;
    }

    // Keeps every other point of each segment, its first point and the buffer's last point. O(n), rare.
    void Compact() {
        uint j = 0;
        uint inSeg = 0;
        for (uint i = 0; i < count; i++) {
            if (seg[i]) inSeg = 0;
            bool keep = seg[i] || inSeg % 2 == 0 || i == count - 1;
            inSeg++;
            if (!keep) continue;
            x[j] = x[i]; y[j] = y[i]; z[j] = z[i];
            seg[j] = seg[i];
            if (seg[i]) segStart = j;
            j++;
        }
        count = j;
    }

    // map_paths.points: segments split by '|', points by ';', "x,y,z" with one decimal. Segments of a
    // single point are left out; n = points written. Built in chunks of PATH_CHUNK points.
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
