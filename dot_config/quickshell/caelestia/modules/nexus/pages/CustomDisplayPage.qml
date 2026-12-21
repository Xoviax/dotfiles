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
import qs.modules.nexus.common

PageBase {
    id: root

    property var monitors: []
    property string selectedName: ""
    property string primaryName: ""
    property bool modesExpanded: false
    property bool autoSaved: false
    property list<string> deferredLuaCalls: []
    property real sliderBrightness: 1.0
    property bool draggingBrightness: false
    property int pendingBrightnessPct: -1
    property int lastSentBrightnessPct: -1
    property string pendingBrightnessTarget: ""
    property string pendingBrightnessBus: ""

    readonly property string profileScript: `${Quickshell.env("HOME")}/.config/caelestia/scripts/display-profiles.py`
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
    readonly property bool hasBuiltIn: (monitors || []).some(m => m.name.startsWith("eDP"))
    readonly property var builtInMonitor: (monitors || []).find(m => m.name.startsWith("eDP")) ?? null
    readonly property var externalMonitors: (monitors || []).filter(m => !m.name.startsWith("eDP"))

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
        if (!monitors || monitors.length < 2)
            return "";
        if (hasBuiltIn && builtInMonitor) {
            const allExtDisabled = externalMonitors.length > 0 && externalMonitors.every(m => m.disabled);
            const anyExtEnabled = externalMonitors.some(m => !m.disabled);
            const allExtMirrored = externalMonitors.length > 0 && externalMonitors.every(m => !m.disabled && m.mirrorOf && m.mirrorOf !== "none");
            if (!builtInMonitor.disabled && allExtDisabled)
                return "laptop";
            if (builtInMonitor.disabled && anyExtEnabled)
                return "external";
            if (!builtInMonitor.disabled && allExtMirrored)
                return "mirror";
            return "extend";
        }
        const enabled = enabledMonitors;
        if (enabled.length === 1 && selectedMonitor && enabled[0].name === selectedMonitor.name)
            return "solo";
        if (enabled.length === monitors.length && enabled.some(m => m.mirrorOf && m.mirrorOf !== "none"))
            return "mirror";
        if (enabled.length === monitors.length)
            return "all";
        return "";
    }

    readonly property list<real> scalePresets: [1, 1.25, 1.5, 1.75, 2]
    readonly property var rotationPresets: [
        { transform: 0, chin: "bottom", label: "0°" },
        { transform: 1, chin: "left", label: "90°" },
        { transform: 2, chin: "top", label: "180°" },
        { transform: 3, chin: "right", label: "270°" }
    ]

    title: Tr.tr("Display")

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

    function boxesOverlap(ax: real, ay: real, aw: real, ah: real, bx: real, by: real, bw: real, bh: real): bool {
        return ax < bx + bw - 1 && ax + aw > bx + 1 && ay < by + bh - 1 && ay + ah > by + 1;
    }

    function refreshMonitors(): void {
        if (!monitorQuery.running)
            monitorQuery.running = true;
        if (!statusQuery.running)
            statusQuery.running = true;
    }

    function setPrimaryMonitor(name: string): void {
        if (!name || setPrimaryProc.running)
            return;
        setPrimaryProc.command = [profileScript, "set-primary", name];
        setPrimaryProc.running = true;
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
            if (!root.hasBuiltIn && (spec.output === "DP-3" || spec.output === "HDMI-A-1")) {
                parts.push("bitdepth = 8");
                parts.push('cm = "srgb"');
            }
        }
        return `hl.monitor({ ${parts.join(", ")} })`;
    }

    function applyLuaBatch(luaCalls: list<string>, unmirrorOutputs: list<string>): void {
        if (unmirrorOutputs && unmirrorOutputs.length > 0) {
            const disableCalls = unmirrorOutputs.map(name => `hl.monitor({ output = "${name}", disabled = true })`);
            deferredLuaCalls = luaCalls;
            applyProc.command = ["hyprctl", "eval", disableCalls.join("; ")];
            applyProc.running = true;
            return;
        }
        deferredLuaCalls = [];
        applyProc.command = ["hyprctl", "eval", luaCalls.join("; ")];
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
        const stalePos = !!m.disabled && (m.x < 0 || m.y < 0 || m.width === 0 || m.height === 0);
        const position = o.position !== undefined ? o.position : (stalePos ? "auto" : `${m.x}x${m.y}`);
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

                if (boxesOverlap(mx, my, newW, newH, nx, ny, oW, oH)) {
                    nx = mx + newW;
                    moved = true;
                }

                if (moved) {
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
        } else if (spec.disabled) {
            // Compact remaining enabled non-mirrored monitors left-to-right to close any gap
            const remaining = enabledMonitors
                .filter(o => o.name !== m.name && !(o.mirrorOf && o.mirrorOf !== "none"))
                .sort((a, b) => (a.x - b.x) || (a.y - b.y));
            let curX = 0;
            for (const o of remaining) {
                const targetX = curX;
                const targetY = Math.round(o.y);
                if (Math.round(o.x) !== targetX) {
                    calls.push(formatMonitorLua(buildSpecForMonitor(o, {
                        disabled: false,
                        position: `${targetX}x${targetY}`,
                        mirror: "none"
                    })));
                }
                curX += Math.round(logicalWidth(o));
            }
        }

        applyLuaBatch(calls, (!spec.disabled && !isMirrored) ? currentlyMirroredOutputs([m.name]) : []);
    }

    function applyLaptopMode(preset: string): void {
        if (!builtInMonitor || externalMonitors.length === 0)
            return;

        const p = builtInMonitor;
        const exts = externalMonitors;
        const calls = [];
        const enableNames = [];

        if (preset === "laptop") {
            calls.push(formatMonitorLua(buildSpecForMonitor(p, { disabled: false, position: "0x0", mirror: "none" })));
            for (const e of exts)
                calls.push(formatMonitorLua(buildSpecForMonitor(e, { disabled: true })));
            applyLuaBatch(calls, []);
        } else if (preset === "external") {
            let curX = 0;
            for (const e of exts) {
                calls.push(formatMonitorLua(buildSpecForMonitor(e, { disabled: false, position: `${curX}x0`, mirror: "none" })));
                enableNames.push(e.name);
                curX += Math.round(logicalWidth(e));
            }
            calls.push(formatMonitorLua(buildSpecForMonitor(p, { disabled: true })));
            applyLuaBatch(calls, currentlyMirroredOutputs(enableNames));
        } else if (preset === "mirror") {
            calls.push(formatMonitorLua(buildSpecForMonitor(p, { disabled: false, position: "0x0", mirror: "none" })));
            for (const e of exts)
                calls.push(formatMonitorLua(buildSpecForMonitor(e, { disabled: false, position: "auto", mirror: p.name })));
            applyLuaBatch(calls, []);
        } else if (preset === "extend") {
            let curX = 0;
            calls.push(formatMonitorLua(buildSpecForMonitor(p, { disabled: false, position: "0x0", mirror: "none" })));
            enableNames.push(p.name);
            curX += Math.round(logicalWidth(p));
            for (const e of exts) {
                calls.push(formatMonitorLua(buildSpecForMonitor(e, { disabled: false, position: `${curX}x0`, mirror: "none" })));
                enableNames.push(e.name);
                curX += Math.round(logicalWidth(e));
            }
            applyLuaBatch(calls, currentlyMirroredOutputs(enableNames));
        }
    }

    function applyDesktopMode(preset: string): void {
        if (!monitors || monitors.length < 2 || !selectedMonitor)
            return;

        const target = selectedMonitor;
        const others = monitors.filter(m => m.name !== target.name);
        const calls = [];
        const enableNames = [];

        if (preset === "solo") {
            calls.push(formatMonitorLua(buildSpecForMonitor(target, { disabled: false, position: "0x0", mirror: "none" })));
            enableNames.push(target.name);
            for (const o of others)
                calls.push(formatMonitorLua(buildSpecForMonitor(o, { disabled: true })));
            applyLuaBatch(calls, currentlyMirroredOutputs(enableNames));
        } else if (preset === "all") {
            const ordered = [...monitors].sort((a, b) => a.x - b.x);
            let curX = 0;
            for (const m of ordered) {
                calls.push(formatMonitorLua(buildSpecForMonitor(m, { disabled: false, position: `${curX}x0`, mirror: "none" })));
                enableNames.push(m.name);
                curX += Math.round(logicalWidth(m));
            }
            applyLuaBatch(calls, currentlyMirroredOutputs(enableNames));
        } else if (preset === "mirror") {
            calls.push(formatMonitorLua(buildSpecForMonitor(target, { disabled: false, position: "0x0", mirror: "none" })));
            for (const o of others)
                calls.push(formatMonitorLua(buildSpecForMonitor(o, { disabled: false, position: "auto", mirror: target.name })));
            applyLuaBatch(calls, []);
        }
    }

    function resetLayout(): void {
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

    ColumnLayout {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        width: root.cappedWidth
        spacing: Tokens.spacing.extraSmall / 2

        Connections {
            target: root.brightnessMonitor
            function onBrightnessChanged(): void {
                root.syncSliderFromMonitor();
            }
        }

        Connections {
            target: Hypr.monitors
            function onValuesChanged(): void {
                refreshTimer.restart();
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

        Process {
            id: statusQuery
            command: [root.profileScript, "status"]
            stdout: StdioCollector {
                onStreamFinished: {
                    try {
                        const st = JSON.parse(text);
                        if (st && typeof st.primaryName === "string")
                            root.primaryName = st.primaryName;
                    } catch (e) {}
                }
            }
        }

        Process {
            id: setPrimaryProc
            onExited: code => {
                if (code === 0)
                    root.autoSaved = true;
                refreshTimer.restart();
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
                // Never overwrite saved layout with a ghost 0x0 enabled output
                if (root.enabledMonitors.some(m => (m.width || 0) === 0 || (m.height || 0) === 0))
                    return;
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
            onExited: code => {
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

        // Layout preview & arrangement section
        SectionHeader {
            first: true
            text: Tr.tr("Layout")
        }

        ConnectedRect {
            id: previewCard

            first: true
            last: root.monitors.length <= 1 && root.enabledMonitors.length < 2
            Layout.fillWidth: true
            implicitHeight: 248
            clip: true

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

            readonly property real pad: 22
            readonly property real activeScale: Math.min(
                (width - pad * 2) / bounds.width,
                (height - pad * 2) / bounds.height
            )
            readonly property real originX: (width - bounds.width * activeScale) / 2
            readonly property real originY: (height - bounds.height * activeScale) / 2

            StyledRect {
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: Tokens.padding.small
                z: 10
                color: Colours.palette.m3secondaryContainer
                radius: Tokens.rounding.full
                implicitWidth: activeCountText.implicitWidth + Tokens.padding.small * 2
                implicitHeight: activeCountText.implicitHeight + Tokens.padding.extraSmall

                StyledText {
                    id: activeCountText
                    anchors.centerIn: parent
                    text: `${root.enabledMonitors.length}/${root.monitors.length} active`
                    color: Colours.palette.m3onSecondaryContainer
                    font: Tokens.font.label.small
                }
            }

            Repeater {
                model: root.enabledMonitors

                StyledRect {
                    id: monBox

                    required property var modelData
                    readonly property bool isSelected: root.selectedMonitor?.name === modelData.name
                    readonly property bool isPrimary: root.primaryName.length > 0 && root.primaryName === modelData.name
                    readonly property bool isMirrored: !!(modelData.mirrorOf && modelData.mirrorOf !== "none")
                    readonly property real rawW: Math.round(root.logicalWidth(modelData) * previewCard.activeScale) - 3
                    readonly property real rawH: Math.round(root.logicalHeight(modelData) * previewCard.activeScale) - 3

                    x: Math.round(previewCard.originX + (modelData.x - previewCard.bounds.minX) * previewCard.activeScale) + 1
                    y: Math.round(previewCard.originY + (modelData.y - previewCard.bounds.minY) * previewCard.activeScale) + 1
                    z: isSelected ? 5 : 1
                    width: Math.max(12, rawW)
                    height: Math.max(12, rawH)

                    radius: Tokens.rounding.medium
                    color: isSelected ? Colours.palette.m3primaryContainer : Colours.tPalette.m3surfaceContainerHighest
                    border.width: isSelected ? 2 : 1
                    border.color: isSelected ? Colours.palette.m3primary : (isPrimary ? Colours.palette.m3tertiary : Colours.palette.m3outlineVariant)

                    MaterialIcon {
                        visible: monBox.isPrimary && monBox.width >= 28 && monBox.height >= 28
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.margins: 4
                        text: "star"
                        fill: 1
                        color: monBox.isSelected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3primary
                        fontStyle: Tokens.font.icon.small
                    }

                    StateLayer {
                        radius: parent.radius
                        color: monBox.isSelected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurface
                        onClicked: {
                            root.selectedName = monBox.modelData.name;
                            root.modesExpanded = false;
                        }
                    }

                    Column {
                        anchors.centerIn: parent
                        width: parent.width - 10
                        spacing: 2

                        StyledText {
                            visible: monBox.width >= 34
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: monBox.modelData.name
                            color: monBox.isSelected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurface
                            font: Tokens.font.body.builders.small.weight(Font.DemiBold).build()
                        }

                        StyledText {
                            visible: monBox.width >= 74 && monBox.height >= 52
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: monBox.isMirrored ? "Mirrored" : `${monBox.modelData.width}×${monBox.modelData.height}`
                            color: monBox.isSelected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurfaceVariant
                            font: Tokens.font.label.medium
                        }
                    }
                }
            }
        }

        // Monitor selector buttons
        ConnectedRect {
            visible: root.monitors.length > 1
            last: root.enabledMonitors.length < 2
            Layout.fillWidth: true
            implicitHeight: selectorGrid.implicitHeight + Tokens.padding.medium * 2

            GridLayout {
                id: selectorGrid

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                columns: root.monitors.length > 2 ? 2 : Math.max(1, root.monitors.length)
                columnSpacing: Tokens.spacing.small
                rowSpacing: Tokens.spacing.small

                Repeater {
                    model: root.monitors

                    IconTextButton {
                        required property var modelData
                        readonly property bool isSel: root.selectedMonitor?.name === modelData.name

                        Layout.fillWidth: true
                        icon: modelData.disabled ? "visibility_off" : (modelData.name === root.primaryName ? "star" : (modelData.name.startsWith("eDP") ? "laptop" : "monitor"))
                        text: `${modelData.name}${modelData.disabled ? " (Off)" : (modelData.name === root.primaryName ? " ★" : "")}`
                        inactiveColour: isSel ? Colours.palette.m3primary : Colours.tPalette.m3surfaceContainerHigh
                        inactiveOnColour: isSel ? Colours.palette.m3onPrimary : Colours.palette.m3onSurface
                        verticalPadding: Tokens.padding.small
                        horizontalPadding: Tokens.padding.medium
                        onClicked: {
                            root.selectedName = modelData.name;
                            root.modesExpanded = false;
                        }
                    }
                }
            }
        }

        // Launch full interactive drag-and-snap Arrange overlay
        RowButton {
            visible: root.enabledMonitors.length >= 2
            last: true
            icon: "open_with"
            text: Tr.tr("Arrange displays")
            subtext: Tr.tr("Drag to snap edges & corners, or click to rotate")
            trailingIcon: "chevron_right"
            onClicked: DisplayArrange.open()
        }

        // Display mode presets (multi-monitor only)
        SectionHeader {
            visible: root.monitors.length >= 2
            text: Tr.tr("Display mode")
        }

        ConnectedRect {
            visible: root.monitors.length >= 2
            first: true
            last: true
            Layout.fillWidth: true
            implicitHeight: modePresetsRow.implicitHeight + Tokens.padding.medium * 2

            Item {
                id: modePresetsRow

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                implicitHeight: root.hasBuiltIn ? laptopPresets.implicitHeight : desktopPresets.implicitHeight

                RowLayout {
                    id: laptopPresets
                    anchors.fill: parent
                    spacing: Tokens.spacing.small
                    visible: root.hasBuiltIn

                    PresetBtn {
                        icon: "view_column"
                        title: "Extend"
                        active: root.activeDisplayMode === "extend"
                        onTriggered: root.applyLaptopMode("extend")
                    }
                    PresetBtn {
                        icon: "content_copy"
                        title: "Mirror"
                        active: root.activeDisplayMode === "mirror"
                        onTriggered: root.applyLaptopMode("mirror")
                    }
                    PresetBtn {
                        icon: "laptop"
                        title: "Laptop"
                        active: root.activeDisplayMode === "laptop"
                        onTriggered: root.applyLaptopMode("laptop")
                    }
                    PresetBtn {
                        icon: "monitor"
                        title: "External"
                        active: root.activeDisplayMode === "external"
                        onTriggered: root.applyLaptopMode("external")
                    }
                }

                RowLayout {
                    id: desktopPresets
                    anchors.fill: parent
                    spacing: Tokens.spacing.small
                    visible: !root.hasBuiltIn

                    PresetBtn {
                        icon: "filter_1"
                        title: "Solo"
                        active: root.activeDisplayMode === "solo"
                        onTriggered: root.applyDesktopMode("solo")
                    }
                    PresetBtn {
                        icon: "view_column"
                        title: "Enable all"
                        active: root.activeDisplayMode === "all"
                        onTriggered: root.applyDesktopMode("all")
                    }
                    PresetBtn {
                        icon: "content_copy"
                        title: "Mirror"
                        active: root.activeDisplayMode === "mirror"
                        onTriggered: root.applyDesktopMode("mirror")
                    }
                }
            }
        }

        // Selected monitor controls
        SectionHeader {
            visible: !!root.selectedMonitor
            text: root.selectedMonitor
                ? `${root.displayTitle(root.selectedMonitor)} · ${root.selectedMonitor.name}`
                : Tr.tr("Selected display")
        }

        ToggleRow {
            visible: !!root.selectedMonitor
            first: true
            text: Tr.tr("Enabled")
            subtext: root.selectedMonitor ? (root.selectedMonitor.disabled
                ? `${root.selectedMonitor.name} · Disabled`
                : (((root.selectedMonitor.width || 0) === 0 || (root.selectedMonitor.height || 0) === 0)
                    ? `${root.selectedMonitor.name} · Ghost 0×0 mode — toggle off & on to recover`
                    : `${root.selectedMonitor.width}×${root.selectedMonitor.height} @ ${Math.round(root.selectedMonitor.refreshRate)} Hz · Position ${root.selectedMonitor.x}, ${root.selectedMonitor.y}`)) : ""
            checked: !(root.selectedMonitor?.disabled ?? false)
            disabled: !root.selectedMonitor || (!root.selectedMonitor.disabled && root.enabledMonitors.length <= 1)
            onToggled: root.updateSelected({ disabled: !checked })
        }

        RowButton {
            visible: !!root.selectedMonitor && root.monitors.length > 1
            readonly property bool isPrimary: !!(root.selectedMonitor && root.primaryName === root.selectedMonitor.name)
            disabled: (root.selectedMonitor?.disabled ?? true) || isPrimary
            icon: isPrimary ? "star" : "star_outline"
            text: isPrimary ? Tr.tr("Primary display") : Tr.tr("Set as primary display")
            subtext: isPrimary
                ? Tr.tr("Remembered for this layout · Bar, games & settings")
                : ((root.selectedMonitor?.disabled ?? true)
                    ? Tr.tr("Enable this display to set it as primary")
                    : Tr.tr("Remember as primary for this layout"))
            trailingIcon: isPrimary ? "check" : "chevron_right"
            onClicked: root.setPrimaryMonitor(root.selectedMonitor.name)
        }

        // Brightness row
        ConnectedRect {
            visible: !!root.selectedMonitor
            Layout.fillWidth: true
            implicitHeight: brightnessLayout.implicitHeight + Tokens.padding.large + Tokens.padding.largeIncreased

            RowLayout {
                id: brightnessLayout

                anchors.fill: parent
                anchors.margins: Tokens.padding.largeIncreased
                anchors.topMargin: Tokens.padding.large
                spacing: Tokens.spacing.medium
                enabled: root.hasBrightness
                opacity: enabled ? 1.0 : 0.42

                Behavior on opacity {
                    Anim { type: Anim.DefaultEffects }
                }

                MaterialIcon {
                    text: root.sliderBrightness < 0.35 ? "brightness_low" : (root.sliderBrightness < 0.7 ? "brightness_medium" : "brightness_high")
                    color: Colours.palette.m3onSurfaceVariant
                    fontStyle: Tokens.font.icon.medium
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.small

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spacing.small

                        StyledText {
                            Layout.fillWidth: true
                            text: Tr.tr("Brightness")
                            font: Tokens.font.body.small
                            elide: Text.ElideRight
                        }

                        StyledText {
                            text: root.hasBrightness ? `${Math.round(root.sliderBrightness * 100)}%` : "Unavailable"
                            color: Colours.palette.m3outline
                            font: Tokens.font.body.small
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

                        StyledRect {
                            id: brightnessHandle

                            x: brightnessSlider.filledW + brightnessSlider.handleGap
                            anchors.verticalCenter: parent.verticalCenter
                            width: brightnessSlider.handleWidth
                            height: brightnessMouse.pressed ? 24 : 20
                            radius: Tokens.rounding.full
                            color: Colours.palette.m3primary

                            Behavior on height {
                                Anim { type: Anim.FastSpatial }
                            }
                        }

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
                                handleGrabbed = true;
                                root.draggingBrightness = true;
                                if (!onHandle)
                                    root.commitBrightness(posToBrightness(e.x), false);
                            }

                            onPositionChanged: e => {
                                if (!pressed || !handleGrabbed)
                                    return;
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
            }
        }

        // Resolution & Refresh Rate row
        ConnectedRect {
            visible: !!root.selectedMonitor
            Layout.fillWidth: true
            implicitHeight: modeSectionCol.implicitHeight + Tokens.padding.medium * 2

            ColumnLayout {
                id: modeSectionCol

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.small
                enabled: !(root.selectedMonitor?.disabled ?? true) && root.uniqueModes.length > 0
                opacity: enabled ? 1.0 : 0.42

                Behavior on opacity {
                    Anim { type: Anim.DefaultEffects }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.medium

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0

                        StyledText {
                            Layout.fillWidth: true
                            text: Tr.tr("Resolution & refresh rate")
                            font: Tokens.font.body.small
                            elide: Text.ElideRight
                        }

                        StyledText {
                            Layout.fillWidth: true
                            text: root.currentModeIndex >= 0
                                ? root.uniqueModes[root.currentModeIndex].label
                                : `${root.selectedMonitor?.width ?? 0}×${root.selectedMonitor?.height ?? 0} · ${Math.round(root.selectedMonitor?.refreshRate ?? 60)} Hz`
                            color: Colours.palette.m3outline
                            font: Tokens.font.label.small
                            elide: Text.ElideRight
                        }
                    }

                    IconTextButton {
                        icon: root.modesExpanded ? "expand_less" : "expand_more"
                        text: root.modesExpanded ? "Hide" : "Change"
                        inactiveColour: Colours.tPalette.m3surfaceContainerHigh
                        inactiveOnColour: Colours.palette.m3onSurface
                        horizontalPadding: Tokens.padding.medium
                        verticalPadding: Tokens.padding.extraSmall
                        onClicked: root.modesExpanded = !root.modesExpanded
                    }
                }

                StyledRect {
                    Layout.fillWidth: true
                    visible: root.modesExpanded && !(root.selectedMonitor?.disabled ?? true)
                    implicitHeight: Math.min(240, modeListCol.implicitHeight + Tokens.padding.small * 2)
                    radius: Tokens.rounding.medium
                    color: Colours.tPalette.m3surfaceContainerHighest
                    clip: true

                    Flickable {
                        anchors.fill: parent
                        anchors.margins: Tokens.padding.small
                        contentHeight: modeListCol.implicitHeight
                        interactive: contentHeight > height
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
                                    implicitHeight: modeLabel.implicitHeight + Tokens.padding.small * 2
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
                                        anchors.leftMargin: Tokens.padding.medium
                                        anchors.rightMargin: Tokens.padding.medium

                                        StyledText {
                                            id: modeLabel
                                            Layout.fillWidth: true
                                            text: modeItem.modelData.label
                                            color: modeItem.isCurrent ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurface
                                            font: Tokens.font.body.small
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
        }

        // Scale row
        ConnectedRect {
            visible: !!root.selectedMonitor
            Layout.fillWidth: true
            implicitHeight: scaleCol.implicitHeight + Tokens.padding.medium * 2

            ColumnLayout {
                id: scaleCol

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.small
                enabled: !(root.selectedMonitor?.disabled ?? true)
                opacity: enabled ? 1.0 : 0.42

                Behavior on opacity {
                    Anim { type: Anim.DefaultEffects }
                }

                StyledText {
                    text: Tr.tr("Scale")
                    font: Tokens.font.body.small
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.small

                    Repeater {
                        model: root.scalePresets

                        TextButton {
                            required property real modelData
                            readonly property bool isActive: Math.abs((root.selectedMonitor?.scale ?? 1) - modelData) < 0.04

                            Layout.fillWidth: true
                            text: `${modelData}×`
                            inactiveColour: isActive ? Colours.palette.m3primary : Colours.tPalette.m3surfaceContainerHigh
                            inactiveOnColour: isActive ? Colours.palette.m3onPrimary : Colours.palette.m3onSurface
                            horizontalPadding: Tokens.padding.small
                            verticalPadding: Tokens.padding.small
                            onClicked: root.updateSelected({ scale: modelData })
                        }
                    }
                }
            }
        }

        // Orientation row
        ConnectedRect {
            visible: !!root.selectedMonitor
            last: true
            Layout.fillWidth: true
            implicitHeight: orientCol.implicitHeight + Tokens.padding.medium * 2

            ColumnLayout {
                id: orientCol

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                spacing: Tokens.spacing.small
                enabled: !(root.selectedMonitor?.disabled ?? true)
                opacity: enabled ? 1.0 : 0.42

                Behavior on opacity {
                    Anim { type: Anim.DefaultEffects }
                }

                StyledText {
                    text: Tr.tr("Orientation")
                    font: Tokens.font.body.small
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.small

                    Repeater {
                        model: root.rotationPresets

                        StyledRect {
                            id: rotBtn

                            required property var modelData
                            readonly property bool isActive: (root.selectedMonitor?.transform ?? 0) === modelData.transform
                            readonly property bool isPortrait: modelData.chin === "left" || modelData.chin === "right"
                            readonly property color fg: isActive ? Colours.palette.m3onPrimary : Colours.palette.m3onSurface

                            Layout.fillWidth: true
                            implicitHeight: 40
                            radius: Tokens.rounding.medium
                            color: isActive ? Colours.palette.m3primary : Colours.tPalette.m3surfaceContainerHigh

                            StateLayer {
                                radius: parent.radius
                                color: rotBtn.fg
                                onClicked: root.updateSelected({ transform: rotBtn.modelData.transform })
                            }

                            Row {
                                anchors.centerIn: parent
                                spacing: Tokens.spacing.small

                                Item {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: rotBtn.isPortrait ? 16 : 24
                                    height: rotBtn.isPortrait ? 24 : 16

                                    StyledRect {
                                        anchors.fill: parent
                                        radius: 3
                                        color: "transparent"
                                        border.width: 1.5
                                        border.color: rotBtn.fg
                                    }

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

                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: rotBtn.modelData.label
                                    color: rotBtn.fg
                                    font: Tokens.font.label.medium
                                }
                            }
                        }
                    }
                }
            }
        }

        // Profiles / Reset section
        SectionHeader {
            text: Tr.tr("Profiles")
        }

        RowButton {
            first: true
            last: true
            icon: root.autoSaved ? "check_circle" : "auto_awesome"
            text: Tr.tr("Reset saved layout")
            subtext: root.autoSaved
                ? Tr.tr("Saved for this display setup · Click to reset to defaults")
                : Tr.tr("Changes auto-save per display setup · Click to reset")
            trailingIcon: "restart_alt"
            onClicked: root.resetLayout()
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
        verticalPadding: Tokens.padding.small
        onClicked: triggered()
    }
}
