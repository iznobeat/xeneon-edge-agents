import QtQuick
import Quickshell.Services.Pipewire

Item {
    readonly property var peaks: meter.peaks || []
    readonly property real peak: meter.peak || 0

    PwObjectTracker {
        objects: Pipewire.defaultAudioSink !== null ? [Pipewire.defaultAudioSink] : []
    }

    PwNodePeakMonitor {
        id: meter

        node: Pipewire.defaultAudioSink
    }
}
