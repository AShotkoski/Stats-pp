enum OverviewXAxis
{
    Date,
    Run,
    Finish
}

class FinishPoint
{
    int64 runNo = 0;
    int64 finNo = 0;
    int64 at = 0;
    int64 finishMs = 0;
    int64 noRespawnMs = -1;
    int respawns = 0;
    bool isPb = false;
}

class PbStep
{
    int64 runNo = 0;
    int64 finNo = 0;
    int64 at = 0;
    int64 ms = 0;
    bool fromGame = false;
}

class OverviewData
{
    string uid;
    int64 firstSeen = 0;
    int64 gamePb = -1;
    int64 totalRuns = 0;
    int64 totalFinishes = 0;
    array<FinishPoint@> finishes;
    array<PbStep@> pbSteps;
    array<int64> resetsByCp;    // indexed by CP (0..maxCp)
    array<int64> respawnsByCp;  // indexed by CP (0..maxCp)

    void Clear()
    {
        uid = "";
        firstSeen = 0;
        gamePb = -1;
        totalRuns = 0;
        totalFinishes = 0;
        finishes.Resize(0);
        pbSteps.Resize(0);
        resetsByCp.Resize(0);
        respawnsByCp.Resize(0);
    }
}

namespace Overview
{
    // Match the web viewer's series palette.
    vec4 COL_BG = vec4(0.08f, 0.09f, 0.11f, 0.90f);
    vec4 COL_BORDER = vec4(1.0f, 1.0f, 1.0f, 0.14f);
    vec4 COL_GRID = vec4(1.0f, 1.0f, 1.0f, 0.08f);
    vec4 COL_AXIS = vec4(0.70f, 0.73f, 0.78f, 1.0f);
    vec4 COL_PB = vec4(0.11f, 0.72f, 0.45f, 1.0f);
    vec4 COL_FIN = vec4(0.36f, 0.56f, 0.91f, 1.0f);
    vec4 COL_NORESP = vec4(0.79f, 0.54f, 0.05f, 1.0f);
    vec4 COL_LINK = vec4(0.79f, 0.54f, 0.05f, 0.35f);
    vec4 COL_HOVER = vec4(1.0f, 1.0f, 1.0f, 0.90f);

    bool open = false;
    bool dirty = true;
    OverviewXAxis xAxis = OverviewXAxis::Date;
    bool showNoRespawn = true;
    OverviewData@ data = OverviewData();

    void Toggle()
    {
        open = !open;
        if (open)
            dirty = true;
    }

    void MarkDirty()
    {
        dirty = true;
    }

    void OnMapLeave()
    {
        open = false;
        dirty = true;
        data.Clear();
    }

    string XAxisName(OverviewXAxis mode)
    {
        if (mode == OverviewXAxis::Run)
            return "Run #";
        if (mode == OverviewXAxis::Finish)
            return "Finish #";
        return "Date";
    }

    int64 PointX(int64 at, int64 runNo, int64 finNo)
    {
        if (xAxis == OverviewXAxis::Run)
            return runNo;
        if (xAxis == OverviewXAxis::Finish)
            return finNo;
        return at;
    }

    int64 RoundInt64(double value)
    {
        return value >= 0.0 ? int64(value + 0.5) : int64(value - 0.5);
    }

    string FormatXTick(double value, double span)
    {
        int64 v = RoundInt64(value);
        if (xAxis != OverviewXAxis::Date)
            return "" + v;
        if (span >= 86400.0)
            return Time::FormatString("%m-%d", v);
        if (span >= 3600.0)
            return Time::FormatString("%H:%M", v);
        return Time::FormatString("%H:%M:%S", v);
    }

    void FillRect(UI::DrawList@ dl, float x, float y, float w, float h, const vec4 &in col)
    {
        if (w <= 0.0f || h <= 0.0f)
            return;
        dl.AddQuadFilled(vec2(x, y), vec2(x + w, y), vec2(x + w, y + h), vec2(x, y + h), col);
    }

    void StrokeRect(UI::DrawList@ dl, float x, float y, float w, float h, const vec4 &in col)
    {
        vec2 tl = vec2(x, y);
        vec2 tr = vec2(x + w, y);
        vec2 br = vec2(x + w, y + h);
        vec2 bl = vec2(x, y + h);
        dl.AddLine(tl, tr, col, 1.0f);
        dl.AddLine(tr, br, col, 1.0f);
        dl.AddLine(br, bl, col, 1.0f);
        dl.AddLine(bl, tl, col, 1.0f);
    }

    void DrawUpTriangle(UI::DrawList@ dl, const vec2 &in center, float radius, const vec4 &in col)
    {
        vec2 top = vec2(center.x, center.y - radius);
        vec2 left = vec2(center.x - radius * 0.95f, center.y + radius * 0.8f);
        vec2 right = vec2(center.x + radius * 0.95f, center.y + radius * 0.8f);
        // Openplanet names the filled triangle AddQuadFilled too.
        dl.AddQuadFilled(top, right, left, col);
    }

    // Returns the x position for the next item.
    float DrawLegendItem(UI::DrawList@ dl, const vec2 &in pos, float s, const vec4 &in col, const string &in label, int kind)
    {
        float textX = pos.x;
        float midY = pos.y + UI::GetTextLineHeight() * 0.5f;
        if (kind == 0) {
            // PB line
            dl.AddLine(vec2(pos.x, midY), vec2(pos.x + 14.0f * s, midY), col, 2.0f * s);
            textX += 18.0f * s;
        } else if (kind == 1) {
            // Finish dot
            dl.AddCircleFilled(vec2(pos.x + 4.0f * s, midY), 4.0f * s, col, 12);
            textX += 12.0f * s;
        } else {
            // No-respawn triangle
            DrawUpTriangle(dl, vec2(pos.x + 4.5f * s, midY), 4.5f * s, col);
            textX += 13.0f * s;
        }
        dl.AddText(vec2(textX, pos.y), COL_AXIS, label);
        return textX + UI::MeasureString(label).x + 14.0f * s;
    }

    void DrawSummary()
    {
        int64 wallMs = g_map.stored.wallMs + g_map.timers.WallMs(Time::Now);
        int64 activeMs = g_map.stored.activeMs + g_map.timers.activeMs;
        int64 runs = g_map.stored.runs + g_map.sess.runs;
        int64 finishes = g_map.stored.finishes + g_map.sess.finishes;

        UI::Text(g_map.mapNameUi);
        string summary = "Time: " + Fmt::Timer(wallMs)
            + "   |   Driving: " + Fmt::Timer(activeMs)
            + "   |   Runs: " + runs
            + "   |   Finishes: " + finishes
            + "   |   PB: " + Overlay::FinishTime(g_map.best)
            + "   |   Best no-respawn: " + Overlay::FinishTime(g_map.hist.bestNoRespMs);
        UI::TextDisabled(summary);
    }

    void DrawPbSection()
    {
        float s = UI::GetScale();

        UI::AlignTextToFramePadding();
        UI::Text("PB over time");
        UI::SameLine();
        UI::SetNextItemWidth(105.0f);  // scaled by Openplanet
        if (UI::BeginCombo("##overview_xaxis", XAxisName(xAxis))) {
            if (UI::Selectable("Date", xAxis == OverviewXAxis::Date))
                xAxis = OverviewXAxis::Date;
            if (UI::Selectable("Run #", xAxis == OverviewXAxis::Run))
                xAxis = OverviewXAxis::Run;
            if (UI::Selectable("Finish #", xAxis == OverviewXAxis::Finish))
                xAxis = OverviewXAxis::Finish;
            UI::EndCombo();
        }
        UI::SameLine();
        showNoRespawn = UI::Checkbox("No-respawn times", showNoRespawn);

        // Imported finishes can be missing their time, so they count in the summary but have no point here.
        int64 untimed = g_map.stored.finishes + g_map.sess.finishes - data.totalFinishes;

        if (data.finishes.Length == 0) {
            string message = untimed > 0 ? "No finishes with a recorded time yet" : "No finishes recorded yet";
            if (data.gamePb > 0)
                message += " (game PB: " + Fmt::Race(data.gamePb) + ")";
            UI::TextDisabled(message + ".");
            return;
        }
        if (untimed > 0)
            UI::TextDisabled("Finishes without a recorded time, not shown: " + untimed);

        // Legend strip
        vec2 legendPos = UI::GetCursorScreenPos();
        UI::DrawList@ dl = UI::GetWindowDrawList();
        UI::Dummy(vec2(1.0f, UI::GetTextLineHeight() + 2.0f * s));
        legendPos.x = DrawLegendItem(dl, legendPos, s, COL_PB, "PB", 0);
        legendPos.x = DrawLegendItem(dl, legendPos, s, COL_FIN, "Finish", 1);
        if (showNoRespawn)
            DrawLegendItem(dl, legendPos, s, COL_NORESP, "No-respawn", 2);

        float width = Math::Max(260.0f * s, UI::GetContentRegionAvail().x);
        float height = 225.0f * s;
        vec2 origin = UI::GetCursorScreenPos();
        UI::InvisibleButton("##overview_pb_chart", vec2(width, height));
        bool hovered = UI::IsItemHovered();

        FillRect(dl, origin.x, origin.y, width, height, COL_BG);
        StrokeRect(dl, origin.x, origin.y, width, height, COL_BORDER);

        // Compute X and Y bounds across all visible points.
        bool hasBounds = false;
        int64 xMin = 0;
        int64 xMax = 0;
        int64 yMin = 0;
        int64 yMax = 0;

        for (uint i = 0; i < data.pbSteps.Length; i++) {
            PbStep@ step = data.pbSteps[i];
            int64 x = PointX(step.at, step.runNo, step.finNo);
            if (!hasBounds) {
                xMin = xMax = x;
                yMin = yMax = step.ms;
                hasBounds = true;
            } else {
                if (x < xMin) xMin = x;
                if (x > xMax) xMax = x;
                if (step.ms < yMin) yMin = step.ms;
                if (step.ms > yMax) yMax = step.ms;
            }
        }
        for (uint i = 0; i < data.finishes.Length; i++) {
            FinishPoint@ f = data.finishes[i];
            int64 x = PointX(f.at, f.runNo, f.finNo);
            if (!hasBounds) {
                xMin = xMax = x;
                yMin = yMax = f.finishMs;
                hasBounds = true;
            } else {
                if (x < xMin) xMin = x;
                if (x > xMax) xMax = x;
                if (f.finishMs < yMin) yMin = f.finishMs;
                if (f.finishMs > yMax) yMax = f.finishMs;
            }
            if (showNoRespawn && f.respawns > 0 && f.noRespawnMs > 0) {
                if (f.noRespawnMs < yMin) yMin = f.noRespawnMs;
                if (f.noRespawnMs > yMax) yMax = f.noRespawnMs;
            }
        }

        // Extend the PB step line to the latest run/finish/date like the viewer.
        int64 extendTo = xMax;
        if (xAxis == OverviewXAxis::Run && data.totalRuns > extendTo)
            extendTo = data.totalRuns;
        else if (xAxis == OverviewXAxis::Finish && data.totalFinishes > extendTo)
            extendTo = data.totalFinishes;
        if (extendTo > xMax)
            xMax = extendTo;

        double rawXSpan = double(xMax - xMin);
        double xPad = xAxis == OverviewXAxis::Date
            ? (rawXSpan > 0.0 ? rawXSpan * 0.04 : 60.0)
            : (rawXSpan * 0.04 > 0.5 ? rawXSpan * 0.04 : 0.5);
        double xLo = double(xMin) - xPad;
        double xHi = double(xMax) + xPad;

        double rawYSpan = double(yMax - yMin);
        double yPad = rawYSpan > 0.0
            ? (rawYSpan * 0.10 > 200.0 ? rawYSpan * 0.10 : 200.0)
            : 1000.0;
        double yLo = double(yMin) - yPad;
        if (yLo < 0.0)
            yLo = 0.0;
        double yHi = double(yMax) + yPad;

        float padLeft = Math::Max(68.0f * s, UI::MeasureString(Fmt::Race(RoundInt64(yHi))).x + 14.0f * s);
        float padRight = 16.0f * s;
        float padTop = 14.0f * s;
        float padBottom = 24.0f * s;
        float plotX = origin.x + padLeft;
        float plotY = origin.y + padTop;
        float plotW = Math::Max(40.0f * s, width - padLeft - padRight);
        float plotH = Math::Max(40.0f * s, height - padTop - padBottom);

        // Horizontal gridlines and Y-axis time labels (faster times at the bottom).
        const int Y_TICKS = 4;
        for (int i = 0; i <= Y_TICKS; i++) {
            float frac = float(i) / float(Y_TICKS);
            float py = plotY + plotH * (1.0f - frac);
            int64 valMs = RoundInt64(yLo + (yHi - yLo) * double(frac));
            dl.AddLine(vec2(plotX, py), vec2(plotX + plotW, py), COL_GRID, 1.0f);
            string label = Fmt::Race(valMs);
            vec2 sz = UI::MeasureString(label);
            dl.AddText(vec2(plotX - 8.0f * s - sz.x, py - sz.y * 0.5f), COL_AXIS, label);
        }

        // X-axis tick labels.
        int xTicks = 4;
        if (xAxis != OverviewXAxis::Date && xMax - xMin < xTicks)
            xTicks = xMax > xMin ? int(xMax - xMin) : 1;
        string lastXLabel = "";
        float lastXRight = -1e9f;
        for (int i = 0; i <= xTicks; i++) {
            double val = xMax == xMin
                ? double(xMin)
                : double(xMin) + double(xMax - xMin) * (double(i) / double(xTicks));
            string label = FormatXTick(val, rawXSpan);
            if (label == lastXLabel)
                continue;
            float px = plotX + float((val - xLo) / (xHi - xLo)) * plotW;
            vec2 sz = UI::MeasureString(label);
            float tx = Math::Clamp(px - sz.x * 0.5f, origin.x + 4.0f * s, origin.x + width - sz.x - 4.0f * s);
            if (tx < lastXRight + 6.0f * s)
                continue;
            lastXLabel = label;
            lastXRight = tx + sz.x;
            dl.AddLine(vec2(px, plotY + plotH), vec2(px, plotY + plotH + 4.0f * s), COL_BORDER, 1.0f);
            dl.AddText(vec2(tx, plotY + plotH + 5.0f * s), COL_AXIS, label);
        }

        // PB step line.
        if (data.pbSteps.Length > 0) {
            float prevPx = 0.0f;
            float prevPy = 0.0f;
            for (uint i = 0; i < data.pbSteps.Length; i++) {
                PbStep@ step = data.pbSteps[i];
                double sx = double(PointX(step.at, step.runNo, step.finNo));
                float px = plotX + float((sx - xLo) / (xHi - xLo)) * plotW;
                float py = plotY + plotH * (1.0f - float((double(step.ms) - yLo) / (yHi - yLo)));
                if (i > 0) {
                    dl.AddLine(vec2(prevPx, prevPy), vec2(px, prevPy), COL_PB, 2.0f * s);
                    dl.AddLine(vec2(px, prevPy), vec2(px, py), COL_PB, 2.0f * s);
                }
                prevPx = px;
                prevPy = py;
            }
            float endPx = plotX + float((double(extendTo) - xLo) / (xHi - xLo)) * plotW;
            if (endPx > prevPx)
                dl.AddLine(vec2(prevPx, prevPy), vec2(endPx, prevPy), COL_PB, 2.0f * s);

            // Mark the initial game PB point if present.
            if (data.pbSteps[0].fromGame) {
                PbStep@ first = data.pbSteps[0];
                double sx = double(PointX(first.at, first.runNo, first.finNo));
                float px = plotX + float((sx - xLo) / (xHi - xLo)) * plotW;
                float py = plotY + plotH * (1.0f - float((double(first.ms) - yLo) / (yHi - yLo)));
                dl.AddCircleFilled(vec2(px, py), 3.5f * s, COL_PB, 12);
            }
        }

        // Finishes and no-respawn markers + hover hit-testing.
        vec2 mouse = UI::GetMousePos();
        float bestDist2 = (16.0f * s) * (16.0f * s);
        int hitFin = -1;
        bool hitGamePb = false;
        vec2 hitPos;

        if (hovered && data.pbSteps.Length > 0 && data.pbSteps[0].fromGame) {
            PbStep@ first = data.pbSteps[0];
            double sx = double(PointX(first.at, first.runNo, first.finNo));
            float px = plotX + float((sx - xLo) / (xHi - xLo)) * plotW;
            float py = plotY + plotH * (1.0f - float((double(first.ms) - yLo) / (yHi - yLo)));
            float dx = mouse.x - px;
            float dy = mouse.y - py;
            float d2 = dx * dx + dy * dy;
            if (d2 < bestDist2) {
                bestDist2 = d2;
                hitGamePb = true;
                hitPos = vec2(px, py);
            }
        }

        for (uint i = 0; i < data.finishes.Length; i++) {
            FinishPoint@ f = data.finishes[i];
            double sx = double(PointX(f.at, f.runNo, f.finNo));
            float px = plotX + float((sx - xLo) / (xHi - xLo)) * plotW;
            float fy = plotY + plotH * (1.0f - float((double(f.finishMs) - yLo) / (yHi - yLo)));

            if (showNoRespawn && f.respawns > 0 && f.noRespawnMs > 0) {
                float nry = plotY + plotH * (1.0f - float((double(f.noRespawnMs) - yLo) / (yHi - yLo)));
                dl.AddLine(vec2(px, fy), vec2(px, nry), COL_LINK, 1.0f);
                DrawUpTriangle(dl, vec2(px, nry), 4.2f * s, COL_NORESP);
                if (hovered) {
                    float dx = mouse.x - px;
                    float dy = mouse.y - nry;
                    float d2 = dx * dx + dy * dy;
                    if (d2 < bestDist2) {
                        bestDist2 = d2;
                        hitFin = int(i);
                        hitGamePb = false;
                        hitPos = vec2(px, nry);
                    }
                }
            }

            dl.AddCircleFilled(vec2(px, fy), 3.5f * s, f.isPb ? COL_PB : COL_FIN, 12);
            if (hovered) {
                float dx = mouse.x - px;
                float dy = mouse.y - fy;
                float d2 = dx * dx + dy * dy;
                if (d2 < bestDist2) {
                    bestDist2 = d2;
                    hitFin = int(i);
                    hitGamePb = false;
                    hitPos = vec2(px, fy);
                }
            }
        }

        if (hitFin >= 0) {
            dl.AddCircle(hitPos, 6.5f * s, COL_HOVER, 16, 1.5f * s);
            FinishPoint@ f = data.finishes[uint(hitFin)];
            UI::BeginTooltip();
            string header = "Run " + f.runNo + "  |  Finish " + f.finNo + (f.isPb ? "  (PB)" : "");
            UI::Text(header);
            if (f.at > 0)
                UI::TextDisabled(Time::FormatString("%Y-%m-%d %H:%M", f.at));
            UI::Text("Finish: " + Fmt::Race(f.finishMs));
            if (f.noRespawnMs > 0) {
                if (f.respawns > 0) {
                    int64 lost = f.finishMs - f.noRespawnMs;
                    UI::Text("No-respawn: " + Fmt::Race(f.noRespawnMs)
                        + "  (-" + Fmt::Race(lost) + ", " + f.respawns + " resp)");
                } else {
                    UI::Text("No-respawn: " + Fmt::Race(f.noRespawnMs) + "  (clean)");
                }
            }
            UI::EndTooltip();
        } else if (hitGamePb) {
            dl.AddCircle(hitPos, 6.5f * s, COL_HOVER, 16, 1.5f * s);
            PbStep@ first = data.pbSteps[0];
            UI::BeginTooltip();
            UI::Text("Game PB at first visit");
            if (first.at > 0)
                UI::TextDisabled(Time::FormatString("%Y-%m-%d %H:%M", first.at));
            UI::Text("Time: " + Fmt::Race(first.ms));
            UI::EndTooltip();
        }
    }

    void DrawCpBarChart(const string &in id, const string &in title, const string &in unitLabel,
                        const array<int64> &in counts, const vec4 &in barColor)
    {
        float s = UI::GetScale();
        int64 total = 0;
        int64 maxVal = 0;
        for (uint i = 0; i < counts.Length; i++) {
            total += counts[i];
            if (counts[i] > maxVal)
                maxVal = counts[i];
        }

        UI::Text(title + (total > 0 ? " (" + total + ")" : ""));
        if (counts.Length == 0 || maxVal == 0) {
            UI::TextDisabled("No data.");
            return;
        }

        float width = Math::Max(180.0f * s, UI::GetContentRegionAvail().x);
        float height = 180.0f * s;
        vec2 origin = UI::GetCursorScreenPos();
        UI::DrawList@ dl = UI::GetWindowDrawList();
        UI::InvisibleButton(id, vec2(width, height));
        bool hovered = UI::IsItemHovered();

        FillRect(dl, origin.x, origin.y, width, height, COL_BG);
        StrokeRect(dl, origin.x, origin.y, width, height, COL_BORDER);

        float padLeft = Math::Max(36.0f * s, UI::MeasureString("" + maxVal).x + 12.0f * s);
        float padRight = 10.0f * s;
        float padTop = 12.0f * s;
        float padBottom = 24.0f * s;
        float plotX = origin.x + padLeft;
        float plotY = origin.y + padTop;
        float plotW = Math::Max(40.0f * s, width - padLeft - padRight);
        float plotH = Math::Max(40.0f * s, height - padTop - padBottom);

        // Y-axis gridlines (0, 50%, 100%, or just 0 and 1 when max is 1).
        int yTicks = maxVal >= 2 ? 2 : 1;
        for (int i = 0; i <= yTicks; i++) {
            float frac = float(i) / float(yTicks);
            float py = plotY + plotH * (1.0f - frac);
            int64 val = RoundInt64(double(maxVal) * double(frac));
            dl.AddLine(vec2(plotX, py), vec2(plotX + plotW, py), COL_GRID, 1.0f);
            string label = "" + val;
            vec2 sz = UI::MeasureString(label);
            dl.AddText(vec2(plotX - 6.0f * s - sz.x, py - sz.y * 0.5f), COL_AXIS, label);
        }

        float band = plotW / float(counts.Length);
        float barW = Math::Clamp(band * 0.70f, 2.0f * s, 28.0f * s);

        vec2 mouse = UI::GetMousePos();
        int hoveredCp = -1;
        if (hovered && mouse.x >= plotX && mouse.x < plotX + plotW && mouse.y >= plotY && mouse.y <= plotY + plotH) {
            hoveredCp = int((mouse.x - plotX) / band);
            if (hoveredCp < 0 || hoveredCp >= int(counts.Length))
                hoveredCp = -1;
        }

        vec4 hiColor = vec4(
            Math::Min(1.0f, barColor.x + 0.16f),
            Math::Min(1.0f, barColor.y + 0.16f),
            Math::Min(1.0f, barColor.z + 0.16f),
            1.0f);

        float lastLabelRight = -1e9f;
        for (uint i = 0; i < counts.Length; i++) {
            float cx = plotX + band * (float(i) + 0.5f);
            if (counts[i] > 0) {
                float barH = Math::Max(2.0f * s, plotH * float(double(counts[i]) / double(maxVal)));
                float bx = cx - barW * 0.5f;
                float by = plotY + plotH - barH;
                FillRect(dl, bx, by, barW, barH, int(i) == hoveredCp ? hiColor : barColor);
            }
            string cpLabel = "" + i;
            vec2 sz = UI::MeasureString(cpLabel);
            float tx = Math::Clamp(cx - sz.x * 0.5f, origin.x + 2.0f * s, origin.x + width - sz.x - 2.0f * s);
            if (tx >= lastLabelRight + 4.0f * s) {
                dl.AddText(vec2(tx, plotY + plotH + 5.0f * s), COL_AXIS, cpLabel);
                lastLabelRight = tx + sz.x;
            }
        }

        if (hoveredCp >= 0) {
            int64 n = counts[uint(hoveredCp)];
            float pct = total > 0 ? float(double(n) * 100.0 / double(total)) : 0.0f;
            UI::BeginTooltip();
            UI::Text("CP " + hoveredCp);
            UI::Text("" + n + " " + unitLabel + " (" + Text::Format("%.1f%%", pct) + ")");
            UI::EndTooltip();
        }
    }

    void Render()
    {
        if (!open || !g_map.active || !S_Enabled)
            return;

        if (dirty || data.uid != g_map.meta.uid) {
            Db::LoadOverview(g_map.meta.uid, data);
            data.uid = g_map.meta.uid;  // Set after a failed load too, so it does not retry every frame.
            dirty = false;
        }

        UI::SetNextWindowSize(760, 600, UI::Cond::FirstUseEver);
        if (UI::Begin("Stats++ Overview", open, UI::WindowFlags::NoCollapse)) {
            DrawSummary();
            UI::Separator();
            DrawPbSection();
            UI::Dummy(vec2(0.0f, 0.0f));

            float s = UI::GetScale();
            if (UI::GetContentRegionAvail().x >= 500.0f * s) {
                if (UI::BeginTable("##overview_cp_charts", 2, UI::TableFlags::SizingStretchSame)) {
                    UI::TableNextRow();
                    UI::TableNextColumn();
                    DrawCpBarChart("##overview_resets", "Resets by highest CP", "resets", data.resetsByCp, COL_PB);
                    UI::TableNextColumn();
                    DrawCpBarChart("##overview_respawns", "Respawns by CP", "respawns", data.respawnsByCp, COL_FIN);
                    UI::EndTable();
                }
            } else {
                DrawCpBarChart("##overview_resets", "Resets by highest CP", "resets", data.resetsByCp, COL_PB);
                UI::Dummy(vec2(0.0f, 0.0f));
                DrawCpBarChart("##overview_respawns", "Respawns by CP", "respawns", data.respawnsByCp, COL_FIN);
            }
        }
        UI::End();
    }
}
