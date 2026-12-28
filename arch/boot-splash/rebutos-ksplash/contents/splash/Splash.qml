// The last picture of the boot animation (= the wallpaper) with rising sparks, until the
// desktop, which shows the same picture, is there.
import QtQuick

Rectangle {
    id: root
    property int stage
    color: "black"

    Image {
        anchors.fill: parent
        source: "file:///usr/share/gts7xl-bootanim/wallpaper.jpg"
        fillMode: Image.PreserveAspectCrop
        asynchronous: false
    }

    Repeater {
        model: 36
        Rectangle {
            id: spark
            readonly property real seed: Math.random()
            readonly property real size: 2 + 3 * Math.random()
            readonly property int time: 2600 + 2600 * Math.random()
            x: root.width * (0.12 + 0.76 * seed)
            width: size; height: size; radius: size / 2
            color: Qt.rgba(1, 0.45 + 0.25 * seed, 0.18, 1)
            opacity: 0
            SequentialAnimation {
                running: true
                loops: Animation.Infinite
                PauseAnimation { duration: 900 * spark.seed }
                ParallelAnimation {
                    NumberAnimation {
                        target: spark; property: "y"; duration: spark.time
                        from: root.height * (0.75 + 0.2 * spark.seed); to: root.height * (0.2 + 0.3 * spark.seed)
                        easing.type: Easing.OutSine
                    }
                    SequentialAnimation {
                        NumberAnimation { target: spark; property: "opacity"; to: 0.9; duration: spark.time * 0.3 }
                        NumberAnimation { target: spark; property: "opacity"; to: 0; duration: spark.time * 0.7 }
                    }
                }
            }
        }
    }
}
