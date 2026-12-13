pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Caelestia
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.controls
import qs.services

Item {
    id: root

    required property PopoutState popouts

    property var monitors: []
    property string selectedName: ""
    property bool modesExpanded: false
    property bool autoSaved: false
    property list<string> deferredLuaCalls: []
    readonly property string profileScript: `${Quickshell.env("HOME")}/.config/caelestia/scripts/display-profiles.py`
    property bool arrangeMode: false
    property var draftPositions: ({})
    property string draggingMonitor: ""
    property bool hasArrangeChanges: false
    property real arrangeScale: 0.06
    property real arrangeOriginX: 0
    property real arrangeOriginY: 0
    property real arrangeBoundsMinX: 0
    property real arrangeBoundsMinY: 0
    property real sliderBrightness: 1.0
    property bool draggingBrightness: false
    property int pendingBrightnessPct: -1
    property int lastSentBrightnessPct: -1
    property string pendingBrightnessTarget: ""
    property string pendingBrightnessBus: ""

    readonly property bool isBuiltInSelected: !!(selectedMonitor?.name?.startsWith("eDP"))
    readonly property real minBrightness: 0.01
    readonly property string selectedDdcBus: {
        if (!selectedMonitor || isBuiltInSelected)
            return "";
        return Brightness.ddcMonitorMap?.[selectedMonitor.name]?.busNum ?? "";
    }

    readonly property var selectedMonitor: {
        if (!monitors || monitors.length === 0)
            return null;
        return monitors.find(m => m.name === selectedName) ?? monitors.find(m => !m.disabled) ?? monitors[0];
    }

    readonly property var enabledMonitors: (monitors || []).filter(m => !m.disabled)

    readonly property var primaryMonitor: {
        if (!monitors || monitors.length === 0)
            return null;
        return monitors.find(m => m.name.startsWith("eDP")) ?? monitors.find(m => !m.disabled) ?? monitors[0];
    }

    readonly property var secondaryMonitor: {
        if (!monitors || monitors.length < 2 || !primaryMonitor)
            return null;
        return monitors.find(m => m.name !== primaryMonitor.name) ?? null;
    }

    readonly property var brightnessMonitor: selectedMonitor ? Brightness.getMonitor(selectedMonitor.name) : null
    readonly property bool hasBrightness: {
        if (!brightnessMonitor || selectedMonitor?.disabled)
            return false;
        if (selectedMonitor.name.startsWith("eDP"))
            return true;
        return !!(Brightness.ddcMonitorMap && Brightness.ddcMonitorMap[selectedMonitor.name]);
    }

    readonly property var uniqueModes: {
        const m = selectedMonitor;
        if (!m || !m.availableModes)
            return [];
        const seen = new Set();
        const out = [];
        for (const raw of m.availableModes) {
            const match = /^(\d+)x(\d+)@([\d.]+)Hz$/i.exec(raw);
            if (!match)
                continue;
            const w = parseInt(match[1], 10);
            const h = parseInt(match[2], 10);
            const hz = parseFloat(match[3]);
            const key = `${w}x${h}@${Math.round(hz)}`;
            if (seen.has(key))
                continue;
            seen.add(key);
            out.push({
                raw: raw,
                spec: `${w}x${h}@${hz.toFixed(2)}`,
                label: `${w}×${h} · ${Math.round(hz)} Hz`,
                shortLabel: `${w}×${h}@${Math.round(hz)}Hz`,
                pixels: w * h,
                hz: hz
            });
        }
        out.sort((a, b) => (b.pixels - a.pixels) || (b.hz - a.hz));
        return out;
    }

    readonly property int currentModeIndex: {
        const m = selectedMonitor;
        if (!m || uniqueModes.length === 0)
            return -1;
        const targetW = m.width;
        const targetH = m.height;
        const targetHz = Math.round(m.refreshRate || 60);
        let best = -1;
        let bestDiff = 9999;
        for (let i = 0; i < uniqueModes.length; i++) {
            const item = uniqueModes[i];
            if (item.raw.startsWith(`${targetW}x${targetH}@`)) {
                const diff = Math.abs(Math.round(item.hz) - targetHz);
                if (diff < bestDiff) {
                    bestDiff = diff;
                    best = i;
                }
            }
        }
        return best;
    }

    readonly property string activeDisplayMode: {
        if (!primaryMonitor || !secondaryMonitor)
            return "";
        if (secondaryMonitor.disabled)
            return "laptop";
        if (primaryMonitor.disabled)
            return "external";
        if (secondaryMonitor.mirrorOf && secondaryMonitor.mirrorOf !== "none")
            return "mirror";
        return "extend";
    }

    readonly property list<real> scalePresets: [1, 1.25, 1.5, 1.75, 2]
    readonly property var rotationPresets: [
        { transform: 0, chin: "bottom" },
        { transform: 1, chin: "left" },
        { transform: 2, chin: "top" },
        { transform: 3, chin: "right" }
    ]

    implicitWidth: 396
    implicitHeight: layout.implicitHeight + Tokens.padding.medium * 2

    function logicalWidth(m: var): real {
        if (!m)
            return 1920;
        const swapped = (m.transform % 2) === 1;
        const raw = swapped ? m.height : m.width;
        return Math.max(1, raw / (m.scale || 1));
    }

    function logicalHeight(m: var): real {
        if (!m)
            return 1080;
        const swapped = (m.transform % 2) === 1;
        const raw = swapped ? m.width : m.height;
        return Math.max(1, raw / (m.scale || 1));
    }

    function displayTitle(m: var): string {
        if (!m)
            return "";
        if (m.name.startsWith("eDP"))
            return "Built-in Display";
        if (m.model && m.model.length > 0 && m.model !== m.name)
            return m.make && m.make.length > 0 ? `${m.make} ${m.model}` : m.model;
        return m.description || m.name;
    }

    function refreshMonitors(): void {
        if (monitorQuery.running)
            return;
        monitorQuery.running = true;
    }

    function formatMonitorLua(spec: var): string {
        const parts = [`output = "${spec.output}"`];
        if (spec.disabled) {
            parts.push("disabled = true");
        } else {
            parts.push("disabled = false");
            if (spec.mode)
                parts.push(`mode = "${spec.mode}"`);
            if (spec.position)
                parts.push(`position = "${spec.position}"`);
            if (spec.scale !== undefined)
                parts.push(`scale = ${spec.scale}`);
            parts.push(`transform = ${spec.transform ?? 0}`);
            if (spec.mirror && spec.mirror !== "none")
                parts.push(`mirror = "${spec.mirror}"`);
            if (spec.vrr !== undefined)
                parts.push(`vrr = ${spec.vrr ? 1 : 0}`);
        }
        return `hl.monitor({ ${parts.join(", ")} })`;
    }

    function applyLuaBatch(luaCalls: list<string>, unmirrorOutputs: list<string>): void {
        if (unmirrorOutputs && unmirrorOutputs.length > 0) {
            // Workaround for Hyprland 0.57 bug: passing mirror="" fails to re-publish wl_output.
            // Briefly disabling then re-enabling cleanly drops mirror and restores wl_output for Quickshell.
            const disableCalls = unmirrorOutputs.map(name => `hl.monitor({ output = "${name}", disabled = true })`);
            deferredLuaCalls = luaCalls;
            applyProc.command = ["hyprctl", "eval", disableCalls.join("; ")];
            applyProc.running = true;
            return;
        }
        deferredLuaCalls = [];
        const code = luaCalls.join("; ");
        applyProc.command = ["hyprctl", "eval", code];
        applyProc.running = true;
    }

    function currentlyMirroredOutputs(targetNames: list<string>): list<string> {
        const out = [];
        for (const m of monitors) {
            if (targetNames.includes(m.name) && m.mirrorOf && m.mirrorOf !== "none")
                out.push(m.name);
        }
        return out;
    }

    function buildSpecForMonitor(m: var, overrides: var): var {
        const o = overrides || {};
        const disabled = o.disabled !== undefined ? o.disabled : !!m.disabled;
        const defaultMode = (m.width > 0 && m.height > 0)
            ? `${m.width}x${m.height}@${(m.refreshRate || 60).toFixed(2)}`
            : "preferred";
        const mode = o.mode !== undefined ? o.mode : defaultMode;
        const position = o.position !== undefined ? o.position : `${m.x}x${m.y}`;
        const scale = o.scale !== undefined ? o.scale : (m.scale || 1);
        const transform = o.transform !== undefined ? o.transform : (m.transform || 0);
        const mirror = o.mirror !== undefined ? o.mirror : (m.mirrorOf || "none");
        const vrr = o.vrr !== undefined ? o.vrr : !!m.vrr;
        return {
            output: m.name,
            disabled: disabled,
            mode: mode,
            position: position,
            scale: scale,
            transform: transform,
            mirror: mirror,
            vrr: vrr
        };
    }

    function specLogicalSize(spec: var, fallbackMon: var): var {
        let w = fallbackMon?.width ?? 1920;
        let h = fallbackMon?.height ?? 1080;
        if (spec.mode) {
            const match = /^(\d+)x(\d+)/.exec(spec.mode);
            if (match) {
                w = parseInt(match[1], 10);
                h = parseInt(match[2], 10);
            }
        }
        const t = spec.transform ?? 0;
        const sc = Math.max(0.25, spec.scale ?? 1);
        const swapped = (t % 2) === 1;
        return {
            w: Math.round((swapped ? h : w) / sc),
            h: Math.round((swapped ? w : h) / sc)
        };
    }

    function updateSelected(overrides: var): void {
        const m = selectedMonitor;
        if (!m)
            return;
        const spec = buildSpecForMonitor(m, overrides);
        const calls = [formatMonitorLua(spec)];

        // Auto-reflow adjacent enabled non-mirrored monitors so scale/mode/rotation/re-enable never overlaps
        const isMirrored = !!(spec.mirror && spec.mirror !== "none");
        if (!spec.disabled && !isMirrored) {
            const oldW = Math.round(logicalWidth(m));
            const oldH = Math.round(logicalHeight(m));
            const nextSize = specLogicalSize(spec, m);
            const newW = nextSize.w;
            const newH = nextSize.h;
            const mx = Math.round(m.x);
            const my = Math.round(m.y);

            for (const o of enabledMonitors) {
                if (o.name === m.name)
                    continue;
                if (o.mirrorOf && o.mirrorOf !== "none")
                    continue;

                const oW = Math.round(logicalWidth(o));
                const oH = Math.round(logicalHeight(o));
                let nx = Math.round(o.x);
                let ny = Math.round(o.y);
                let moved = false;

                if (oldW !== newW && Math.abs(nx - (mx + oldW)) <= 4) {
                    nx = mx + newW;
                    moved = true;
                } else if (oldW !== newW && Math.abs((nx + oW) - mx) <= 4) {
                    nx = mx - oW;
                    moved = true;
                }
                if (oldH !== newH && Math.abs(ny - (my + oldH)) <= 4) {
                    ny = my + newH;
                    moved = true;
                } else if (oldH !== newH && Math.abs((ny + oH) - my) <= 4) {
                    ny = my - oH;
                    moved = true;
                }

                // Final safety check: if still overlapping, push cleanly to right edge
                if (boxesOverlap(mx, my, newW, newH, nx, ny, oW, oH)) {
                    nx = mx + newW;
                    moved = true;
                }

                if (moved) {
                    // Normalize if shifted negative
                    if (nx < 0 || ny < 0) {
                        const shiftX = nx < 0 ? -nx : 0;
                        const shiftY = ny < 0 ? -ny : 0;
                        calls[0] = formatMonitorLua(buildSpecForMonitor(m, Object.assign({}, overrides || {}, {
                            position: `${mx + shiftX}x${my + shiftY}`
                        })));
                        nx += shiftX;
                        ny += shiftY;
                    }
                    calls.push(formatMonitorLua(buildSpecForMonitor(o, {
                        disabled: false,
                        position: `${nx}x${ny}`,
                        mirror: "none"
                    })));
                }
            }
        }

        applyLuaBatch(calls, (!spec.disabled && !isMirrored) ? currentlyMirroredOutputs([m.name]) : []);
    }

    function applyDisplayMode(preset: string): void {
        if (!primaryMonitor || !secondaryMonitor)
            return;

        const p = primaryMonitor;
        const s = secondaryMonitor;
        const pW = Math.round(logicalWidth(p));

        if (preset === "laptop") {
            applyLuaBatch([
                formatMonitorLua(buildSpecForMonitor(p, { disabled: false, position: "0x0", mirror: "none" })),
                formatMonitorLua(buildSpecForMonitor(s, { disabled: true }))
            ], []);
        } else if (preset === "external") {
            applyLuaBatch([
                formatMonitorLua(buildSpecForMonitor(s, { disabled: false, position: "0x0", mirror: "none" })),
                formatMonitorLua(buildSpecForMonitor(p, { disabled: true }))
            ], currentlyMirroredOutputs([s.name]));
        } else if (preset === "mirror") {
            applyLuaBatch([
                formatMonitorLua(buildSpecForMonitor(p, { disabled: false, position: "0x0", mirror: "none" })),
                formatMonitorLua(buildSpecForMonitor(s, { disabled: false, position: "auto", mirror: p.name }))
            ], []);
        } else if (preset === "extend") {
            applyLuaBatch([
                formatMonitorLua(buildSpecForMonitor(p, { disabled: false, position: "0x0", mirror: "none" })),
                formatMonitorLua(buildSpecForMonitor(s, { disabled: false, position: `${pW}x0`, mirror: "none" }))
            ], currentlyMirroredOutputs([p.name, s.name]));
        }
    }

    function enterArrangeMode(): void {
        const list = enabledMonitors;
        if (list.length < 2)
            return;
        const drafts = {};
        let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
        let maxW = 0, maxH = 0;
        for (const m of list) {
            const w = logicalWidth(m);
            const h = logicalHeight(m);
            drafts[m.name] = { x: Math.round(m.x), y: Math.round(m.y) };
            minX = Math.min(minX, m.x);
            minY = Math.min(minY, m.y);
            maxX = Math.max(maxX, m.x + w);
            maxY = Math.max(maxY, m.y + h);
            maxW = Math.max(maxW, w);
            maxH = Math.max(maxH, h);
        }
        draftPositions = drafts;
        hasArrangeChanges = false;
        draggingMonitor = "";

        // Freeze a spacious coordinate frame so monitors can be dragged above/below/left/right without canvas rescaling
        const spanW = Math.max(1, (maxX - minX) + maxW * 0.85);
        const spanH = Math.max(1, (maxY - minY) + maxH * 1.15);
        const canvasW = Math.max(260, previewCard.width - 20);
        const canvasH = 192;
        arrangeScale = Math.min(canvasW / spanW, canvasH / spanH);

        const contentW = (maxX - minX) * arrangeScale;
        const contentH = (maxY - minY) * arrangeScale;
        arrangeBoundsMinX = minX;
        arrangeBoundsMinY = minY;
        arrangeOriginX = (previewCard.width - contentW) / 2;
        arrangeOriginY = (212 - contentH) / 2;
        arrangeMode = true;
        modesExpanded = false;
    }

    function cancelArrangeMode(): void {
        arrangeMode = false;
        draggingMonitor = "";
        hasArrangeChanges = false;
        draftPositions = ({});
    }

    function monitorDraftPos(m: var): var {
        if (arrangeMode && draftPositions && draftPositions[m.name])
            return draftPositions[m.name];
        return { x: Math.round(m.x), y: Math.round(m.y) };
    }

    function boxesOverlap(ax: real, ay: real, aw: real, ah: real, bx: real, by: real, bw: real, bh: real): bool {
        return ax < bx + bw - 1 && ax + aw > bx + 1 && ay < by + bh - 1 && ay + ah > by + 1;
    }

    function snapMonitorPosition(monName: string, candX: real, candY: real, enforceFlush: bool): var {
        const mon = enabledMonitors.find(m => m.name === monName);
        if (!mon)
            return { x: Math.round(candX), y: Math.round(candY) };
        const wA = logicalWidth(mon);
        const hA = logicalHeight(mon);
        const others = enabledMonitors.filter(m => m.name !== monName).map(m => {
            const p = monitorDraftPos(m);
            return { name: m.name, x: p.x, y: p.y, w: logicalWidth(m), h: logicalHeight(m) };
        });
        if (others.length === 0)
            return { x: Math.round(candX), y: Math.round(candY) };

        const snapDist = Math.max(120, Math.round(16 / Math.max(0.01, arrangeScale)));

        let bestX = candX;
        let bestXDist = snapDist;
        let bestY = candY;
        let bestYDist = snapDist;

        for (const b of others) {
            const xCandidates = [
                b.x + b.w,                   // A left flush with B right
                b.x - wA,                    // A right flush with B left
                b.x,                         // left aligned
                b.x + b.w - wA,              // right aligned
                b.x + (b.w - wA) / 2         // center X aligned
            ];
            for (const cx of xCandidates) {
                const d = Math.abs(candX - cx);
                if (d < bestXDist) {
                    bestXDist = d;
                    bestX = cx;
                }
            }

            const yCandidates = [
                b.y + b.h,                   // A top flush with B bottom
                b.y - hA,                    // A bottom flush with B top
                b.y,                         // top aligned
                b.y + b.h - hA,              // bottom aligned
                b.y + (b.h - hA) / 2         // center Y aligned
            ];
            for (const cy of yCandidates) {
                const d = Math.abs(candY - cy);
                if (d < bestYDist) {
                    bestYDist = d;
                    bestY = cy;
                }
            }
        }

        let rx = Math.round(bestX);
        let ry = Math.round(bestY);

        if (!enforceFlush)
            return { x: rx, y: ry };

        // On release: ensure zero overlaps and flush adjacency to at least one other monitor
        let overlapping = false;
        let touching = false;
        for (const b of others) {
            if (boxesOverlap(rx, ry, wA, hA, b.x, b.y, b.w, b.h))
                overlapping = true;
            const touchX = (Math.abs(rx - (b.x + b.w)) <= 2 || Math.abs((rx + wA) - b.x) <= 2) && (ry < b.y + b.h - 10 && ry + hA > b.y + 10);
            const touchY = (Math.abs(ry - (b.y + b.h)) <= 2 || Math.abs((ry + hA) - b.y) <= 2) && (rx < b.x + b.w - 10 && rx + wA > b.x + 10);
            if (touchX || touchY)
                touching = true;
        }

        if (!overlapping && touching)
            return { x: rx, y: ry };

        // Project onto the nearest non-overlapping flush side of any stationary monitor
        let bestPos = null;
        let bestScore = Infinity;

        for (const b of others) {
            const minOverlapY = Math.min(hA, b.h) * 0.25;
            const minOverlapX = Math.min(wA, b.w) * 0.25;
            const clampedY = Math.max(b.y - hA + minOverlapY, Math.min(b.y + b.h - minOverlapY, ry));
            const clampedX = Math.max(b.x - wA + minOverlapX, Math.min(b.x + b.w - minOverlapX, rx));

            const sides = [
                { x: Math.round(b.x + b.w), y: Math.round(clampedY) },  // right of B
                { x: Math.round(b.x - wA),  y: Math.round(clampedY) },  // left of B
                { x: Math.round(clampedX),  y: Math.round(b.y - hA) },  // above B
                { x: Math.round(clampedX),  y: Math.round(b.y + b.h) }  // below B
            ];

            for (const c of sides) {
                // Re-snap alignment along the free axis
                let sx = c.x;
                let sy = c.y;
                if (sx === Math.round(b.x + b.w) || sx === Math.round(b.x - wA)) {
                    for (const ay of [b.y, b.y + b.h - hA, b.y + (b.h - hA) / 2]) {
                        if (Math.abs(sy - ay) < snapDist) {
                            sy = Math.round(ay);
                            break;
                        }
                    }
                } else {
                    for (const ax of [b.x, b.x + b.w - wA, b.x + (b.w - wA) / 2]) {
                        if (Math.abs(sx - ax) < snapDist) {
                            sx = Math.round(ax);
                            break;
                        }
                    }
                }

                let collides = false;
                for (const other of others) {
                    if (boxesOverlap(sx, sy, wA, hA, other.x, other.y, other.w, other.h)) {
                        collides = true;
                        break;
                    }
                }
                if (collides)
                    continue;

                const dist = Math.hypot(sx - candX, sy - candY);
                if (dist < bestScore) {
                    bestScore = dist;
                    bestPos = { x: sx, y: sy };
                }
            }
        }

        return bestPos ?? { x: rx, y: ry };
    }

    function updateDraftPosition(monName: string, nx: int, ny: int): void {
        const next = Object.assign({}, draftPositions);
        next[monName] = { x: nx, y: ny };
        draftPositions = next;
        hasArrangeChanges = true;
    }

    function applyArrangeMode(): void {
        const list = enabledMonitors;
        if (list.length === 0) {
            cancelArrangeMode();
            return;
        }
        let minX = Infinity, minY = Infinity;
        for (const m of list) {
            const p = monitorDraftPos(m);
            minX = Math.min(minX, p.x);
            minY = Math.min(minY, p.y);
        }
        const calls = [];
        for (const m of list) {
            const p = monitorDraftPos(m);
            const nx = Math.round(p.x - minX);
            const ny = Math.round(p.y - minY);
            calls.push(formatMonitorLua(buildSpecForMonitor(m, {
                disabled: false,
                position: `${nx}x${ny}`,
                mirror: "none"
            })));
        }
        arrangeMode = false;
        draggingMonitor = "";
        hasArrangeChanges = false;
        draftPositions = ({});
        applyLuaBatch(calls, currentlyMirroredOutputs(list.map(m => m.name)));
        Toaster.toast("Arrangement applied", "Remembered automatically for this display setup", "open_with");
    }

    function resetLayout(): void {
        arrangeMode = false;
        draggingMonitor = "";
        hasArrangeChanges = false;
        draftPositions = ({});
        autoSaveTimer.stop();
        resetProc.command = [profileScript, "reset"];
        resetProc.running = true;
    }

    function syncSliderFromMonitor(): void {
        if (draggingBrightness || brightnessProc.running || brightnessThrottle.running)
            return;
        if (brightnessMonitor) {
            const clamped = Math.max(minBrightness, Math.min(1.0, brightnessMonitor.brightness));
            sliderBrightness = clamped;
        }
    }

    function commitBrightness(rawVal: real, immediate: bool): void {
        if (!selectedMonitor || !hasBrightness)
            return;
        const clamped = Math.max(minBrightness, Math.min(1.0, rawVal));
        sliderBrightness = clamped;
        const pct = Math.round(clamped * 100);
        if (brightnessMonitor)
            brightnessMonitor.brightness = clamped;

        pendingBrightnessPct = pct;
        pendingBrightnessTarget = selectedMonitor.name;
        pendingBrightnessBus = selectedDdcBus;

        if (isBuiltInSelected) {
            flushBrightness();
        } else if (immediate) {
            brightnessThrottle.stop();
            flushBrightness();
        } else if (!brightnessThrottle.running && !brightnessProc.running) {
            flushBrightness();
        } else if (!brightnessThrottle.running) {
            brightnessThrottle.restart();
        }
    }

    function flushBrightness(): void {
        if (brightnessProc.running || pendingBrightnessPct < 0)
            return;
        const pct = pendingBrightnessPct;
        const target = pendingBrightnessTarget;
        const bus = pendingBrightnessBus;
        if (pct === lastSentBrightnessPct && target === selectedMonitor?.name) {
            pendingBrightnessPct = -1;
            return;
        }
        lastSentBrightnessPct = pct;
        pendingBrightnessPct = -1;
        if (target.startsWith("eDP")) {
            brightnessProc.command = ["brightnessctl", "s", `${pct}%`];
        } else if (bus.length > 0) {
            brightnessProc.command = ["ddcutil", "-b", bus, "--sleep-multiplier", "0.1", "setvcp", "10", `${pct}`];
        } else {
            return;
        }
        brightnessProc.running = true;
    }

    onSelectedMonitorChanged: {
        lastSentBrightnessPct = -1;
        pendingBrightnessPct = -1;
        syncSliderFromMonitor();
    }

    onBrightnessMonitorChanged: syncSliderFromMonitor()

    Component.onCompleted: {
        refreshMonitors();
        syncSliderFromMonitor();
    }

    Connections {
        target: root.brightnessMonitor
        function onBrightnessChanged(): void {
            root.syncSliderFromMonitor();
        }
    }

    Timer {
        id: brightnessThrottle
        interval: 60
        onTriggered: root.flushBrightness()
    }

    Process {
        id: brightnessProc
        onExited: {
            if (root.pendingBrightnessPct >= 0)
                brightnessThrottle.restart();
        }
    }

    Connections {
        target: Hypr.monitors
        function onValuesChanged(): void {
            refreshTimer.restart();
        }
    }

    Timer {
        id: refreshTimer
        interval: 220
        onTriggered: root.refreshMonitors()
    }

    Process {
        id: monitorQuery
        command: ["hyprctl", "monitors", "all", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text);
                    if (Array.isArray(parsed)) {
                        root.monitors = parsed;
                        if (!root.selectedName || !parsed.some(m => m.name === root.selectedName)) {
                            const focused = parsed.find(m => m.focused && !m.disabled) ?? parsed.find(m => !m.disabled) ?? parsed[0];
                            root.selectedName = focused ? focused.name : "";
                        }
                    }
                } catch (e) {}
            }
        }
    }

    Timer {
        id: deferredApplyTimer
        interval: 300
        onTriggered: {
            if (root.deferredLuaCalls.length > 0) {
                const calls = root.deferredLuaCalls;
                root.deferredLuaCalls = [];
                applyProc.command = ["hyprctl", "eval", calls.join("; ")];
                applyProc.running = true;
            }
        }
    }

    Timer {
        id: autoSaveTimer
        interval: 450
        onTriggered: {
            saveProc.command = [root.profileScript, "save"];
            saveProc.running = true;
        }
    }

    Process {
        id: applyProc
        onExited: {
            if (root.deferredLuaCalls.length > 0) {
                deferredApplyTimer.restart();
                return;
            }
            refreshTimer.restart();
            autoSaveTimer.restart();
        }
    }

    Process {
        id: saveProc
        onExited: (code) => {
            if (code === 0)
                root.autoSaved = true;
        }
    }

    Process {
        id: resetProc
        onExited: {
            root.autoSaved = false;
            refreshTimer.restart();
        }
    }

    ColumnLayout {
        id: layout

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Tokens.spacing.medium

        // Header
        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.small

            MaterialIcon {
                text: root.monitors.length > 1 ? "connected_tv" : "monitor"
                color: Colours.palette.m3primary
                fill: 1
            }

            StyledText {
                text: "Displays"
                font: Tokens.font.body.builders.medium.weight(Font.Medium).build()
            }

            StyledRect {
                color: Colours.palette.m3secondaryContainer
                radius: Tokens.rounding.full
                implicitWidth: countText.implicitWidth + Tokens.padding.small * 2
                implicitHeight: countText.implicitHeight + Tokens.padding.extraSmall

                StyledText {
                    id: countText
                    anchors.centerIn: parent
                    text: `${root.enabledMonitors.length}/${root.monitors.length}`
                    color: Colours.palette.m3onSecondaryContainer
                    font: Tokens.font.label.small
                }
            }

            Item {
                Layout.fillWidth: true
            }

            IconTextButton {
                visible: root.enabledMonitors.length >= 2
                icon: root.arrangeMode ? "close" : "open_with"
                text: root.arrangeMode ? "Done" : "Arrange"
                inactiveColour: root.arrangeMode ? Colours.palette.m3primary : Colours.tPalette.m3surfaceContainerHigh
                inactiveOnColour: root.arrangeMode ? Colours.palette.m3onPrimary : Colours.palette.m3onSurface
                verticalPadding: Tokens.padding.extraSmall
                horizontalPadding: Tokens.padding.small
                onClicked: {
                    if (root.arrangeMode)
                        root.cancelArrangeMode();
                    else
                        root.enterArrangeMode();
                }
            }
        }

        // Spatial Layout Preview Card (supports drag-and-snap in Arrange mode)
        StyledRect {
            id: previewCard

            Layout.fillWidth: true
            implicitHeight: root.arrangeMode ? 220 : 116
            radius: Tokens.rounding.large
            color: Colours.tPalette.m3surfaceContainer
            border.width: root.arrangeMode ? 1 : 0
            border.color: Colours.palette.m3primary
            clip: true

            Behavior on implicitHeight {
                Anim {}
            }

            readonly property var bounds: {
                const list = root.enabledMonitors;
                if (list.length === 0)
                    return { minX: 0, minY: 0, width: 1920, height: 1080 };
                let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
                for (const m of list) {
                    const w = root.logicalWidth(m);
                    const h = root.logicalHeight(m);
                    minX = Math.min(minX, m.x);
                    minY = Math.min(minY, m.y);
                    maxX = Math.max(maxX, m.x + w);
                    maxY = Math.max(maxY, m.y + h);
                }
                return {
                    minX: minX,
                    minY: minY,
                    width: Math.max(1, maxX - minX),
                    height: Math.max(1, maxY - minY)
                };
            }

            readonly property real pad: 12
            readonly property real activeScale: root.arrangeMode ? root.arrangeScale : Math.min(
                (width - pad * 2) / bounds.width,
                (height - pad * 2) / bounds.height
            )
            readonly property real originX: root.arrangeMode ? root.arrangeOriginX : (width - bounds.width * activeScale) / 2
            readonly property real originY: root.arrangeMode ? root.arrangeOriginY : (height - bounds.height * activeScale) / 2
            readonly property real refMinX: root.arrangeMode ? root.arrangeBoundsMinX : bounds.minX
            readonly property real refMinY: root.arrangeMode ? root.arrangeBoundsMinY : bounds.minY

            // Subtle helper hint in Arrange mode
            StyledText {
                visible: root.arrangeMode
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottomMargin: 4
                text: "Drag displays to rearrange · snaps to edges"
                color: Colours.palette.m3onSurfaceVariant
                opacity: 0.7
                font: Tokens.font.label.small
                z: 0
            }

            Repeater {
                model: root.enabledMonitors

                StyledRect {
                    id: monBox

                    required property var modelData
                    readonly property bool isSelected: root.selectedMonitor?.name === modelData.name
                    readonly property bool isDragging: root.draggingMonitor === modelData.name
                    readonly property bool isMirrored: !!(modelData.mirrorOf && modelData.mirrorOf !== "none")
                    readonly property var pos: root.monitorDraftPos(modelData)

                    readonly property real targetX: Math.round(previewCard.originX + (pos.x - previewCard.refMinX) * previewCard.activeScale) + 1
                    readonly property real targetY: Math.round(previewCard.originY + (pos.y - previewCard.refMinY) * previewCard.activeScale) + 1

                    x: targetX
                    y: targetY
                    z: isDragging ? 10 : (isSelected ? 5 : 1)
                    width: Math.max(76, Math.round(root.logicalWidth(modelData) * previewCard.activeScale) - 2)
                    height: Math.max(46, Math.round(root.logicalHeight(modelData) * previewCard.activeScale) - 2)

                    radius: Tokens.rounding.small
                    color: isDragging ? Colours.palette.m3primary : (isSelected ? Colours.palette.m3primaryContainer : Colours.tPalette.m3surfaceContainerHighest)
                    border.width: isDragging || isSelected ? 2 : 1
                    border.color: isDragging || isSelected ? Colours.palette.m3primary : Colours.palette.m3outlineVariant

                    Behavior on x {
                        enabled: !monBox.isDragging
                        Anim {
                            type: Anim.FastSpatial
                        }
                    }

                    Behavior on y {
                        enabled: !monBox.isDragging
                        Anim {
                            type: Anim.FastSpatial
                        }
                    }

                    MouseArea {
                        id: boxMouse

                        property real pressSceneX
                        property real pressSceneY
                        property real startLogicalX
                        property real startLogicalY

                        anchors.fill: parent
                        preventStealing: true
                        cursorShape: root.arrangeMode ? (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor) : Qt.PointingHandCursor

                        onPressed: e => {
                            root.selectedName = monBox.modelData.name;
                            root.modesExpanded = false;
                            if (!root.arrangeMode)
                                return;
                            const pt = mapToItem(previewCard, e.x, e.y);
                            pressSceneX = pt.x;
                            pressSceneY = pt.y;
                            startLogicalX = monBox.pos.x;
                            startLogicalY = monBox.pos.y;
                            root.draggingMonitor = monBox.modelData.name;
                        }

                        onPositionChanged: e => {
                            if (!pressed || !root.arrangeMode || root.draggingMonitor !== monBox.modelData.name)
                                return;
                            const pt = mapToItem(previewCard, e.x, e.y);
                            const clampedX = Math.max(6, Math.min(previewCard.width - 6, pt.x));
                            const clampedY = Math.max(6, Math.min(previewCard.height - 6, pt.y));
                            const dxLogical = (clampedX - pressSceneX) / Math.max(0.01, previewCard.activeScale);
                            const dyLogical = (clampedY - pressSceneY) / Math.max(0.01, previewCard.activeScale);
                            const snapped = root.snapMonitorPosition(
                                monBox.modelData.name,
                                startLogicalX + dxLogical,
                                startLogicalY + dyLogical,
                                false
                            );
                            root.updateDraftPosition(monBox.modelData.name, snapped.x, snapped.y);
                        }

                        onReleased: {
                            if (!root.arrangeMode || root.draggingMonitor !== monBox.modelData.name)
                                return;
                            const snapped = root.snapMonitorPosition(
                                monBox.modelData.name,
                                monBox.pos.x,
                                monBox.pos.y,
                                true
                            );
                            root.updateDraftPosition(monBox.modelData.name, snapped.x, snapped.y);
                            root.draggingMonitor = "";
                        }

                        onCanceled: {
                            if (root.draggingMonitor === monBox.modelData.name)
                                root.draggingMonitor = "";
                        }
                    }

                    Column {
                        anchors.centerIn: parent
                        width: parent.width - 6
                        spacing: 1

                        StyledText {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: monBox.modelData.name
                            color: monBox.isDragging ? Colours.palette.m3onPrimary : (monBox.isSelected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurface)
                            font: Tokens.font.label.builders.medium.weight(Font.DemiBold).build()
                        }

                        StyledText {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: root.arrangeMode
                                ? `${monBox.pos.x}, ${monBox.pos.y}`
                                : (monBox.isMirrored ? "Mirrored" : `${monBox.modelData.width}×${monBox.modelData.height}`)
                            color: monBox.isDragging ? Colours.palette.m3onPrimary : (monBox.isSelected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurfaceVariant)
                            font: Tokens.font.label.small
                        }
                    }
                }
            }
        }

        // Arrange Mode Apply / Cancel Bar
        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.small
            visible: root.arrangeMode

            IconTextButton {
                Layout.fillWidth: true
                icon: "check"
                text: "Apply arrangement"
                disabled: !root.hasArrangeChanges
                inactiveColour: Colours.palette.m3primary
                inactiveOnColour: Colours.palette.m3onPrimary
                verticalPadding: Tokens.padding.extraSmall
                onClicked: root.applyArrangeMode()
            }

            TextButton {
                text: "Cancel"
                inactiveColour: Colours.tPalette.m3surfaceContainerHigh
                inactiveOnColour: Colours.palette.m3onSurface
                verticalPadding: Tokens.padding.extraSmall
                horizontalPadding: Tokens.padding.medium
                onClicked: root.cancelArrangeMode()
            }
        }

        // Monitor selector pills (includes disabled monitors so they can be re-enabled)
        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.small
            visible: root.monitors.length > 1

            Repeater {
                model: root.monitors

                IconTextButton {
                    required property var modelData
                    readonly property bool isSel: root.selectedMonitor?.name === modelData.name

                    Layout.fillWidth: true
                    icon: modelData.disabled ? "visibility_off" : (modelData.name.startsWith("eDP") ? "laptop" : "monitor")
                    text: modelData.name
                    inactiveColour: isSel ? Colours.palette.m3primary : Colours.tPalette.m3surfaceContainerHigh
                    inactiveOnColour: isSel ? Colours.palette.m3onPrimary : Colours.palette.m3onSurface
                    verticalPadding: Tokens.padding.extraSmall
                    horizontalPadding: Tokens.padding.small
                    onClicked: {
                        root.selectedName = modelData.name;
                        root.modesExpanded = false;
                    }
                }
            }
        }

        // Quick Display Mode Presets (when 2+ monitors connected)
        ColumnLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.small
            visible: root.monitors.length >= 2

            StyledText {
                text: "Display mode"
                color: Colours.palette.m3onSurfaceVariant
                font: Tokens.font.label.medium
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: Tokens.spacing.small

                PresetBtn {
                    icon: "view_column"
                    title: "Extend"
                    active: root.activeDisplayMode === "extend"
                    onTriggered: root.applyDisplayMode("extend")
                }
                PresetBtn {
                    icon: "content_copy"
                    title: "Mirror"
                    active: root.activeDisplayMode === "mirror"
                    onTriggered: root.applyDisplayMode("mirror")
                }
                PresetBtn {
                    icon: "laptop"
                    title: "Laptop"
                    active: root.activeDisplayMode === "laptop"
                    onTriggered: root.applyDisplayMode("laptop")
                }
                PresetBtn {
                    icon: "monitor"
                    title: "External"
                    active: root.activeDisplayMode === "external"
                    onTriggered: root.applyDisplayMode("external")
                }
            }
        }

        // Selected Monitor Details & Controls
        StyledRect {
            Layout.fillWidth: true
            visible: !!root.selectedMonitor
            radius: Tokens.rounding.large
            color: Colours.tPalette.m3surfaceContainer
            implicitHeight: detailsCol.implicitHeight + Tokens.padding.medium * 2

            ColumnLayout {
                id: detailsCol

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Tokens.padding.medium
                spacing: Tokens.spacing.medium

                // Selected monitor title + Enable switch
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.small

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0

                        StyledText {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: root.displayTitle(root.selectedMonitor)
                            font: Tokens.font.body.builders.medium.weight(Font.Medium).build()
                        }

                        StyledText {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: root.selectedMonitor ? (root.selectedMonitor.disabled
                                ? `${root.selectedMonitor.name} · Disabled`
                                : `${root.selectedMonitor.name} · ${root.selectedMonitor.width}×${root.selectedMonitor.height} @ ${Math.round(root.selectedMonitor.refreshRate)} Hz`) : ""
                            color: Colours.palette.m3onSurfaceVariant
                            font: Tokens.font.label.small
                        }
                    }

                    StyledSwitch {
                        checked: !(root.selectedMonitor?.disabled ?? false)
                        disabled: !root.selectedMonitor || (!root.selectedMonitor.disabled && root.enabledMonitors.length <= 1)
                        onToggled: root.updateSelected({ disabled: !checked })
                    }
                }

                // Brightness Slider (kept visible to prevent popout height jump when toggling displays)
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.extraSmall
                    enabled: root.hasBrightness
                    opacity: enabled ? 1.0 : 0.38

                    Behavior on opacity {
                        Anim {
                            type: Anim.DefaultEffects
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true

                        StyledText {
                            text: "Brightness"
                            color: Colours.palette.m3onSurfaceVariant
                            font: Tokens.font.label.medium
                        }

                        Item {
                            Layout.fillWidth: true
                        }

                        StyledText {
                            text: root.hasBrightness ? `${Math.round(root.sliderBrightness * 100)}%` : "—"
                            color: Colours.palette.m3onSurface
                            font: Tokens.font.label.medium
                        }
                    }

                    Item {
                        id: brightnessSlider

                        readonly property real normPos: {
                            const span = Math.max(0.01, 1.0 - root.minBrightness);
                            return Math.max(0, Math.min(1, (root.sliderBrightness - root.minBrightness) / span));
                        }
                        readonly property int handleWidth: 4
                        readonly property int handleGap: Tokens.spacing.extraSmall
                        readonly property real trackUsable: Math.max(1, width - handleWidth - handleGap * 2)
                        readonly property real filledW: Math.round(trackUsable * normPos)
                        readonly property real handleCenterX: filledW + handleGap + handleWidth / 2

                        Layout.fillWidth: true
                        implicitHeight: 24

                        // Filled left track
                        StyledRect {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(0, brightnessSlider.filledW)
                            height: 12
                            radius: Tokens.rounding.medium
                            topRightRadius: Tokens.rounding.extraSmall / 2
                            bottomRightRadius: Tokens.rounding.extraSmall / 2
                            color: Colours.palette.m3primary
                        }

                        // Handle pill
                        StyledRect {
                            id: brightnessHandle

                            x: brightnessSlider.filledW + brightnessSlider.handleGap
                            anchors.verticalCenter: parent.verticalCenter
                            width: brightnessSlider.handleWidth
                            height: brightnessMouse.pressed ? 24 : 20
                            radius: Tokens.rounding.full
                            color: Colours.palette.m3primary

                            Behavior on height {
                                Anim {
                                    type: Anim.FastSpatial
                                }
                            }
                        }

                        // Remaining right track
                        StyledRect {
                            anchors.left: brightnessHandle.right
                            anchors.leftMargin: brightnessSlider.handleGap
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            height: 12
                            radius: Tokens.rounding.medium
                            topLeftRadius: Tokens.rounding.extraSmall / 2
                            bottomLeftRadius: Tokens.rounding.extraSmall / 2
                            color: Colours.palette.m3secondaryContainer
                            visible: width > 2
                        }

                        // Strict pointer interaction: only drags on handle/track inside bounds
                        MouseArea {
                            id: brightnessMouse

                            property bool handleGrabbed: false

                            anchors.fill: parent
                            hoverEnabled: true
                            preventStealing: true
                            cursorShape: Qt.PointingHandCursor

                            function posToBrightness(mx: real): real {
                                const ratio = Math.max(0, Math.min(1, (mx - brightnessSlider.handleGap) / brightnessSlider.trackUsable));
                                return root.minBrightness + ratio * (1.0 - root.minBrightness);
                            }

                            onPressed: e => {
                                const onHandle = Math.abs(e.x - brightnessSlider.handleCenterX) <= 14;
                                handleGrabbed = onHandle;
                                root.draggingBrightness = true;
                                if (!onHandle) {
                                    // Direct click on track moves handle straight to cursor and grabs it
                                    handleGrabbed = true;
                                    root.commitBrightness(posToBrightness(e.x), false);
                                }
                            }

                            onPositionChanged: e => {
                                if (!pressed || !handleGrabbed)
                                    return;
                                // Stop updating if cursor leaves the slider bounds (tiny 8px horizontal margin so endpoints 1%/100% remain easy to hit)
                                if (e.y < 0 || e.y > height || e.x < -8 || e.x > width + 8)
                                    return;
                                root.commitBrightness(posToBrightness(e.x), false);
                            }

                            onReleased: e => {
                                if (handleGrabbed && e.y >= 0 && e.y <= height && e.x >= -8 && e.x <= width + 8)
                                    root.commitBrightness(posToBrightness(e.x), true);
                                else if (root.pendingBrightnessPct >= 0)
                                    root.flushBrightness();
                                handleGrabbed = false;
                                root.draggingBrightness = false;
                            }

                            onCanceled: {
                                handleGrabbed = false;
                                root.draggingBrightness = false;
                            }

                            onWheel: e => {
                                const step = GlobalConfig.services.brightnessIncrement || 0.05;
                                const next = e.angleDelta.y > 0 ? root.sliderBrightness + step : root.sliderBrightness - step;
                                root.commitBrightness(next, true);
                            }
                        }
                    }
                }

                // Mode (Resolution & Refresh Rate)
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.extraSmall
                    enabled: !(root.selectedMonitor?.disabled ?? true) && root.uniqueModes.length > 0
                    opacity: enabled ? 1.0 : 0.38

                    Behavior on opacity {
                        Anim {
                            type: Anim.DefaultEffects
                        }
                    }

                    StyledText {
                        text: "Resolution & Refresh Rate"
                        color: Colours.palette.m3onSurfaceVariant
                        font: Tokens.font.label.medium
                    }

                    StyledRect {
                        Layout.fillWidth: true
                        implicitHeight: modeHeaderRow.implicitHeight + Tokens.padding.small * 2
                        radius: Tokens.rounding.medium
                        color: Colours.tPalette.m3surfaceContainerHigh

                        StateLayer {
                            radius: parent.radius
                            onClicked: root.modesExpanded = !root.modesExpanded
                        }

                        RowLayout {
                            id: modeHeaderRow

                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: Tokens.padding.medium
                            anchors.rightMargin: Tokens.padding.small
                            spacing: Tokens.spacing.small

                            StyledText {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                text: root.currentModeIndex >= 0
                                    ? root.uniqueModes[root.currentModeIndex].label
                                    : `${root.selectedMonitor?.width ?? 0}×${root.selectedMonitor?.height ?? 0} · ${Math.round(root.selectedMonitor?.refreshRate ?? 60)} Hz`
                                font: Tokens.font.body.small
                            }

                            MaterialIcon {
                                text: root.modesExpanded ? "expand_less" : "expand_more"
                                color: Colours.palette.m3onSurfaceVariant
                            }
                        }
                    }

                    // Expandable mode list
                    StyledRect {
                        Layout.fillWidth: true
                        visible: root.modesExpanded && !(root.selectedMonitor?.disabled ?? true)
                        implicitHeight: Math.min(168, modeListCol.implicitHeight + Tokens.padding.extraSmall * 2)
                        radius: Tokens.rounding.medium
                        color: Colours.tPalette.m3surfaceContainerHighest
                        clip: true

                        Flickable {
                            anchors.fill: parent
                            anchors.margins: Tokens.padding.extraSmall
                            contentHeight: modeListCol.implicitHeight
                            clip: true

                            ColumnLayout {
                                id: modeListCol

                                width: parent.width
                                spacing: 2

                                Repeater {
                                    model: root.uniqueModes

                                    StyledRect {
                                        id: modeItem

                                        required property var modelData
                                        required property int index
                                        readonly property bool isCurrent: index === root.currentModeIndex

                                        Layout.fillWidth: true
                                        implicitHeight: modeLabel.implicitHeight + Tokens.padding.extraSmall * 2
                                        radius: Tokens.rounding.small
                                        color: isCurrent ? Colours.palette.m3primaryContainer : "transparent"

                                        StateLayer {
                                            radius: parent.radius
                                            color: modeItem.isCurrent ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurface
                                            onClicked: {
                                                root.modesExpanded = false;
                                                root.updateSelected({ mode: modeItem.modelData.spec });
                                            }
                                        }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: Tokens.padding.small
                                            anchors.rightMargin: Tokens.padding.small

                                            StyledText {
                                                id: modeLabel
                                                Layout.fillWidth: true
                                                text: modeItem.modelData.label
                                                color: modeItem.isCurrent ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurface
                                                font: Tokens.font.label.medium
                                            }

                                            MaterialIcon {
                                                visible: modeItem.isCurrent
                                                text: "check"
                                                color: Colours.palette.m3onPrimaryContainer
                                                fontStyle: Tokens.font.icon.small
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Scale Presets (Omarchy-style)
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.extraSmall
                    enabled: !(root.selectedMonitor?.disabled ?? true)
                    opacity: enabled ? 1.0 : 0.38

                    Behavior on opacity {
                        Anim {
                            type: Anim.DefaultEffects
                        }
                    }

                    StyledText {
                        text: "Scale"
                        color: Colours.palette.m3onSurfaceVariant
                        font: Tokens.font.label.medium
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spacing.extraSmall

                        Repeater {
                            model: root.scalePresets

                            TextButton {
                                required property real modelData
                                readonly property bool isActive: Math.abs((root.selectedMonitor?.scale ?? 1) - modelData) < 0.04

                                Layout.fillWidth: true
                                text: `${modelData}×`
                                inactiveColour: isActive ? Colours.palette.m3primary : Colours.tPalette.m3surfaceContainerHigh
                                inactiveOnColour: isActive ? Colours.palette.m3onPrimary : Colours.palette.m3onSurface
                                horizontalPadding: Tokens.padding.extraSmall
                                verticalPadding: Tokens.padding.extraSmall
                                onClicked: root.updateSelected({ scale: modelData })
                            }
                        }
                    }
                }

                // Rotation Presets (monitor glyphs showing bottom bezel orientation)
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.extraSmall
                    enabled: !(root.selectedMonitor?.disabled ?? true)
                    opacity: enabled ? 1.0 : 0.38

                    Behavior on opacity {
                        Anim {
                            type: Anim.DefaultEffects
                        }
                    }

                    StyledText {
                        text: "Orientation"
                        color: Colours.palette.m3onSurfaceVariant
                        font: Tokens.font.label.medium
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spacing.extraSmall

                        Repeater {
                            model: root.rotationPresets

                            StyledRect {
                                id: rotBtn

                                required property var modelData
                                readonly property bool isActive: (root.selectedMonitor?.transform ?? 0) === modelData.transform
                                readonly property bool isPortrait: modelData.chin === "left" || modelData.chin === "right"
                                readonly property color fg: isActive ? Colours.palette.m3onPrimary : Colours.palette.m3onSurface

                                Layout.fillWidth: true
                                implicitHeight: 34
                                radius: Tokens.rounding.medium
                                color: isActive ? Colours.palette.m3primary : Colours.tPalette.m3surfaceContainerHigh

                                StateLayer {
                                    radius: parent.radius
                                    color: rotBtn.fg
                                    onClicked: root.updateSelected({ transform: rotBtn.modelData.transform })
                                }

                                // Mini monitor silhouette with thick identifiable bottom bezel (chin)
                                Item {
                                    anchors.centerIn: parent
                                    width: rotBtn.isPortrait ? 16 : 24
                                    height: rotBtn.isPortrait ? 24 : 16

                                    // Outer screen frame
                                    StyledRect {
                                        anchors.fill: parent
                                        radius: 3
                                        color: "transparent"
                                        border.width: 1.5
                                        border.color: rotBtn.fg
                                    }

                                    // Thick solid bottom bezel ("chin") on the side where the monitor's bottom sits
                                    StyledRect {
                                        color: rotBtn.fg
                                        radius: 2
                                        anchors.left: rotBtn.modelData.chin === "right" ? undefined : parent.left
                                        anchors.right: rotBtn.modelData.chin === "left" ? undefined : parent.right
                                        anchors.top: rotBtn.modelData.chin === "bottom" ? undefined : parent.top
                                        anchors.bottom: rotBtn.modelData.chin === "top" ? undefined : parent.bottom
                                        width: rotBtn.isPortrait ? 5 : parent.width
                                        height: rotBtn.isPortrait ? parent.height : 5
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Bottom footer: Auto-remember status + Reset for this display setup
        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.small

            MaterialIcon {
                text: root.autoSaved ? "check_circle" : "auto_awesome"
                color: root.autoSaved ? Colours.palette.m3primary : Colours.palette.m3onSurfaceVariant
                fontStyle: Tokens.font.icon.small
            }

            StyledText {
                Layout.fillWidth: true
                elide: Text.ElideRight
                text: root.autoSaved ? "Saved for this display setup" : "Changes auto-save per display setup"
                color: Colours.palette.m3onSurfaceVariant
                font: Tokens.font.label.small
            }

            IconTextButton {
                icon: "restart_alt"
                text: "Reset"
                inactiveColour: Colours.tPalette.m3surfaceContainerHigh
                inactiveOnColour: Colours.palette.m3onSurfaceVariant
                verticalPadding: Tokens.padding.extraSmall
                horizontalPadding: Tokens.padding.small
                onClicked: root.resetLayout()
            }
        }
    }

    component PresetBtn: IconTextButton {
        required property string title
        required property bool active
        signal triggered

        Layout.fillWidth: true
        text: title
        inactiveColour: active ? Colours.palette.m3primary : Colours.tPalette.m3surfaceContainerHigh
        inactiveOnColour: active ? Colours.palette.m3onPrimary : Colours.palette.m3onSurface
        horizontalPadding: Tokens.padding.small
        verticalPadding: Tokens.padding.extraSmall
        onClicked: triggered()
    }
}
