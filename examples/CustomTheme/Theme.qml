pragma Singleton
import QtQuick
import Quickshell

// Minimal theme for quickshell-spotify. Only needed if you don't already have a
// `CustomTheme/Theme.qml` singleton (ML4W dotfiles ship one). Edit the colours to taste.
QtObject {
    readonly property string fontFamily: "Fira Sans"
    property color background: "#0d0d0f"
    property color on_background: "#e0e0e5"
    property color primary: "#c8c8d0"
}
