import QtQuick
import QtQuick.Layouts
import "../../../theme"
import "../../../services"
import "."

// Application mixer for the sound sheet: one scrollable row per application,
// grouped from the pactl sink-inputs by AudioService. The viewport caps at
// three rows so a browser with many tabs cannot grow the sheet past the screen;
// fewer applications shrink the viewport instead of leaving an empty box.
ColumnLayout {
    id: root

    // The groups to render. Defaults to the live service view; a test config
    // can bind fake groups to it.
    property var groups: AudioService.streamGroups
    property int maxRows: 3
    // Ceiling passed to every row's slider (AudioService.maxVolume when the
    // sound sheet is the caller).
    property real maxValue: 100

    readonly property int rowHeight: 82
    readonly property int rowSpacing: 2
    readonly property int viewportMargin: 4
    readonly property int appCount: root.groups ? root.groups.length : 0
    readonly property int visibleRows: Math.min(root.maxRows, root.appCount)
    readonly property int viewportHeight: root.visibleRows > 0
        ? root.visibleRows * root.rowHeight
          + (root.visibleRows - 1) * root.rowSpacing
          + 2 * root.viewportMargin
        : 0

    signal muteClicked(string key)
    signal volumeMoved(string key, real value)
    signal volumeDragStarted(string key, real value)
    signal volumeDragUpdated(string key, real value)
    signal volumeWheelMoved(string key, real value)

    visible: root.appCount > 0
    Layout.fillWidth: true
    spacing: 12

    // Stable row model. A ListModel is updated in place while the application
    // set is unchanged, so a subscriber refresh does not recreate the delegates
    // (which would drop a slider drag in progress). Only a new or closed
    // application rebuilds the list.
    ListModel {
        id: groupModel
    }

    function rowRecord(group) {
        return {
            appKey: group.key,
            appName: group.appName,
            appSubtitle: group.count === 1
                ? (group.mediaName || "1 stream")
                : group.count + " streams",
            appIcon: group.iconName,
            appVolume: group.volume,
            appMuted: group.muted,
            appCorked: group.corked
        };
    }

    function syncModel() {
        const groups = root.groups || [];

        let sameSet = groupModel.count === groups.length;
        if (sameSet) {
            for (let i = 0; i < groups.length; i++) {
                if (groupModel.get(i).appKey !== groups[i].key) {
                    sameSet = false;
                    break;
                }
            }
        }

        if (sameSet) {
            for (let i = 0; i < groups.length; i++)
                root.updateRow(i, groups[i]);
            return;
        }

        groupModel.clear();
        for (let i = 0; i < groups.length; i++)
            groupModel.append(root.rowRecord(groups[i]));
    }

    function updateRow(index, group) {
        const row = groupModel.get(index);
        const record = root.rowRecord(group);
        for (const role of Object.keys(record)) {
            if (row[role] !== record[role])
                groupModel.setProperty(index, role, record[role]);
        }
    }

    onGroupsChanged: root.syncModel()
    Component.onCompleted: root.syncModel()

    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        Text {
            Layout.fillWidth: true
            text: "Applications"
            color: Colors.onSurface
            font.family: Typography.barFont
            font.pixelSize: Typography.size.labelMedium
            font.weight: Typography.weight.bold
        }

        Text {
            text: root.appCount + (root.appCount === 1 ? " app" : " apps")
            color: Colors.onSurfaceVariant
            font.family: Typography.barFont
            font.pixelSize: Typography.size.labelSmall
        }
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: root.viewportHeight
        radius: Dimensions.radius.medium
        color: Colors.withAlpha(Colors.surfaceContainerLowest, 0.5)
        border.width: 1
        border.color: Colors.withAlpha(Colors.outlineVariant, 0.14)
        clip: true

        ListView {
            id: streamList

            anchors.fill: parent
            anchors.margins: root.viewportMargin
            clip: true
            spacing: root.rowSpacing
            boundsBehavior: Flickable.StopAtBounds
            model: groupModel

            delegate: AudioStreamRow {
                required property string appKey
                required property string appName
                required property string appSubtitle
                required property string appIcon
                required property int appVolume
                required property bool appMuted
                required property bool appCorked

                width: streamList.width
                height: root.rowHeight
                groupKey: appKey
                title: appName
                subtitle: appSubtitle
                iconName: appIcon
                level: appVolume
                muted: appMuted
                corked: appCorked
                maxValue: root.maxValue

                onMuteClicked: key => root.muteClicked(key)
                onVolumeMoved: (key, value) => root.volumeMoved(key, value)
                onVolumeDragStarted: (key, value) => root.volumeDragStarted(key, value)
                onVolumeDragUpdated: (key, value) => root.volumeDragUpdated(key, value)
                onVolumeWheelMoved: (key, value) => root.volumeWheelMoved(key, value)
            }
        }
    }
}
