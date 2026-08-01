import QtQuick

import qs.Common
import qs.Widgets
import qs.Modules.Plugins

PluginSettings {
    id: root

    pluginId: "voxTypeOsd"

    StyledText {
        width: parent.width
        text: I18n.tr("Waveform", "VoxType OSD settings section for waveform behavior")
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Font.Bold
        color: Theme.surfaceText
    }

    SelectionSetting {
        settingKey: "waveformSpeed"
        label: I18n.tr("Waveform speed", "VoxType OSD waveform movement speed setting")
        description: I18n.tr("Choose how quickly waveform columns move across the OSD", "Description for the VoxType OSD waveform speed setting")
        options: [
            {
                "label": I18n.tr("Slow (0.75×)", "Slow VoxType OSD waveform speed option"),
                "value": "slow"
            },
            {
                "label": I18n.tr("Balanced (1×)", "Default VoxType OSD waveform speed option"),
                "value": "balanced"
            },
            {
                "label": I18n.tr("Fast (1.5×)", "Fast VoxType OSD waveform speed option"),
                "value": "fast"
            }
        ]
        defaultValue: "balanced"
    }

    SliderSetting {
        settingKey: "waveformSensitivity"
        label: I18n.tr("Waveform sensitivity", "VoxType OSD microphone waveform sensitivity setting")
        description: I18n.tr("Adjust how strongly the waveform responds to microphone input", "Description for the VoxType OSD waveform sensitivity setting")
        defaultValue: 5
        minimum: 1
        maximum: 10
        leftIcon: "volume_down"
        rightIcon: "volume_up"
    }

    StyledText {
        width: parent.width
        text: I18n.tr("Appearance", "VoxType OSD settings section for appearance")
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Font.Bold
        color: Theme.surfaceText
    }

    SelectionSetting {
        settingKey: "osdWidth"
        label: I18n.tr("OSD width", "VoxType OSD width setting")
        description: I18n.tr("Choose the horizontal size of the OSD", "Description for the VoxType OSD width setting")
        options: [
            {
                "label": I18n.tr("Compact", "Compact VoxType OSD width option"),
                "value": "compact"
            },
            {
                "label": I18n.tr("Standard", "Default VoxType OSD width option"),
                "value": "standard"
            },
            {
                "label": I18n.tr("Wide", "Wide VoxType OSD width option"),
                "value": "wide"
            }
        ]
        defaultValue: "standard"
    }

    SelectionSetting {
        settingKey: "bottomDistance"
        label: I18n.tr("Bottom distance", "VoxType OSD distance from the bottom of the screen setting")
        description: I18n.tr("Choose how far the OSD sits above the bottom edge", "Description for the VoxType OSD bottom distance setting")
        options: [
            {
                "label": I18n.tr("Close", "Close-to-edge VoxType OSD position option"),
                "value": "close"
            },
            {
                "label": I18n.tr("Standard", "Default VoxType OSD position option"),
                "value": "standard"
            },
            {
                "label": I18n.tr("Raised", "Raised VoxType OSD position option"),
                "value": "raised"
            }
        ]
        defaultValue: "standard"
    }

    StyledText {
        width: parent.width
        text: I18n.tr("Behavior", "VoxType OSD settings section for behavior")
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Font.Bold
        color: Theme.surfaceText
    }

    ToggleSetting {
        settingKey: "showWhileTranscribing"
        label: I18n.tr("Show while transcribing", "VoxType OSD visibility during transcription setting")
        description: I18n.tr("Keep the OSD visible after recording while VoxType transcribes", "Description for the VoxType OSD visibility during transcription setting")
        defaultValue: true
    }

    ToggleSetting {
        settingKey: "showCancelButton"
        label: I18n.tr("Show cancel button", "VoxType OSD cancel button visibility setting")
        description: I18n.tr("Show the button that cancels the current recording or transcription", "Description for the VoxType OSD cancel button visibility setting")
        defaultValue: true
    }
}
