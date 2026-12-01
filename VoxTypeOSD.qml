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
import qs.DCommon.Widgets

PluginComponent {
    id: root

    property var popoutService: null

    property string currentState: "stopped"
    property real audioPeak: 0
    property real waveformScrollProgress: 0
    property var waveformSamples: []
    property bool stateFileCheckComplete: false
    property bool stateFileAvailable: false
    property var osdScreen: null
    property int statusFailureCount: 0
    property bool statusFailureNotified: false
    property int audioBridgeRetryCount: 0
    property bool audioBridgeFailureNotified: false

    readonly property real waveformBarWidth: 3
    readonly property real waveformSlotSpacing: 5.5
    readonly property int waveformBarCount: Math.max(2, Math.floor((waveformBars.width - root.waveformBarWidth) / root.waveformSlotSpacing) + 1)
    readonly property int baseWaveformSampleInterval: 120
    readonly property int statusFailureThreshold: 3
    readonly property int audioBridgeMaxRetries: 5
    readonly property int audioBridgeBaseRetryInterval: 1000
    readonly property int audioBridgeMaxRetryInterval: 8000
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
            root.resetAudioBridgeRetries()
            root.startAudioBridge()
            return
        }

        root.resetAudioBridgeRetries()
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

    function processErrorDetails(errorOutput, standardOutput, exitCode) {
        const errorText = String(errorOutput).trim()
        if (errorText)
            return errorText

        const outputText = String(standardOutput).trim()
        if (outputText)
            return outputText

        if (exitCode === 0)
            return I18n.tr("The process stopped unexpectedly.", "Fallback details for a VoxType OSD process that stopped without an error message")

        return I18n.tr("The command exited with code %1.", "Fallback details for a failed VoxType OSD command").arg(exitCode)
    }

    function resetStatusFailures() {
        if (root.statusFailureNotified)
            ToastService.dismissCategory("voxtype-osd-status")
        root.statusFailureCount = 0
        root.statusFailureNotified = false
    }

    function handleStatusProcessExit(exitCode, standardOutput, errorOutput) {
        if (exitCode === 0) {
            root.resetStatusFailures()
            root.updateStatus(standardOutput)
            return
        }

        if (root.stateFileAvailable)
            return

        root.statusFailureCount++
        if (root.statusFailureCount === 1)
            console.warn("VoxType OSD: status command failed with exit code", exitCode)

        if (root.statusFailureCount < root.statusFailureThreshold || root.statusFailureNotified)
            return

        root.statusFailureNotified = true
        ToastService.showError(
            I18n.tr("Unable to read VoxType status", "VoxType OSD error shown after repeated status command failures"),
            root.processErrorDetails(errorOutput, standardOutput, exitCode),
            "",
            "voxtype-osd-status"
        )
    }

    function handleCancelProcessExit(exitCode, standardOutput, errorOutput) {
        if (exitCode !== 0) {
            console.warn("VoxType OSD: cancel command failed with exit code", exitCode)
            ToastService.showError(
                I18n.tr("Failed to cancel VoxType", "VoxType OSD error shown when cancellation fails"),
                root.processErrorDetails(errorOutput, standardOutput, exitCode),
                "",
                "voxtype-osd-cancel"
            )
        }

        delayedRefresh.restart()
    }

    function resetAudioBridgeRetries() {
        audioBridgeRestartTimer.stop()
        audioBridgeStableTimer.stop()
        root.audioBridgeRetryCount = 0
        if (root.audioBridgeFailureNotified)
            ToastService.dismissCategory("voxtype-osd-audio-bridge")
        root.audioBridgeFailureNotified = false
    }

    function startAudioBridge() {
        if (root.currentState !== "recording" || audioBridgeProcess.running)
            return

        audioBridgeProcess.errorOutput = ""
        audioBridgeProcess.running = true
    }

    function handleAudioBridgeExit(exitCode, errorOutput) {
        audioBridgeStableTimer.stop()
        root.audioPeak = 0

        if (root.currentState !== "recording")
            return

        if (root.audioBridgeRetryCount >= root.audioBridgeMaxRetries) {
            if (root.audioBridgeFailureNotified)
                return

            root.audioBridgeFailureNotified = true
            const reason = root.processErrorDetails(errorOutput, "", exitCode)
            const guidance = I18n.tr("The OSD will continue without live waveform input until the next recording.", "VoxType OSD guidance after the audio bridge exhausts its retries")
            console.error("VoxType OSD: audio bridge exhausted its retry limit")
            ToastService.showError(
                I18n.tr("VoxType waveform unavailable", "VoxType OSD error shown after repeated audio bridge failures"),
                reason + "\n\n" + guidance,
                "",
                "voxtype-osd-audio-bridge"
            )
            return
        }

        const retryDelay = Math.min(root.audioBridgeBaseRetryInterval * Math.pow(2, root.audioBridgeRetryCount), root.audioBridgeMaxRetryInterval)
        root.audioBridgeRetryCount++
        audioBridgeRestartTimer.interval = retryDelay
        console.warn("VoxType OSD: audio bridge exited with code", exitCode, "- retrying in", retryDelay, "ms")
        audioBridgeRestartTimer.restart()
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
        if (statusProcess.running)
            return

        statusProcess.standardOutput = ""
        statusProcess.errorOutput = ""
        statusProcess.running = true
    }

    function cancelCurrentOperation() {
        if (!root.operationActive || cancelProcess.running)
            return

        cancelProcess.standardOutput = ""
        cancelProcess.errorOutput = ""
        cancelProcess.running = true
    }

    FileView {
        id: voxtypeStateFile
        path: root.statePath
        watchChanges: true
        printErrors: false

        onLoaded: {
            root.stateFileCheckComplete = true
            root.stateFileAvailable = true
            root.resetStatusFailures()
            root.currentState = root.normalizeStatus(text())
        }

        onLoadFailed: {
            const shouldRefresh = !root.stateFileCheckComplete || root.stateFileAvailable
            root.stateFileCheckComplete = true
            root.stateFileAvailable = false
            if (shouldRefresh)
                root.refreshStatus()
        }

        onFileChanged: reload()
    }

    Process {
        id: statusProcess

        property string standardOutput: ""
        property string errorOutput: ""

        command: ["voxtype", "status", "--format", "json", "--extended"]

        stdout: StdioCollector {
            onStreamFinished: statusProcess.standardOutput = text
        }

        stderr: StdioCollector {
            onStreamFinished: statusProcess.errorOutput = text
        }

        onExited: exitCode => root.handleStatusProcessExit(exitCode, statusProcess.standardOutput, statusProcess.errorOutput)
    }

    Process {
        id: cancelProcess

        property string standardOutput: ""
        property string errorOutput: ""

        command: ["voxtype", "record", "cancel"]

        stdout: StdioCollector {
            onStreamFinished: cancelProcess.standardOutput = text
        }

        stderr: StdioCollector {
            onStreamFinished: cancelProcess.errorOutput = text
        }

        onExited: exitCode => root.handleCancelProcessExit(exitCode, cancelProcess.standardOutput, cancelProcess.errorOutput)
    }

    Timer {
        interval: 500
        running: root.stateFileCheckComplete && !root.stateFileAvailable
        repeat: true
        onTriggered: root.refreshStatus()
    }

    Timer {
        id: delayedRefresh
        interval: 200
        repeat: false
        onTriggered: {
            if (root.stateFileAvailable) {
                voxtypeStateFile.reload()
                return
            }

            root.refreshStatus()
        }
    }

    Timer {
        interval: 5000
        running: root.stateFileCheckComplete && !root.stateFileAvailable
        repeat: true
        onTriggered: voxtypeStateFile.reload()
    }

    Process {
        id: audioBridgeProcess

        property string errorOutput: ""

        command: ["voxtype-audio-bridge"]

        stdout: SplitParser {
            splitMarker: "\n"
            onRead: line => root.handleAudioBridgeLine(line)
        }

        stderr: StdioCollector {
            onStreamFinished: audioBridgeProcess.errorOutput = text
        }

        onStarted: audioBridgeStableTimer.restart()
        onExited: exitCode => root.handleAudioBridgeExit(exitCode, audioBridgeProcess.errorOutput)
    }

    Timer {
        id: audioBridgeRestartTimer
        interval: root.audioBridgeBaseRetryInterval
        repeat: false
        onTriggered: root.startAudioBridge()
    }

    Timer {
        id: audioBridgeStableTimer
        interval: 10000
        repeat: false
        onTriggered: {
            if (root.currentState !== "recording" || !audioBridgeProcess.running)
                return

            root.audioBridgeRetryCount = 0
            root.audioBridgeFailureNotified = false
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

                        DIcon {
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
    }
}
