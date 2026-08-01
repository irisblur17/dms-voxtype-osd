pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

import qs.Common
import qs.Services
import qs.Widgets
import qs.Modules.Plugins

PluginComponent {
    id: root

    property var popoutService: null

    property string currentState: "stopped"
    property real audioPeak: 0
    property real waveformScrollProgress: 0
    property var waveformSamples: []
    property bool stateFileAvailable: false
    property var osdScreen: null

    readonly property real waveformBarWidth: 3
    readonly property real waveformSlotSpacing: 5.5
    readonly property int waveformBarCount: Math.max(2, Math.floor((waveformBars.width - root.waveformBarWidth) / root.waveformSlotSpacing) + 1)
    readonly property int baseWaveformSampleInterval: 120
    readonly property string waveformSpeed: root.pluginData?.waveformSpeed ?? "balanced"
    readonly property real waveformSpeedMultiplier: {
        switch (root.waveformSpeed) {
        case "slow":
            return 0.75
        case "fast":
            return 1.5
        default:
            return 1
        }
    }
    readonly property int waveformSampleInterval: Math.round(root.baseWaveformSampleInterval / root.waveformSpeedMultiplier)
    readonly property real waveformGain: {
        const value = Number(root.pluginData?.waveformSensitivity ?? 5)
        if (isNaN(value))
            return 5

        return Math.max(1, Math.min(10, value))
    }
    readonly property int osdWidth: {
        switch (root.pluginData?.osdWidth ?? "standard") {
        case "compact":
            return 300
        case "wide":
            return 440
        default:
            return 360
        }
    }
    readonly property real osdBottomMargin: {
        switch (root.pluginData?.bottomDistance ?? "standard") {
        case "close":
            return Theme.spacingXL * 2
        case "raised":
            return Theme.spacingXL * 5
        default:
            return Theme.spacingXL * 3
        }
    }
    readonly property bool showWhileTranscribing: root.pluginData?.showWhileTranscribing ?? true
    readonly property bool showCancelButton: root.pluginData?.showCancelButton ?? true
    readonly property bool operationActive: root.currentState === "recording" || root.currentState === "transcribing"
    readonly property bool osdActive: root.currentState === "recording" || (root.currentState === "transcribing" && root.showWhileTranscribing)
    readonly property string statePath: {
        const runtimeDir = Quickshell.env("XDG_RUNTIME_DIR")
        if (runtimeDir)
            return runtimeDir + "/voxtype/state"

        const uid = Quickshell.env("UID")
        return "/run/user/" + (uid || "1000") + "/voxtype/state"
    }

    readonly property color statusColor: Theme.primary

    onWaveformBarCountChanged: root.resetWaveform()

    onCurrentStateChanged: {
        if (currentState === "recording") {
            root.osdScreen = CompositorService.getFocusedScreen()
            root.resetWaveform()
            if (!audioBridgeProcess.running)
                audioBridgeProcess.running = true
            return
        }

        audioBridgeRestartTimer.stop()
        if (audioBridgeProcess.running)
            audioBridgeProcess.running = false

        if (currentState === "transcribing") {
            if (!root.osdScreen)
                root.osdScreen = CompositorService.getFocusedScreen()
            root.audioPeak = 0
            return
        }

        root.resetWaveform()
    }

    function normalizeStatus(rawStatus) {
        const value = String(rawStatus).trim().toLowerCase()

        if (value.includes("recording") || value.includes("streaming"))
            return "recording"
        if (value.includes("transcribing"))
            return "transcribing"
        if (value.includes("idle") || value.includes("ready"))
            return "idle"

        return "stopped"
    }

    function updateStatus(rawStatus) {
        const output = String(rawStatus).trim()

        try {
            const status = JSON.parse(output)
            const nextState = root.normalizeStatus(status["class"] || status.alt || status.text)
            if (!root.stateFileAvailable || nextState === "stopped")
                root.currentState = nextState
        } catch (error) {
            const nextState = root.normalizeStatus(output)
            if (!root.stateFileAvailable || nextState === "stopped")
                root.currentState = nextState
        }
    }

    function handleAudioBridgeLine(line) {
        const output = String(line).trim()
        if (!output)
            return

        try {
            const frame = JSON.parse(output)
            if (typeof frame.peak === "number") {
                root.audioPeak = Math.max(0, Math.min(1, frame.peak))
                return
            }

            if (frame.status === "disconnected")
                root.audioPeak = 0
        } catch (error) {
            root.audioPeak = 0
        }
    }

    function resetWaveform() {
        const samples = []
        for (let i = 0; i < root.waveformBarCount; i++)
            samples.push(0)
        root.waveformSamples = samples
        root.waveformScrollProgress = 0
        root.audioPeak = 0
    }

    function appendWaveformSample() {
        if (root.waveformSamples.length !== root.waveformBarCount)
            root.resetWaveform()

        const samples = root.waveformSamples.slice()
        const level = Math.min(1, root.audioPeak * root.waveformGain)
        samples.shift()
        samples.push(level)
        root.waveformSamples = samples
    }

    function refreshStatus() {
        if (!statusProcess.running)
            statusProcess.running = true
    }

    function cancelCurrentOperation() {
        if (!root.operationActive || cancelProcess.running)
            return

        cancelProcess.running = true
    }

    FileView {
        id: voxtypeStateFile
        path: root.statePath
        watchChanges: true
        printErrors: false

        onLoaded: {
            root.stateFileAvailable = true
            root.currentState = root.normalizeStatus(text())
        }

        onLoadFailed: {
            root.stateFileAvailable = false
            root.refreshStatus()
        }

        onFileChanged: reload()
    }

    Process {
        id: statusProcess
        command: ["/usr/bin/voxtype", "status", "--format", "json", "--extended"]

        stdout: StdioCollector {
            onStreamFinished: {
                root.updateStatus(text)
            }
        }
    }

    Process {
        id: cancelProcess
        command: ["/usr/bin/voxtype", "record", "cancel"]

        onRunningChanged: {
            if (!running)
                delayedRefresh.restart()
        }
    }

    Timer {
        interval: 500
        running: true
        repeat: true
        onTriggered: root.refreshStatus()
    }

    Timer {
        id: delayedRefresh
        interval: 200
        repeat: false
        onTriggered: root.refreshStatus()
    }

    Process {
        id: audioBridgeProcess
        command: ["/usr/bin/voxtype-audio-bridge"]

        stdout: SplitParser {
            splitMarker: "\n"
            onRead: line => root.handleAudioBridgeLine(line)
        }

        onRunningChanged: {
            if (!running && root.currentState === "recording")
                audioBridgeRestartTimer.restart()
        }
    }

    Timer {
        id: audioBridgeRestartTimer
        interval: 1000
        repeat: false
        onTriggered: {
            if (root.currentState === "recording" && !audioBridgeProcess.running)
                audioBridgeProcess.running = true
        }
    }

    SequentialAnimation {
        running: root.currentState === "recording"
        loops: Animation.Infinite

        NumberAnimation {
            target: root
            property: "waveformScrollProgress"
            from: 0
            to: 1
            duration: root.waveformSampleInterval
            easing.type: Easing.Linear
        }

        ScriptAction {
            script: {
                root.appendWaveformSample()
                root.waveformScrollProgress = 0
            }
        }
    }

    component VoxTypeStatusIcon: Item {
        id: statusIconItem

        property real size: Theme.iconSize
        readonly property real ringStrokeWidth: Math.max(2, statusIconItem.size / 12)

        implicitWidth: statusIconItem.size
        implicitHeight: statusIconItem.size

        Shape {
            id: activeRing

            anchors.fill: parent
            visible: root.operationActive
            antialiasing: true
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                strokeColor: root.statusColor
                strokeWidth: statusIconItem.ringStrokeWidth
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap

                PathAngleArc {
                    centerX: activeRing.width / 2
                    centerY: activeRing.height / 2
                    radiusX: Math.max(1, (Math.min(activeRing.width, activeRing.height) - statusIconItem.ringStrokeWidth) / 2)
                    radiusY: radiusX
                    startAngle: -90
                    sweepAngle: root.currentState === "recording" ? 360 : 270
                }
            }

            RotationAnimator on rotation {
                from: 0
                to: 360
                duration: 1000
                loops: Animation.Infinite
                running: root.currentState === "transcribing"

                onRunningChanged: {
                    if (!running)
                        activeRing.rotation = 0
                }
            }
        }
    }

    PanelWindow {
        id: recordingOsd

        screen: root.osdScreen || CompositorService.getFocusedScreen()
        visible: root.osdActive
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        WlrLayershell.namespace: "dms:voxtype-osd"
        WlrLayershell.layer: LayerShell.fromEnv("DMS_OSD_LAYER", WlrLayer.Overlay, {
            "allow": ["top", "overlay"],
            "invalidLayer": WlrLayer.Overlay,
            "label": "VoxType OSD"
        })
        WlrLayershell.exclusiveZone: -1
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        mask: Region {
            item: cancelButton
        }

        Item {
            id: recordingCard

            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: root.osdBottomMargin
            width: Math.min(root.osdWidth, parent.width - Theme.spacingL * 2)
            height: 64
            opacity: recordingOsd.visible ? 1 : 0
            scale: recordingOsd.visible ? 1 : 0.92

            ElevationShadow {
                anchors.fill: parent
                z: -1
                level: Theme.elevationLevel3
                fallbackOffset: 6
                targetRadius: recordingCard.height / 2
                targetColor: Theme.readableSurface
                borderColor: Theme.outlineMedium
                borderWidth: 1
                shadowEnabled: Theme.elevationEnabled
            }

            StyledRect {
                anchors.fill: parent
                radius: recordingCard.height / 2
                color: Theme.readableSurface
                border.width: 1
                border.color: Theme.outlineMedium

                Row {
                    anchors.fill: parent
                    anchors.margins: Theme.spacingM
                    spacing: Theme.spacingM

                    Rectangle {
                        width: 36
                        height: 36
                        anchors.verticalCenter: parent.verticalCenter
                        radius: 18
                        color: Theme.primaryHover

                        VoxTypeStatusIcon {
                            anchors.centerIn: parent
                            size: Theme.iconSizeSmall
                        }
                    }

                    Item {
                        id: waveformBars

                        width: parent.width - 36 - (root.showCancelButton ? 36 : 0) - parent.spacing * (root.showCancelButton ? 2 : 1)
                        height: 36
                        anchors.verticalCenter: parent.verticalCenter
                        clip: true

                        Repeater {
                            model: root.waveformBarCount

                            Rectangle {
                                id: waveformBar

                                required property int index
                                readonly property real level: waveformBar.index < root.waveformSamples.length ? root.waveformSamples[waveformBar.index] : 0

                                x: waveformBars.width - waveformBar.width - (root.waveformBarCount - 1 - waveformBar.index + root.waveformScrollProgress) * root.waveformSlotSpacing
                                anchors.verticalCenter: parent.verticalCenter
                                width: root.waveformBarWidth
                                height: Math.max(4, waveformBar.level * (waveformBars.height - 4))
                                radius: waveformBar.width / 2
                                color: Theme.primary
                            }
                        }
                    }

                    Rectangle {
                        id: cancelButton

                        visible: root.showCancelButton
                        width: root.showCancelButton ? 36 : 0
                        height: root.showCancelButton ? 36 : 0
                        anchors.verticalCenter: parent.verticalCenter
                        radius: 18
                        color: cancelArea.containsMouse ? Theme.errorHover : Theme.withAlpha(Theme.errorHover, 0)
                        opacity: cancelProcess.running ? 0.5 : 1

                        DankIcon {
                            anchors.centerIn: parent
                            name: "close"
                            size: Theme.iconSizeSmall
                            color: cancelArea.containsMouse ? Theme.error : Theme.surfaceText
                        }

                        MouseArea {
                            id: cancelArea

                            anchors.fill: parent
                            enabled: root.osdActive && !cancelProcess.running
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.cancelCurrentOperation()
                        }

                        Behavior on opacity {
                            NumberAnimation {
                                duration: Theme.shortDuration
                                easing.type: Theme.standardEasing
                            }
                        }
                    }
                }
            }

            Behavior on opacity {
                NumberAnimation {
                    duration: Theme.mediumDuration
                    easing.type: Theme.standardEasing
                }
            }

            Behavior on scale {
                NumberAnimation {
                    duration: Theme.mediumDuration
                    easing.type: Theme.emphasizedEasing
                }
            }
        }
    }

    Component.onCompleted: {
        root.osdScreen = CompositorService.getFocusedScreen()
        root.resetWaveform()
        root.refreshStatus()
    }
}
