// SPDX-License-Identifier: GPL-3.0-or-later
// Hintergrund: zwei weiche Lichtflecken wie im Web, optional Hintergrundbild.
// Ueber dem Bild liegt ein Schleier in der Hintergrundfarbe des Themes (oben duenner, unten dichter), damit
// Schrift und Kacheln lesbar bleiben – dunkle Themes dunkeln das Bild ab, helle hellen es auf (Ui.wallVeil1/2).
// Laesst das Theme kein Bild zu (Hoher Kontrast, Ui.wallOk), wird es gar nicht erst geladen.
import QtQuick
import QtQuick.Shapes

Item {
    id: bg
    property string wallpaper: ""
    property bool veil: true                     // false: Bild pur (Vorschau in den Einstellungen)
    property bool fx: true
    property bool fxRunning: true
    property bool fxCompact: false
    readonly property bool allowed: Ui.wallOk || !veil
    readonly property bool showing: allowed && img.status === Image.Ready

    Rectangle { anchors.fill: parent; color: Ui.c.bgMain }
    Shape {
        anchors.fill: parent
        visible: img.opacity < 1
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: bg.width * 0.15; centerY: 0; focalX: centerX; focalY: centerY
                centerRadius: Math.max(bg.width * 1.2, bg.height * 0.9) * 0.6
                GradientStop { position: 0; color: Ui.c.bgRadial1 }
                GradientStop { position: 1; color: Ui.alpha(Ui.c.bgRadial1, 0) }
            }
            PathRectangle { x: 0; y: 0; width: bg.width; height: bg.height }
        }
        ShapePath {
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: bg.width; centerY: bg.height; focalX: centerX; focalY: centerY
                centerRadius: Math.max(bg.width * 0.9, bg.height * 0.8) * 0.55
                GradientStop { position: 0; color: Ui.c.bgRadial2 }
                GradientStop { position: 1; color: Ui.alpha(Ui.c.bgRadial2, 0) }
            }
            PathRectangle { x: 0; y: 0; width: bg.width; height: bg.height }
        }
    }
    Image {
        id: img
        anchors.fill: parent
        source: bg.allowed ? bg.wallpaper : ""
        sourceSize: Qt.size(Math.max(1, Math.ceil(bg.width)), Math.max(1, Math.ceil(bg.height)))   // nie groesser als noetig im Speicher
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        opacity: bg.showing ? 1 : 0              // bis das Bild da ist (oder wenn es fehlt): Hintergrund des Themes
        Behavior on opacity { NumberAnimation { duration: 350; easing.type: Easing.OutQuad } }
    }
    Rectangle {
        anchors.fill: parent
        visible: bg.veil
        opacity: img.opacity
        gradient: Gradient {
            GradientStop { position: 0; color: Ui.wallVeil1 }
            GradientStop { position: 1; color: Ui.wallVeil2 }
        }
    }
    Loader {
        anchors.fill: parent
        active: bg.fx && !!(Ui.c.fxScene)
        sourceComponent: Component {
            ThemeFx {
                running: bg.fxRunning
                hasWallpaper: bg.showing
                compact: bg.fxCompact
            }
        }
    }
}
