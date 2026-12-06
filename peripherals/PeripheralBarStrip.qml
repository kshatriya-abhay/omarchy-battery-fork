import QtQuick
import qs.Commons
import qs.Commons as Commons

// The bar's peripherals mode: each pinned device that is connected, as a
// pill holding its type glyph, a bolt while it charges, and its charge. Drawn
// as items rather than one string, because the bar font is monospaced: in
// text, the space inside a device and the one between two devices would be
// the same width. A low device's pill turns red, as its row in the popup does.
Row {
    id: strip

    property var devices: []
    property color foreground: Color.foreground
    property color urgent: Color.urgent
    property string fontFamily: Style.font.family
    property real fontSize: Style.bar.iconFont
    property int lowThreshold: 20
    property int criticalThreshold: 10

    spacing: Style.space(4)
    leftPadding: Style.space(4)

    Repeater {
        model: strip.devices
        delegate: Rectangle {
            id: device
            required property var modelData
            anchors.verticalCenter: parent.verticalCenter

            readonly property bool low: DeviceIcons.tier(modelData.pct, modelData.state,
                strip.lowThreshold, strip.criticalThreshold) > 0
            readonly property color tint: low ? strip.urgent : strip.foreground
            readonly property bool hasPct: typeof modelData.pct === "number"

            width: content.width + Style.space(8) * 2
            height: Math.round(strip.fontSize * 1.5)
            radius: height / 2
            color: Qt.rgba(tint.r, tint.g, tint.b, low ? 0.2 : 0.12)

            Behavior on color { ColorAnimation { duration: 200 } }

            Row {
                id: content
                anchors.centerIn: parent
                spacing: Style.space(3)

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: DeviceIcons.glyph(device.modelData.type)
                    color: device.tint
                    font.family: strip.fontFamily
                    font.pixelSize: strip.fontSize
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: device.modelData.state === "charging" || (!device.hasPct && device.modelData.charging)
                    text: DeviceIcons.bolt
                    color: device.tint
                    font.family: strip.fontFamily
                    font.pixelSize: Math.round(strip.fontSize * 0.8)
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: device.hasPct
                    textFormat: Text.PlainText
                    text: device.hasPct ? Commons.I18n.formatNumber(device.modelData.pct) + "%" : ""
                    color: device.tint
                    font.family: strip.fontFamily
                    font.pixelSize: strip.fontSize
                    renderType: Text.NativeRendering
                }
            }
        }
    }
}
