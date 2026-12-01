import Quickshell
import "bar"
import "capture"
import "filepicker"
import "launcher"
import "notification"
import "osd"
import "recording"
import "screenshot"
import "shortcuts"

ShellRoot {
    // The screen frame is painted inside the bar surface (see bar/Bar.qml),
    // not as its own Bottom-layer window: a Bottom-layer frame is uncovered
    // by every workspace slide.
    Bar {}
    CaptureHistory {}
    FilePicker {}
    Launcher {}
    Notification {}
    VolumeOsd {}
    BrightnessOsd {}
    LayoutOsd {}
    RecordingSetup {}
    ScreenshotOverlay {}
    Shortcuts {}

}
