import QtQuick
import qs.Commons

// Wallpaper preview card used by the Background Lock panel.
Rectangle {
  id: previewRoot

  property string source: ""
  property string label: ""
  property string placeholder: ""
  property color fg: Color.foreground

  implicitHeight: Style.space(90)
  radius: Style.space(8)
  clip: true
  color: Color.background
  border.color: Qt.darker(previewRoot.fg, 1.3)
  border.width: 1

  Image {
    id: image
    anchors.fill: parent
    source: previewRoot.source
    fillMode: Image.PreserveAspectCrop
    sourceSize.width: 640
    sourceSize.height: 180
    visible: previewRoot.source !== "" && status !== Image.Error
  }

  // Placeholder when no wallpaper is chosen or the file is unreadable.
  Text {
    anchors.centerIn: parent
    visible: !image.visible
    textFormat: Text.PlainText
    text: previewRoot.placeholder
    font.pixelSize: Style.font.caption
    font.family: Style.font.family
    color: Qt.darker(previewRoot.fg, 1.4)
  }

  Rectangle {
    anchors.bottom: parent.bottom
    width: parent.width
    height: Style.space(22)
    color: Qt.rgba(0, 0, 0, 0.55)
    Text {
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: previewRoot.label
      font.pixelSize: Style.font.caption
      font.family: Style.font.family
      color: "#ffffff"
    }
  }
}
