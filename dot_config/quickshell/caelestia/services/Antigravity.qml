pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property string homeDir: Quickshell.env("HOME")
    readonly property string dataScript: `${homeDir}/.config/caelestia/scripts/agy-widget-data.py`
    readonly property string localLlmScript: `${homeDir}/.config/caelestia/scripts/local-llm.py`
    readonly property string kittyLauncher: `${homeDir}/.config/caelestia/scripts/launch-kitty.sh`

    property bool available: true
    property bool loading: false
    property string error: ""
    property int updatedAt: 0
    property int convUpdatedAt: 0

    // Gemini quota buckets (-1 = unknown / not yet loaded)
    property real gemini5h: -1
    property string gemini5hReset: ""
    property real geminiWeekly: -1
    property string geminiWeeklyReset: ""

    // Claude & GPT quota buckets
    property real thirdParty5h: -1
    property string thirdParty5hReset: ""
    property real thirdPartyWeekly: -1
    property string thirdPartyWeeklyReset: ""

    // Dynamic rolling daily budget (startRemaining / calendar days until weekly reset)
    property bool dailyEnabled: true
    property int dailyDaysLeft: 7
    property real dailyRemaining: -1
    property real dailyUsedWeekly: 0
    property real dailyRemainingWeekly: -1
    property real dailyBudgetWeekly: 1.0 / 7.0
    property bool dailyExceeded: false
    property string dailyReset: ""

    // Conversation lists
    property var favorites: []
    property var recent: []

    // On-demand Local LLM (Ollama + Claude Code + AnythingLLM)
    property bool ollamaInstalled: false
    property bool ollamaRunning: false
    property bool localBusy: false
    property string loadedModel: ""
    property int localVramMb: 0
    property string localDefaultModel: "gemma4:12b"
    property bool anythingLlmAvailable: false
    property bool claudeAvailable: false
    property string localLlmError: ""

    readonly property bool hasActiveChat: {
        for (let i = 0; i < favorites.length; i++)
            if (favorites[i]?.status === "active")
                return true;
        for (let i = 0; i < recent.length; i++)
            if (recent[i]?.status === "active")
                return true;
        return false;
    }

    // Live 60s clock epoch so relative timestamps & countdowns stay current
    property int nowEpoch: Math.floor(Date.now() / 1000)

    function applyPayload(raw: string): void {
        const trimmed = (raw || "").trim();
        if (!trimmed)
            return;
        try {
            const d = JSON.parse(trimmed);
            if (typeof d.available === "boolean")
                root.available = d.available;
            root.error = String(d.error || "");
            root.updatedAt = Number(d.updatedAt || 0);
            root.convUpdatedAt = Number(d.convUpdatedAt || 0);

            if (d.gemini?.fiveHour) {
                root.gemini5h = Number(d.gemini.fiveHour.remaining ?? -1);
                root.gemini5hReset = String(d.gemini.fiveHour.resetTime || "");
            }
            if (d.gemini?.weekly) {
                root.geminiWeekly = Number(d.gemini.weekly.remaining ?? -1);
                root.geminiWeeklyReset = String(d.gemini.weekly.resetTime || "");
            }
            if (d.thirdParty?.fiveHour) {
                root.thirdParty5h = Number(d.thirdParty.fiveHour.remaining ?? -1);
                root.thirdParty5hReset = String(d.thirdParty.fiveHour.resetTime || "");
            }
            if (d.thirdParty?.weekly) {
                root.thirdPartyWeekly = Number(d.thirdParty.weekly.remaining ?? -1);
                root.thirdPartyWeeklyReset = String(d.thirdParty.weekly.resetTime || "");
            }
            if (d.daily) {
                root.dailyEnabled = d.daily.enabled !== undefined ? Boolean(d.daily.enabled) : true;
                root.dailyDaysLeft = Number(d.daily.daysLeft ?? 7);
                root.dailyRemaining = Number(d.daily.remainingFraction ?? -1);
                root.dailyUsedWeekly = Number(d.daily.usedFraction ?? 0);
                root.dailyRemainingWeekly = Number(d.daily.remainingWeeklyFraction ?? -1);
                root.dailyBudgetWeekly = Number(d.daily.budgetFraction ?? (1.0 / 7.0));
                root.dailyExceeded = Boolean(d.daily.exceeded);
                root.dailyReset = String(d.daily.resetTime || "");
            }
            if (Array.isArray(d.favorites))
                root.favorites = d.favorites;
            if (Array.isArray(d.recent))
                root.recent = d.recent;
        } catch (e) {
            console.warn("Antigravity service JSON parse error:", e);
        }
    }

    function readCache(): void {
        if (readProc.running)
            return;
        readProc.command = ["python3", root.dataScript, "read"];
        readProc.running = true;
    }

    function refresh(): void {
        if (refreshProc.running)
            return;
        root.loading = true;
        refreshProc.command = ["python3", root.dataScript, "refresh"];
        refreshProc.running = true;
    }

    function refreshConversations(): void {
        if (convProc.running || refreshProc.running)
            return;
        convProc.command = ["python3", root.dataScript, "conversations"];
        convProc.running = true;
    }

    function toggleFavorite(cid: string, title: string): void {
        if (!cid || favProc.running)
            return;
        favProc.command = ["python3", root.dataScript, "toggle-fav", cid, title || ""];
        favProc.running = true;
    }

    function toggleDailyLimit(): void {
        if (dailyProc.running)
            return;
        dailyProc.command = ["python3", root.dataScript, "toggle-daily"];
        dailyProc.running = true;
    }

    function applyLocalLlmPayload(raw: string): void {
        const trimmed = (raw || "").trim();
        if (!trimmed)
            return;
        try {
            const d = JSON.parse(trimmed);
            if (typeof d.ollamaInstalled === "boolean")
                root.ollamaInstalled = d.ollamaInstalled;
            if (typeof d.ollamaRunning === "boolean")
                root.ollamaRunning = d.ollamaRunning;
            root.loadedModel = String(d.loadedModel || "");
            root.localVramMb = Number(d.vramMb || 0);
            if (d.defaultModel)
                root.localDefaultModel = String(d.defaultModel);
            if (typeof d.anythingLlmAvailable === "boolean")
                root.anythingLlmAvailable = d.anythingLlmAvailable;
            if (typeof d.claudeAvailable === "boolean")
                root.claudeAvailable = d.claudeAvailable;
            root.localLlmError = String(d.error || "");
        } catch (e) {
            console.warn("Local LLM JSON parse error:", e);
        }
    }

    function refreshLocalLlm(): void {
        if (localLlmProc.running)
            return;
        localLlmProc.command = ["python3", root.localLlmScript, "status"];
        localLlmProc.running = true;
    }

    function toggleOllama(): void {
        if (localLlmProc.running)
            return;
        root.localBusy = true;
        localLlmProc.command = ["python3", root.localLlmScript, "toggle"];
        localLlmProc.running = true;
    }

    function launchLocalClaude(): void {
        if (localLlmProc.running)
            return;
        root.localBusy = true;
        localLlmProc.command = ["python3", root.localLlmScript, "launch-claude", root.localDefaultModel];
        localLlmProc.running = true;
    }

    function launchAnythingLlm(): void {
        if (localLlmProc.running)
            return;
        root.localBusy = true;
        localLlmProc.command = ["python3", root.localLlmScript, "launch-anythingllm"];
        localLlmProc.running = true;
    }

    function launchAgy(args: list<string>): void {
        const agyCmd = `export AGY_INTERACTIVE_HOLD=1 PATH="${root.homeDir}/.local/bin:${root.homeDir}/.gemini/antigravity-cli/bin:$PATH"; exec "${root.homeDir}/.config/caelestia/scripts/agy-guarded.sh" "$@"`;
        Quickshell.execDetached([root.kittyLauncher, "bash", "-c", agyCmd, "_"].concat(args));
    }

    function launchNew(): void {
        launchAgy([]);
    }

    function launchContinue(): void {
        launchAgy(["-c"]);
    }

    function launchChat(cid: string): void {
        if (!cid)
            return;
        launchAgy(["-r", cid]);
    }

    function formatPct(frac: real): string {
        if (frac < 0)
            return "--";
        return `${Math.round(Math.max(0, Math.min(1, frac)) * 100)}%`;
    }

    function formatCountdown(isoStr: string): string {
        if (!isoStr)
            return "";
        const targetMs = Date.parse(isoStr);
        if (isNaN(targetMs))
            return "";
        const diffSec = Math.floor(targetMs / 1000) - root.nowEpoch;
        if (diffSec <= 0)
            return "Ready";
        const days = Math.floor(diffSec / 86400);
        const hrs = Math.floor((diffSec % 86400) / 3600);
        const mins = Math.floor((diffSec % 3600) / 60);
        if (days > 0)
            return `${days}d ${hrs}h`;
        if (hrs > 0)
            return `${hrs}h ${mins}m`;
        return `${Math.max(1, mins)}m`;
    }

    function formatAge(epoch: int): string {
        if (!epoch || epoch <= 0)
            return "";
        const diff = Math.max(0, root.nowEpoch - epoch);
        if (diff < 90)
            return "now";
        const mins = Math.floor(diff / 60);
        if (mins < 60)
            return `${mins}m`;
        const hrs = Math.floor(diff / 3600);
        if (hrs < 24)
            return `${hrs}h`;
        const days = Math.floor(diff / 86400);
        return `${days}d`;
    }

    function formatUpdatedAgo(): string {
        if (root.updatedAt <= 0)
            return root.loading ? "Syncing..." : "Not synced";
        const diff = Math.max(0, root.nowEpoch - root.updatedAt);
        if (diff < 60)
            return "Updated just now";
        const mins = Math.floor(diff / 60);
        if (mins < 60)
            return `Updated ${mins}m ago`;
        const hrs = Math.floor(diff / 3600);
        return `Updated ${hrs}h ago`;
    }

    function quotaColour(frac: real): color {
        if (frac < 0)
            return Colours.palette.m3outline;
        if (frac <= 0.15)
            return Colours.palette.m3error;
        if (frac <= 0.30)
            return Colours.palette.m3tertiary;
        return Colours.palette.m3primary;
    }

    Component.onCompleted: {
        readCache();
        startupRefreshTimer.start();
    }

    Timer {
        id: startupRefreshTimer
        interval: 2500
        repeat: false
        onTriggered: root.refresh()
    }

    // Periodic full quota + conversation refresh (every 10 minutes)
    Timer {
        interval: 600000
        running: true
        repeat: true
        onTriggered: root.refresh()
    }

    // Fast local conversation list refresh (every 2 minutes)
    Timer {
        interval: 120000
        running: true
        repeat: true
        onTriggered: root.refreshConversations()
    }

    // Live 60s ticker for relative timestamps and reset countdowns
    Timer {
        interval: 60000
        running: true
        repeat: true
        onTriggered: root.nowEpoch = Math.floor(Date.now() / 1000)
    }

    Process {
        id: readProc
        stdout: StdioCollector {
            onStreamFinished: root.applyPayload(text)
        }
    }

    Process {
        id: refreshProc
        stdout: StdioCollector {
            onStreamFinished: root.applyPayload(text)
        }
        onExited: {
            root.loading = false;
            root.nowEpoch = Math.floor(Date.now() / 1000);
        }
    }

    Process {
        id: convProc
        stdout: StdioCollector {
            onStreamFinished: root.applyPayload(text)
        }
        onExited: root.nowEpoch = Math.floor(Date.now() / 1000)
    }

    Process {
        id: favProc
        stdout: StdioCollector {
            onStreamFinished: root.applyPayload(text)
        }
    }

    Process {
        id: dailyProc
        stdout: StdioCollector {
            onStreamFinished: root.applyPayload(text)
        }
    }

    Process {
        id: localLlmProc
        stdout: StdioCollector {
            onStreamFinished: root.applyLocalLlmPayload(text)
        }
        onExited: root.localBusy = false
    }
}
