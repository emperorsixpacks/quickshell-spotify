import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Mpris
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Effects
import qs.CustomTheme

PanelWindow {
    id: root

    WlrLayershell.layer: WlrLayer.Overlay
    exclusionMode: WlrLayershell.Ignore
    WlrLayershell.keyboardFocus: root.pinned ? WlrKeyboardFocus.None : WlrKeyboardFocus.OnDemand

    // The layer-shell window is a fixed, transparent canvas. Only the card inside it is resized,
    // so mouse coordinates stay stable while dragging (no waiting on compositor configure events).
    property real winW: 364
    property real winH: 644
    property real baseTop: 62
    property real baseRight: 24
    property bool resizing: false
    // compact header when the user asked for lyrics, or there is not enough height for a decent cover
    readonly property bool compact: lyricsMode || (winH - 44 - 378) < 130
    readonly property real fs: Math.round(Math.max(0.85, Math.min(1.35, winW / 364)) * 20) / 20
    mask: Region { item: card }
    color: "transparent"
    anchors { top: true; left: true; right: true; bottom: true }

    // ---------- open / close ----------
    property bool isOpen: false
    property bool pinned: false
    property bool showWindow: false
    visible: showWindow
    onIsOpenChanged: if (isOpen) showWindow = true

    property real currentTopMargin: isOpen ? baseTop : -(winH + 80)
    Behavior on currentTopMargin {
        enabled: !root.resizing
        NumberAnimation {
            duration: 420
            easing.type: Easing.OutQuint
            onRunningChanged: if (!running && !root.isOpen) root.showWindow = false
        }
    }

    HyprlandFocusGrab {
        windows: [root]
        active: root.isOpen && root.showWindow && !root.pinned
        onCleared: root.isOpen = false
    }
    Shortcut { sequence: "Escape"; onActivated: {
        if (root.previewOpen) root.previewOpen = false
        else if (root.shareMode) root.exitShare()
        else { root.pinned = false; root.isOpen = false }
    } }
    Shortcut { sequence: "L"; onActivated: root.lyricsMode = !root.lyricsMode }
    Shortcut { sequence: "Space"; onActivated: if (root.player) root.player.togglePlaying() }

    IpcHandler {
        target: "spotify"
        function toggle(): void { root.isOpen = !root.isOpen }
        function open(): void { root.isOpen = true }
        function close(): void { root.pinned = false; root.isOpen = false }
        function pin(): void { root.pinned = !root.pinned; if (root.pinned) root.isOpen = true }
        function size(w: int, h: int): void { root.winW = Math.max(250, Math.min(700, w)); root.winH = Math.max(290, Math.min(960, h)) }
        function share(): void { root.lyricsMode = true; root.shareMode = true }
        function pick(i: int): void { root.toggleLine(i) }
        function preview(): void { if (root.selected.length > 0) root.previewOpen = true }
        function exportImage(copy: bool): void { root.runShare(copy) }
        function viz(): void { root.vizOn = !root.vizOn }
        function lyrics(): void { root.lyricsMode = !root.lyricsMode }
        function theme(): void { root.artTheme = !root.artTheme }
    }

    // ---------- player state ----------
    property var player: {
        const list = Mpris.players.values
        let fallback = null
        for (let i = 0; i < list.length; i++) {
            const p = list[i]
            if (p.identity === "Spotify" || (p.dbusName || "").indexOf("spotify") !== -1) return p
            if (!fallback) fallback = p
        }
        return fallback
    }
    property string title: player ? player.trackTitle : ""
    property string artist: player ? player.trackArtist : ""
    property string album: player ? player.trackAlbum : ""
    property string artUrl: player ? player.trackArtUrl : ""
    onArtUrlChanged: if (artUrl === "") artHue = "transparent"

    // ---- colours taken from the cover art (falls back to the shell theme) ----
    property bool artTheme: true
    property color artHue: "transparent"      // dominant colour of the cover, set by the sampler
    readonly property bool hasArtHue: artTheme && artHue.a > 0
    property color accent: hasArtHue ? Qt.hsla(artHue.hslHue, Math.min(1, Math.max(0.45, artHue.hslSaturation)), 0.7, 1) : Theme.primary
    property color bgCol: hasArtHue ? Qt.hsla(artHue.hslHue, Math.min(0.45, artHue.hslSaturation), 0.11, 1) : Theme.background
    property color fg: hasArtHue ? Qt.hsla(artHue.hslHue, 0.25, 0.93, 1) : Theme.on_background
    Behavior on accent { ColorAnimation { duration: 500 } }
    Behavior on bgCol { ColorAnimation { duration: 500 } }
    Behavior on fg { ColorAnimation { duration: 500 } }
    // length can briefly read 0 right after a track change; fall back to the raw MPRIS metadata
    property real length: {
        if (!player) return 0
        if (player.length > 0) return player.length
        const m = player.metadata ? Number(player.metadata["mpris:length"]) : 0
        return m > 0 ? m / 1000000 : 0
    }
    property real rawPosition: player ? player.position : 0
    // never show a position past the end (stale value from the previous track)
    property real position: length > 0 ? Math.max(0, Math.min(rawPosition, length)) : rawPosition
    property bool playing: player ? player.isPlaying : false
    property bool lyricsMode: false
    onLyricsModeChanged: if (!lyricsMode) exitShare()
    // narrow popup: drop the Player/Lyrics switch and share button, keep the plain player
    readonly property bool small: winW < 330
    onSmallChanged: if (small) { lyricsMode = false; exitShare() }

    // ---------- audio visualizer (cava over PipeWire) ----------
    property bool vizOn: false
    property var vizBars: (new Array(24)).fill(0)
    readonly property string cavaConfig:
        "[general]\nbars = 24\nframerate = 60\nautosens = 1\nsensitivity = 140\nlower_cutoff_freq = 40\nhigher_cutoff_freq = 14000\n"
      + "[input]\nmethod = pulse\nsource = auto\n"
      + "[output]\nmethod = raw\nraw_target = /dev/stdout\ndata_format = ascii\nascii_max_range = 100\n"
      + "bar_delimiter = 59\nframe_delimiter = 10\n"
      + "[smoothing]\nnoise_reduction = 55\nmonstercat = 1\nwaves = 0\n"
    Process {
        id: cava
        running: root.vizOn && root.isOpen && root.playing
        command: ["sh", "-c", 'cfg="${XDG_RUNTIME_DIR:-/tmp}/qs-spotify-cava.conf"; printf "%s" "$1" > "$cfg"; exec cava -p "$cfg"', "sh", root.cavaConfig]
        stdout: SplitParser {
            onRead: function (line) {
                const p = line.split(";")
                const a = []
                for (let i = 0; i < 24; i++) a.push(parseInt(p[i]) || 0)
                root.vizBars = a
            }
        }
        onExited: function (code) {
            root.vizBars = (new Array(24)).fill(0)
            if (code === 127) { root.vizOn = false; root.showToast("Install cava to use the visualizer") }
        }
    }

    // ---------- sharing lyrics as an image ----------
    property bool shareMode: false
    property var selected: []
    property bool previewOpen: false
    property string toast: ""
    function toggleLine(i) {
        const a = selected.slice()
        const k = a.indexOf(i)
        if (k >= 0) a.splice(k, 1); else if (a.length < 6) a.push(i)
        a.sort(function (x, y) { return x - y })
        selected = a
    }
    function quoteText() {
        return selected.map(function (i) { return lines[i] ? lines[i].text : "" }).filter(function (t) { return t.trim() !== "" }).join("\n")
    }
    function exitShare() { shareMode = false; selected = []; previewOpen = false }
    function showToast(t) { toast = t; toastTimer.restart() }
    Timer { id: toastTimer; interval: 3000; onTriggered: root.toast = "" }

    property string shareDir: Quickshell.env("HOME") + "/Pictures/Lyrics"
    property bool pendingCopy: false
    function runShare(copy) {
        pendingCopy = copy
        mkdirProc.running = true
    }
    Process { id: mkdirProc; command: ["mkdir", "-p", root.shareDir]; onExited: root.grabCard() }
    function grabCard() {
        const safe = (artist + " - " + title).replace(/[\/\\:*?"<>|]/g, "")
        const path = shareDir + "/" + safe + " - " + Qt.formatDateTime(new Date(), "yyyyMMdd-HHmmss") + ".png"
        shareCardItem.grabToImage(function (res) {
            if (!res.saveToFile(path)) { root.showToast("Couldn't save the image"); return }
            notifyProc.command = root.pendingCopy
                ? ["sh", "-c", "wl-copy --type image/png < \"$1\"; notify-send -a Spotify -i \"$1\" 'Lyric image copied' \"$2\"", "sh", path, artist + " - " + title]
                : ["sh", "-c", "notify-send -a Spotify -i \"$1\" 'Lyric image saved' \"$1\"", "sh", path]
            notifyProc.running = true
            root.showToast(root.pendingCopy ? "Copied to clipboard ✓" : "Saved to Pictures/Lyrics ✓")
        }, Qt.size(1080, 1350))
    }
    Process { id: notifyProc }

    Timer {
        interval: 250
        repeat: true
        running: root.isOpen && root.playing
        onTriggered: if (root.player) root.player.positionChanged()
    }

    function fmt(s) {
        s = Math.max(0, Math.floor(s))
        return Math.floor(s / 60) + ":" + ("0" + (s % 60)).slice(-2)
    }

    // ---------- lyrics (lrclib.net) ----------
    property var lines: []
    property bool synced: false
    property string lyricsState: "idle"
    property int currentLine: -1
    property string lastKey: ""

    onTitleChanged: { fetchLyrics(); if (player) player.positionChanged() }
    onArtistChanged: fetchLyrics()

    function parseLrc(lrc) {
        const out = []
        const re = /^\[(\d+):(\d+(?:\.\d+)?)\]\s*(.*)$/
        lrc.split("\n").forEach(function (l) {
            const m = re.exec(l.trim())
            if (m) out.push({ t: parseInt(m[1]) * 60 + parseFloat(m[2]), text: m[3] })
        })
        return out
    }
    function applyResult(r) {
        if (r && r.syncedLyrics) {
            lines = parseLrc(r.syncedLyrics); synced = true; lyricsState = "ok"
        } else if (r && r.plainLyrics) {
            lines = r.plainLyrics.split("\n").map(function (t) { return { t: -1, text: t } })
            synced = false; lyricsState = "ok"
        } else { lines = []; lyricsState = "none" }
    }
    function getJson(url, cb) {
        const x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE) return
            let data = null
            if (x.status === 200) { try { data = JSON.parse(x.responseText) } catch (e) {} }
            cb(data)
        }
        x.open("GET", url)
        x.setRequestHeader("User-Agent", "quickshell-spotify-widget")
        x.send()
    }
    function fetchLyrics() {
        const key = artist + "|" + title
        if (!title || key === lastKey) return
        lastKey = key
        exitShare()
        lines = []; currentLine = -1; lyricsState = "loading"
        const clean = title.replace(/\s*[-(\[].*$/, "").trim()
        const base = "https://lrclib.net/api/"
        const q = "artist_name=" + encodeURIComponent(artist) + "&track_name=" + encodeURIComponent(title)
                + "&album_name=" + encodeURIComponent(album) + "&duration=" + Math.round(length)
        getJson(base + "get?" + q, function (r) {
            if (key !== lastKey) return
            if (r) { applyResult(r); return }
            getJson(base + "search?q=" + encodeURIComponent(artist + " " + clean), function (list) {
                if (key !== lastKey) return
                let best = null
                if (list && list.length) best = list.find(function (x) { return x.syncedLyrics }) || list[0]
                applyResult(best)
            })
        })
    }
    onPositionChanged: {
        if (!synced || lines.length === 0) return
        let idx = -1
        for (let i = 0; i < lines.length; i++) { if (lines[i].t <= position + 0.2) idx = i; else break }
        if (idx !== currentLine) currentLine = idx
    }

    // =====================================================================
    //  UI
    // =====================================================================
    Item {
        id: card
        width: root.winW
        height: root.winH
        x: root.width - root.winW - root.baseRight
        y: root.currentTopMargin


        // rounded mask shared by the background layers
        Rectangle { id: shape; anchors.fill: parent; radius: 22; color: root.bgCol }
        Rectangle { id: shapeMask; anchors.fill: parent; radius: 22; layer.enabled: true; visible: false }

        // backdrop: the blur is drawn larger than the card and clipped to its rounded shape,
        // so the blur's soft edge falls outside the card and the card edge stays crisp
        Item {
            id: bgClip
            anchors.fill: parent
            layer.enabled: true
            layer.effect: MultiEffect { maskEnabled: true; maskSource: shapeMask }
            Image {
                id: bgSrc
                anchors.fill: parent
                anchors.margins: -60
                source: root.artUrl
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                visible: false
            }
            Canvas {
                id: sampler
                width: 32; height: 32
                visible: false
                renderTarget: Canvas.Image
                Connections { target: bgSrc; function onStatusChanged() { if (bgSrc.status === Image.Ready) sampler.requestPaint() } }
                onPaint: {
                    if (bgSrc.status !== Image.Ready) return
                    const ctx = getContext("2d")
                    ctx.clearRect(0, 0, 32, 32)
                    ctx.drawImage(bgSrc, 0, 0, 32, 32)
                    const d = ctx.getImageData(0, 0, 32, 32).data
                    let r = 0, g = 0, b = 0, w = 0
                    for (let i = 0; i < d.length; i += 4) {
                        const R = d[i] / 255, G = d[i + 1] / 255, B = d[i + 2] / 255
                        const mx = Math.max(R, G, B), mn = Math.min(R, G, B)
                        const l = (mx + mn) / 2
                        const sat = mx === mn ? 0 : (mx - mn) / (1 - Math.abs(2 * l - 1))
                        // favour vivid mid-tone pixels, ignore near black / white
                        const wt = sat * sat * (1 - Math.abs(2 * l - 1)) + 0.002
                        r += R * wt; g += G * wt; b += B * wt; w += wt
                    }
                    if (w > 0) root.artHue = Qt.rgba(r / w, g / w, b / w, 1)
                }
            }
            MultiEffect {
                anchors.fill: parent
                anchors.margins: -60
                source: bgSrc
                blurEnabled: true
                blur: 1.0
                blurMax: 64
                brightness: -0.38
                saturation: 0.35
                opacity: bgSrc.status === Image.Ready ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 600 } }
            }
            // darkening wash for legibility
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.15) }
                    GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.55) }
                }
            }
        }

        // drag the whole card from any empty spot (buttons, lists and edges handle their own mouse)
        MouseArea {
            id: dragArea
            anchors.fill: parent
            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.ArrowCursor
            property real gx: 0
            property real gy: 0
            property real sr: 0
            property real st: 0
            onPressed: function (m) {
                const g = mapToItem(null, m.x, m.y)
                gx = g.x; gy = g.y; sr = root.baseRight; st = root.baseTop
                root.resizing = true
            }
            onReleased: root.resizing = false
            onCanceled: root.resizing = false
            onPositionChanged: function (m) {
                if (!pressed) return
                const g = mapToItem(null, m.x, m.y)
                root.baseRight = Math.round(Math.max(0, Math.min(root.width - root.winW, sr - (g.x - gx))))
                root.baseTop = Math.round(Math.max(0, Math.min(root.height - root.winH, st + (g.y - gy))))
            }
        }

        // ------------------- empty state -------------------
        ColumnLayout {
            visible: !root.player
            anchors.centerIn: parent
            spacing: 10
            Text {
                Layout.alignment: Qt.AlignHCenter
                text: ""
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 56
                color: root.accent
                opacity: 0.5
            }
            Text {
                Layout.alignment: Qt.AlignHCenter
                text: "Nothing playing"
                color: root.fg
                font.family: Theme.fontFamily
                font.pixelSize: 16
                opacity: 0.7
            }
        }

        // ------------------- main content -------------------
        Item {
            id: content
            visible: !!root.player
            anchors.fill: parent
            anchors.margins: 22

            // top bar: label + lyrics toggle
            Item {
                id: topBar
                width: parent.width
                height: 24
                // Player / Lyrics switch
                Rectangle {
                    id: modeSwitch
                    visible: !root.small
                    readonly property int seg: root.winW < 330 ? 34 : 64
                    anchors.verticalCenter: parent.verticalCenter
                    width: seg * 2; height: 24; radius: 12
                    color: Qt.rgba(1, 1, 1, 0.1)
                    Rectangle {
                        x: root.lyricsMode ? modeSwitch.seg : 0
                        width: modeSwitch.seg; height: 24; radius: 12
                        color: root.accent
                        Behavior on x { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                    }
                    Row {
                        Item {
                            width: modeSwitch.seg; height: 24
                            Text {
                                anchors.centerIn: parent
                                renderType: Text.NativeRendering
                                text: root.winW < 330 ? "\uf001" : "Player"
                                font.family: root.winW < 330 ? "JetBrainsMono Nerd Font" : "Fira Sans"
                                font.weight: Font.DemiBold
                                font.pixelSize: 11
                                color: root.lyricsMode ? "white" : root.bgCol
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.lyricsMode = false }
                        }
                        Item {
                            width: modeSwitch.seg; height: 24
                            Text {
                                anchors.centerIn: parent
                                renderType: Text.NativeRendering
                                text: root.winW < 330 ? "\uf10d" : "Lyrics"
                                font.family: root.winW < 330 ? "JetBrainsMono Nerd Font" : "Fira Sans"
                                font.weight: Font.DemiBold
                                font.pixelSize: 11
                                color: root.lyricsMode ? root.bgCol : "white"
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.lyricsMode = true }
                        }
                    }
                }
                // visualizer toggle
                Rectangle {
                    id: vizBtn
                    anchors.right: shareBtn.visible ? shareBtn.left : pinBtn.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    width: 24; height: 24; radius: 12
                    color: root.vizOn ? root.accent : Qt.rgba(1, 1, 1, 0.1)
                    Behavior on color { ColorAnimation { duration: 200 } }
                    Text {
                        anchors.centerIn: parent
                        text: "\uf080"
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 12
                        color: root.vizOn ? root.bgCol : root.fg
                    }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.vizOn = !root.vizOn }
                }
                Rectangle {
                    id: shareBtn
                    visible: !root.small && root.lyricsState === "ok"
                    anchors.right: pinBtn.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    width: 24; height: 24; radius: 12
                    color: root.shareMode ? root.accent : Qt.rgba(1, 1, 1, 0.1)
                    Behavior on color { ColorAnimation { duration: 200 } }
                    Text {
                        anchors.centerIn: parent
                        text: "\uf1e0"
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 12
                        color: root.shareMode ? root.bgCol : root.fg
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { if (root.shareMode) root.exitShare(); else { root.lyricsMode = true; root.shareMode = true } }
                    }
                }
                Rectangle {
                    id: pinBtn
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 24; height: 24; radius: 12
                    color: root.pinned ? root.accent : Qt.rgba(1, 1, 1, 0.1)
                    Behavior on color { ColorAnimation { duration: 200 } }
                    Text {
                        anchors.centerIn: parent
                        text: "\uf08d"
                        rotation: root.pinned ? 0 : 45
                        Behavior on rotation { NumberAnimation { duration: 200 } }
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 12
                        color: root.pinned ? root.bgCol : root.fg
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.pinned = !root.pinned
                    }
                }
            }

            // ---- header: art + title (animates between big and compact) ----
            Item {
                id: header
                anchors.top: topBar.bottom
                anchors.topMargin: 14
                width: parent.width
                height: root.lyricsMode ? 46 : (root.compact ? 70 : artSize + 80)
                Behavior on height { NumberAnimation { duration: 450; easing.type: Easing.OutQuint } }

                readonly property real artSize: root.lyricsMode ? 0 : (root.compact ? 70
                    : Math.round(Math.max(80, Math.min(content.width - 20, 380, content.height * 0.38, content.height - 378))))

                Item {
                    id: artBox
                    width: header.artSize
                    height: header.artSize
                    x: root.compact ? 0 : (header.width - width) / 2
                    y: 0
                    opacity: root.lyricsMode ? 0 : 1
                    visible: opacity > 0.01
                    Behavior on opacity { NumberAnimation { duration: 250 } }
                    Behavior on width  { NumberAnimation { duration: 450; easing.type: Easing.OutQuint } }
                    Behavior on height { NumberAnimation { duration: 450; easing.type: Easing.OutQuint } }
                    Behavior on x      { NumberAnimation { duration: 450; easing.type: Easing.OutQuint } }

                    // gentle "breathing" when paused
                    scale: root.playing ? 1.0 : 0.94
                    Behavior on scale { NumberAnimation { duration: 500; easing.type: Easing.OutBack } }

                    Rectangle {
                        id: artRect
                        anchors.fill: parent
                        radius: root.compact ? 12 : 18
                        color: Qt.rgba(1, 1, 1, 0.08)
                        Behavior on radius { NumberAnimation { duration: 450 } }
                        Rectangle { id: artMask; anchors.fill: parent; radius: parent.radius; layer.enabled: true; visible: false }
                        Image {
                            id: artImg
                            anchors.fill: parent
                            source: root.artUrl
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            smooth: true
                            visible: false
                        }
                        MultiEffect {
                            anchors.fill: parent
                            source: artImg
                            maskEnabled: true
                            maskSource: artMask
                            opacity: artImg.status === Image.Ready ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 350 } }
                        }
                        // visualizer: dark fade + bars, clipped to the cover's rounded corners
                        Item {
                            anchors.fill: parent
                            opacity: root.vizOn ? 1 : 0
                            visible: opacity > 0.01
                            Behavior on opacity { NumberAnimation { duration: 250 } }
                            layer.enabled: true
                            layer.effect: MultiEffect { maskEnabled: true; maskSource: artMask }
                            Rectangle {
                                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                                height: Math.min(parent.height * 0.5, 110)
                                gradient: Gradient {
                                    GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.0) }
                                    GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.72) }
                                }
                            }
                            Viz {
                                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                                anchors.leftMargin: 14; anchors.rightMargin: 14; anchors.bottomMargin: 12
                                height: Math.min(56, parent.height * 0.28)
                                col: "white"
                            }
                        }
                        Text {
                            anchors.centerIn: parent
                            visible: artImg.status !== Image.Ready
                            text: ""
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: header.artSize * 0.35
                            color: root.accent
                            opacity: 0.4
                        }
                    }
                }

                Column {
                    id: meta
                    spacing: 3
                    x: root.compact ? (root.lyricsMode ? 0 : header.artSize + 16) : 0
                    y: root.compact ? (root.lyricsMode ? 0 : (header.artSize - height) / 2) : header.artSize + 18
                    width: root.compact ? header.width - (root.lyricsMode ? 0 : header.artSize + 16) : header.width
                    Behavior on x { NumberAnimation { duration: 450; easing.type: Easing.OutQuint } }
                    Behavior on y { NumberAnimation { duration: 450; easing.type: Easing.OutQuint } }
                    Behavior on width { NumberAnimation { duration: 450; easing.type: Easing.OutQuint } }

                    Text {
                        width: parent.width
                        text: root.title
                        color: "white"
                        font.family: Theme.fontFamily
                        font.pixelSize: root.compact ? 16 * root.fs : 21 * root.fs
                        font.weight: Font.Bold
                        elide: Text.ElideRight
                        horizontalAlignment: root.compact ? Text.AlignLeft : Text.AlignHCenter
                    }
                    Text {
                        width: parent.width
                        text: root.artist
                        color: root.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: root.compact ? 12 * root.fs : 14 * root.fs
                        elide: Text.ElideRight
                        horizontalAlignment: root.compact ? Text.AlignLeft : Text.AlignHCenter
                    }
                }
            }

            // ---- progress ----
            Item {
                id: progress
                anchors.top: header.bottom
                anchors.topMargin: 6
                width: parent.width
                height: 40
                property bool dragging: false
                property real dragFrac: 0
                readonly property real frac: dragging ? dragFrac
                    : (root.length > 0 ? Math.min(1, root.position / root.length) : 0)

                Rectangle {
                    id: track
                    y: 8
                    width: parent.width
                    height: hover.containsMouse || progress.dragging ? 6 : 4
                    radius: height / 2
                    color: Qt.rgba(1, 1, 1, 0.18)
                    Behavior on height { NumberAnimation { duration: 120 } }
                    Rectangle {
                        width: parent.width * progress.frac
                        height: parent.height
                        radius: parent.radius
                        color: root.accent
                    }
                    Rectangle {
                        visible: hover.containsMouse || progress.dragging
                        x: parent.width * progress.frac - width / 2
                        anchors.verticalCenter: parent.verticalCenter
                        width: 13; height: 13; radius: 7
                        color: "white"
                    }
                }
                MouseArea {
                    id: hover
                    x: 0; y: 0
                    width: parent.width; height: 24
                    hoverEnabled: true
                    enabled: root.player && root.player.canSeek
                    cursorShape: Qt.PointingHandCursor
                    function frac(m) { return Math.max(0, Math.min(1, m / width)) }
                    onPressed: function (m) { progress.dragging = true; progress.dragFrac = frac(m.x) }
                    onPositionChanged: function (m) { if (pressed) progress.dragFrac = frac(m.x) }
                    onReleased: { root.player.position = progress.dragFrac * root.length; progress.dragging = false }
                }
                Text {
                    anchors.left: parent.left; y: 22
                    text: root.fmt(progress.dragging ? progress.dragFrac * root.length : root.position)
                    color: "white"; opacity: 0.6
                    font.family: Theme.fontFamily; font.pixelSize: 11
                }
                Text {
                    anchors.right: parent.right; y: 22
                    text: root.length > 0 ? root.fmt(root.length) : "-:--"
                    color: "white"; opacity: 0.6
                    font.family: Theme.fontFamily; font.pixelSize: 11
                }
            }

            // ---- controls ----
            Item {
                id: controls
                anchors.top: progress.bottom
                anchors.topMargin: 2
                width: parent.width
                height: 64

                component Glyph: Item {
                    id: g
                    property string glyph
                    property bool active: false
                    property bool dim: false
                    property int size: 18
                    signal clicked()
                    width: root.winW < 304 ? 32 : 40; height: 40
                    scale: ma.pressed ? 0.85 : (ma.containsMouse ? 1.12 : 1.0)
                    Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutQuad } }
                    Text {
                        anchors.centerIn: parent
                        text: g.glyph
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: g.size
                        color: g.active ? root.accent : "white"
                        opacity: g.dim ? 0.3 : (g.active ? 1 : 0.8)
                    }
                    MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: g.clicked() }
                }

                Row {
                    anchors.centerIn: parent
                    spacing: root.winW < 304 ? 4 : 14

                    Glyph {
                        anchors.verticalCenter: parent.verticalCenter
                        glyph: ""
                        active: root.player && root.player.shuffle
                        dim: !(root.player && root.player.shuffleSupported)
                        onClicked: if (root.player && root.player.shuffleSupported) root.player.shuffle = !root.player.shuffle
                    }
                    Glyph {
                        anchors.verticalCenter: parent.verticalCenter
                        glyph: ""; size: 22
                        onClicked: root.player.previous()
                    }
                    // big play/pause
                    Rectangle {
                        id: playBtn
                        anchors.verticalCenter: parent.verticalCenter
                        width: 60; height: 60; radius: 30
                        color: root.accent
                        scale: pma.pressed ? 0.92 : (pma.containsMouse ? 1.06 : 1.0)
                        Behavior on scale { NumberAnimation { duration: 120 } }
                        Text {
                            anchors.centerIn: parent
                            anchors.horizontalCenterOffset: root.playing ? 0 : 2
                            text: root.playing ? "" : ""
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 22
                            color: root.bgCol
                        }
                        MouseArea { id: pma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.player.togglePlaying() }
                    }
                    Glyph {
                        anchors.verticalCenter: parent.verticalCenter
                        glyph: ""; size: 22
                        onClicked: root.player.next()
                    }
                    Glyph {
                        anchors.verticalCenter: parent.verticalCenter
                        glyph: (root.player && root.player.loopState === MprisLoopState.Track) ? "" : ""
                        active: root.player && root.player.loopState !== MprisLoopState.None
                        dim: !(root.player && root.player.loopSupported)
                        onClicked: {
                            if (!(root.player && root.player.loopSupported)) return
                            const s = root.player.loopState
                            root.player.loopState = s === MprisLoopState.None ? MprisLoopState.Playlist
                                : (s === MprisLoopState.Playlist ? MprisLoopState.Track : MprisLoopState.None)
                        }
                    }
                }
            }

            // ---- visualizer strip (lyrics view has no cover to draw on) ----
            Item {
                id: vizStrip
                anchors.top: controls.bottom
                width: parent.width
                height: root.vizOn && root.lyricsMode ? 36 : 0
                clip: true
                Behavior on height { NumberAnimation { duration: 250; easing.type: Easing.OutCubic } }
                Viz { anchors.fill: parent; anchors.topMargin: 4; anchors.bottomMargin: 6 }
            }

            // ---- lyrics ----
            Item {
                id: lyricsBox
                visible: height > 70
                anchors.top: vizStrip.bottom
                anchors.topMargin: 8
                anchors.bottom: parent.bottom
                width: parent.width

                Rectangle { // top hairline
                    width: parent.width; height: 1
                    color: Qt.rgba(1, 1, 1, 0.12)
                }

                Text {
                    anchors.centerIn: parent
                    visible: root.lyricsState !== "ok"
                    text: root.lyricsState === "loading" ? "Finding lyrics…"
                        : root.lyricsState === "none" ? "No lyrics for this one  ♪" : ""
                    color: "white"; opacity: 0.45
                    font.family: Theme.fontFamily; font.pixelSize: 14
                }

                Rectangle {
                    id: shareBar
                    z: 5
                    visible: root.shareMode
                    anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                    anchors.bottomMargin: 4
                    height: 46; radius: 14
                    color: "#0d0d11"
                    border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.14)
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14; anchors.rightMargin: 8
                        spacing: 8
                        Text {
                            visible: root.winW >= 300
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            renderType: Text.NativeRendering
                            text: root.selected.length === 0 ? "Pick up to 6 lines" : root.selected.length + " selected"
                            color: "white"; opacity: 0.8
                            font.family: Theme.fontFamily; font.pixelSize: 13
                            elide: Text.ElideRight
                        }
                        Item { visible: root.winW < 300; Layout.fillWidth: true }
                        Rectangle {
                            Layout.preferredWidth: 64; Layout.minimumWidth: 64; Layout.preferredHeight: 30; radius: 15
                            color: Qt.rgba(1, 1, 1, 0.12)
                            Text { anchors.centerIn: parent; text: "Cancel"; renderType: Text.NativeRendering; color: "white"; font.family: Theme.fontFamily; font.pixelSize: 12 }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.exitShare() }
                        }
                        Rectangle {
                            Layout.preferredWidth: 84; Layout.minimumWidth: 84; Layout.preferredHeight: 30; radius: 15
                            color: root.selected.length > 0 ? root.accent : Qt.rgba(1, 1, 1, 0.14)
                            Text { anchors.centerIn: parent; text: "Preview"; renderType: Text.NativeRendering; color: root.selected.length > 0 ? root.bgCol : Qt.rgba(1, 1, 1, 0.45); font.family: "Fira Sans"; font.pixelSize: 12; font.weight: Font.Bold }
                            MouseArea {
                                anchors.fill: parent
                                enabled: root.selected.length > 0
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.previewOpen = true
                            }
                        }
                    }
                }

                Rectangle { id: fadeMask; anchors.fill: parent; visible: false; layer.enabled: true
                    gradient: Gradient {
                        GradientStop { position: 0.0;  color: "#00000000" }
                        GradientStop { position: 0.2;  color: "#ff000000" }
                        GradientStop { position: 0.8;  color: "#ff000000" }
                        GradientStop { position: 1.0;  color: "#00000000" }
                    }
                }

                ListView {
                    id: lyricView
                    anchors.fill: parent
                    anchors.topMargin: 6
                    visible: root.lyricsState === "ok"
                    model: root.lines
                    clip: true
                    spacing: 14
                    boundsBehavior: Flickable.StopAtBounds
                    Behavior on contentY {
                        enabled: root.synced
                        NumberAnimation { duration: 600; easing.type: Easing.OutCubic }
                    }
                    function followCurrent() {
                        if (root.shareMode) return
                        if (!root.synced || root.currentLine < 0) return
                        const it = itemAtIndex(root.currentLine)
                        if (!it) { positionViewAtIndex(root.currentLine, ListView.Center); return }
                        contentY = it.y + it.height / 2 - height * 0.4
                    }
                    Connections {
                        target: root
                        function onCurrentLineChanged() { lyricView.followCurrent() }
                    }
                    onCountChanged: Qt.callLater(followCurrent)
                    header: Item { width: 1; height: root.synced ? lyricView.height * 0.38 : 20 }
                    footer: Item { width: 1; height: (root.synced ? lyricView.height * 0.6 : 20) + (root.shareMode ? 60 : 0) }

                    layer.enabled: true
                    layer.effect: MultiEffect { maskEnabled: true; maskSource: fadeMask }

                    delegate: Item {
                        id: row
                        width: lyricView.width
                        height: lineText.implicitHeight + 4
                        readonly property bool cur: !root.synced || index === root.currentLine
                        readonly property int dist: root.synced ? Math.abs(index - root.currentLine) : 0
                        readonly property bool sel: root.selected.indexOf(index) >= 0

                        Rectangle {
                            anchors.fill: lineText
                            anchors.margins: -8
                            anchors.leftMargin: -12; anchors.rightMargin: -12
                            radius: 12
                            color: row.sel ? root.accent : "white"
                            opacity: row.sel ? 0.28 : (root.shareMode ? 0.05 : 0)
                            border.width: row.sel ? 1 : 0
                            border.color: root.accent
                            Behavior on opacity { NumberAnimation { duration: 150 } }
                        }
                        Text {
                            id: lineText
                            width: parent.width * 0.9
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: modelData.text === "" ? "♪" : modelData.text
                            wrapMode: Text.WordWrap
                            horizontalAlignment: Text.AlignHCenter
                            font.family: Theme.fontFamily
                            font.pixelSize: 17 * root.fs
                            color: "white"
                            transformOrigin: Item.Center
                            scale: root.synced && row.cur && !root.shareMode ? 1.14 : 1.0
                            opacity: root.shareMode ? (row.sel ? 1.0 : 0.75) : (!root.synced ? 0.85 : (row.cur ? 1.0 : Math.max(0.18, 0.5 - row.dist * 0.1)))
                            Behavior on opacity { NumberAnimation { duration: 350 } }
                            Behavior on scale { NumberAnimation { duration: 350; easing.type: Easing.OutCubic } }
                        }
                        MouseArea {
                            anchors.fill: parent
                            enabled: root.shareMode || (root.synced && root.player && root.player.canSeek)
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { if (root.shareMode) root.toggleLine(index); else root.player.position = modelData.t }
                        }
                    }
                }
            }
        }


        component Viz: Item {
            id: vz
            property color col: root.accent
            readonly property int n: root.vizBars.length
            readonly property real gap: 4
            readonly property real bw: Math.max(2, (width - (n - 1) * gap) / n)
            Repeater {
                model: root.vizBars
                Rectangle {
                    x: index * (vz.bw + vz.gap)
                    width: vz.bw
                    height: Math.max(vz.bw, vz.height * Math.pow(Math.min(1, modelData / 100), 0.85))
                    y: vz.height - height
                    radius: width / 2
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Qt.rgba(vz.col.r, vz.col.g, vz.col.b, 1.0) }
                        GradientStop { position: 1.0; color: Qt.rgba(vz.col.r, vz.col.g, vz.col.b, 0.35) }
                    }
                    Behavior on height { NumberAnimation { duration: 55; easing.type: Easing.OutQuad } }
                }
            }
        }

        // brief message (e.g. "Install cava ...")
        Rectangle {
            z: 25
            visible: root.toast !== "" && !root.previewOpen
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height - 64
            width: gToast.implicitWidth + 28; height: 30; radius: 15
            color: root.accent
            Text { id: gToast; anchors.centerIn: parent; text: root.toast; color: root.bgCol; font.family: "Fira Sans"; font.weight: Font.DemiBold; font.pixelSize: 12 }
        }

        // ------------------- share card (rendered to PNG) -------------------
        component ShareCard: Item {
            id: sc
            property string quote
            property string art
            property string title
            property string artist
            width: 720; height: 900
            Rectangle { anchors.fill: parent; color: "#0e0e12" }
            Image { id: scBg; anchors.fill: parent; source: sc.art; fillMode: Image.PreserveAspectCrop; visible: false }
            MultiEffect {
                anchors.fill: parent; source: scBg
                blurEnabled: true; blur: 1.0; blurMax: 64
                brightness: -0.22; saturation: 0.7
            }
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.30) }
                    GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.62) }
                }
            }
            Text {
                x: 60; y: 56
                text: "\u201c"
                font.family: "serif"; font.pixelSize: 140; font.bold: true
                color: "white"; opacity: 0.35
            }
            Text {
                x: 64; y: 150; width: 592; height: 520
                text: sc.quote
                color: "white"
                font.family: "Fira Sans"; font.weight: Font.Bold; font.pixelSize: 58
                lineHeight: 1.18
                wrapMode: Text.WordWrap
                verticalAlignment: Text.AlignVCenter
                fontSizeMode: Text.Fit; minimumPixelSize: 26
            }
            Rectangle { x: 64; y: 724; width: 592; height: 1; color: "white"; opacity: 0.25 }
            Item {
                x: 64; y: 752; width: 592; height: 96
                Rectangle { id: scArtMask; width: 96; height: 96; radius: 14; layer.enabled: true; visible: false }
                Image { id: scArt; width: 96; height: 96; source: sc.art; fillMode: Image.PreserveAspectCrop; visible: false }
                MultiEffect { width: 96; height: 96; source: scArt; maskEnabled: true; maskSource: scArtMask }
                Column {
                    x: 116; anchors.verticalCenter: parent.verticalCenter
                    width: 592 - 116 - 60
                    spacing: 6
                    Text { width: parent.width; text: sc.title; color: "white"; font.family: "Fira Sans"; font.weight: Font.Bold; font.pixelSize: 30; elide: Text.ElideRight }
                    Text { width: parent.width; text: sc.artist; color: "white"; opacity: 0.7; font.family: Theme.fontFamily; font.pixelSize: 24; elide: Text.ElideRight }
                }
                Text {
                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    text: "\uf1bc"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 46
                    color: "white"; opacity: 0.9
                }
            }
        }

        // ------------------- share preview overlay -------------------
        Item {
            id: preview
            z: 15
            anchors.fill: parent
            visible: root.previewOpen
            opacity: root.previewOpen ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 180 } }

            Rectangle { anchors.fill: parent; radius: 22; color: Qt.rgba(0.03, 0.03, 0.04, 0.95) }
            MouseArea { anchors.fill: parent }   // swallow clicks

            readonly property real sc: Math.max(0.1, Math.min((card.width - 40) / 720, (card.height - 40 - 64) / 900))
            Item {
                id: pw
                x: (card.width - 720 * preview.sc) / 2
                y: 20
                width: 720; height: 900
                scale: preview.sc
                transformOrigin: Item.TopLeft
                ShareCard {
                    id: shareCardItem
                    quote: root.quoteText()
                    art: root.artUrl
                    title: root.title
                    artist: root.artist
                }
            }

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                y: card.height - 52
                spacing: 10
                component Pill: Rectangle {
                    property string label
                    property bool primary: false
                    signal clicked()
                    width: 96; height: 34; radius: 17
                    color: primary ? root.accent : Qt.rgba(1, 1, 1, 0.14)
                    scale: pm.pressed ? 0.94 : 1
                    Behavior on scale { NumberAnimation { duration: 100 } }
                    Text { anchors.centerIn: parent; renderType: Text.NativeRendering; text: parent.label; color: parent.primary ? root.bgCol : "white"; font.family: "Fira Sans"; font.pixelSize: 13; font.weight: parent.primary ? Font.Bold : Font.DemiBold }
                    MouseArea { id: pm; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: parent.clicked() }
                }
                Pill { label: "Back"; onClicked: root.previewOpen = false }
                Pill { label: "Save"; onClicked: root.runShare(false) }
                Pill { label: "Copy"; primary: true; onClicked: root.runShare(true) }
            }

            Rectangle {
                visible: root.toast !== ""
                anchors.horizontalCenter: parent.horizontalCenter
                y: card.height - 96
                width: toastText.implicitWidth + 28; height: 30; radius: 15
                color: root.accent
                Text { id: toastText; anchors.centerIn: parent; text: root.toast; color: root.bgCol; font.family: "Fira Sans"; font.pixelSize: 12; font.weight: Font.Bold }
            }
        }

        // ------------------- resize zones (all edges + corners) -------------------
        component Zone: MouseArea {
            id: z
            property int sx: 0   // -1 left, 1 right
            property int sy: 0   // -1 top, 1 bottom
            property bool edge: false
            hoverEnabled: true
            cursorShape: (sx !== 0 && sy !== 0) ? (sx * sy > 0 ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor)
                       : (sx !== 0 ? Qt.SizeHorCursor : Qt.SizeVerCursor)
            property real gx: 0
            property real gy: 0
            property real sw: 0
            property real sh: 0
            property real sr: 0
            property real st: 0
            z: 30
            onPressed: function (m) {
                const g = mapToItem(null, m.x, m.y)
                gx = g.x; gy = g.y
                sw = root.winW; sh = root.winH; sr = root.baseRight; st = root.baseTop
                root.resizing = true
            }
            onReleased: root.resizing = false
            onCanceled: root.resizing = false
            onDoubleClicked: { root.winW = 364; root.winH = 644; root.baseTop = 62; root.baseRight = 24 }
            onPositionChanged: function (m) {
                if (!pressed) return
                const g = mapToItem(null, m.x, m.y)
                const dx = g.x - gx, dy = g.y - gy
                const minW = 250, maxW = 700, minH = 290, maxH = 960
                if (sx === 1) {              // right edge: right side moves, left stays put
                    let nw = Math.max(minW, Math.min(maxW, sw + dx))
                    let nr = sr - (nw - sw)
                    if (nr < 0) { nr = 0; nw = sw + sr }
                    root.winW = Math.round(nw); root.baseRight = Math.round(nr)
                } else if (sx === -1) {      // left edge: right side stays put
                    root.winW = Math.round(Math.max(minW, Math.min(maxW, Math.min(sw - dx, root.width - sr))))
                    root.baseRight = sr
                }
                if (sy === 1) {              // bottom edge
                    root.winH = Math.round(Math.max(minH, Math.min(maxH, Math.min(sh + dy, root.height - st))))
                    root.baseTop = st
                } else if (sy === -1) {      // top edge: bottom stays put
                    let nh = Math.max(minH, Math.min(maxH, sh - dy))
                    let nt = st - (nh - sh)
                    if (nt < 0) { nt = 0; nh = sh + st }
                    root.winH = Math.round(nh); root.baseTop = Math.round(nt)
                }
            }
            // faint highlight on hover
            Rectangle {
                anchors.fill: parent
                anchors.margins: z.edge ? 3 : 0
                radius: 3
                color: "white"
                opacity: z.containsMouse || z.pressed ? 0.28 : 0
                visible: z.edge
                Behavior on opacity { NumberAnimation { duration: 120 } }
            }
        }

        readonly property int ez: 10   // edge thickness
        readonly property int cz: 20   // corner size
        Zone { sx: -1; edge: true; anchors { left: parent.left; top: parent.top; bottom: parent.bottom; topMargin: card.cz; bottomMargin: card.cz } width: card.ez }
        Zone { sx: 1;  edge: true; anchors { right: parent.right; top: parent.top; bottom: parent.bottom; topMargin: card.cz; bottomMargin: card.cz } width: card.ez }
        Zone { sy: -1; edge: true; anchors { top: parent.top; left: parent.left; right: parent.right; leftMargin: card.cz; rightMargin: card.cz } height: card.ez }
        Zone { sy: 1;  edge: true; anchors { bottom: parent.bottom; left: parent.left; right: parent.right; leftMargin: card.cz; rightMargin: card.cz } height: card.ez }
        Zone { sx: -1; sy: -1; anchors { left: parent.left; top: parent.top } width: card.cz; height: card.cz }
        Zone { sx: 1;  sy: -1; anchors { right: parent.right; top: parent.top } width: card.cz; height: card.cz }
        Zone { sx: -1; sy: 1;  anchors { left: parent.left; bottom: parent.bottom } width: card.cz; height: card.cz }
        Zone { sx: 1;  sy: 1;  anchors { right: parent.right; bottom: parent.bottom } width: card.cz; height: card.cz }
    }
}
