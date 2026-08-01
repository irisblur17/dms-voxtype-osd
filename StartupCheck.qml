import QtQuick

import qs.Common

QtObject {
    function check(done) {
        Proc.runCommand("voxTypeOsd.startupCheck.voxtype", ["sh", "-c", "command -v voxtype >/dev/null 2>&1"], (_stdout, exitCode) => {
            if (exitCode !== 0) {
                done({
                    "title": I18n.tr("VoxType is required", "VoxType OSD startup error when the VoxType executable is missing"),
                    "details": I18n.tr("Install VoxType and ensure the voxtype command is available on PATH, then re-enable VoxType OSD.", "Instructions shown when VoxType OSD cannot find the VoxType executable")
                })
                return
            }

            Proc.runCommand("voxTypeOsd.startupCheck.audioBridge", ["sh", "-c", "command -v voxtype-audio-bridge >/dev/null 2>&1"], (_bridgeStdout, bridgeExitCode) => {
                if (bridgeExitCode !== 0) {
                    done({
                        "title": I18n.tr("VoxType audio bridge is required", "VoxType OSD startup error when the audio bridge executable is missing"),
                        "details": I18n.tr("Install voxtype-audio-bridge and ensure its command is available on PATH, then re-enable VoxType OSD.", "Instructions shown when VoxType OSD cannot find the audio bridge executable")
                    })
                    return
                }

                done(null)
            })
        })
    }
}
