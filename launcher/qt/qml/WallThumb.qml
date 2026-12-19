// SPDX-License-Identifier: GPL-3.0-or-later
// Vorschaubild in Einstellungen → Design → Hintergrund: ein Bild aus share/Wallpapers oder (ohne source) der
// Hintergrund des Themes. an = Haekchen + aktive Farbe, wie bei den Knoepfen daneben.
import QtQuick
import VS

Focusable {
    id: wt
    property string source: ""                   // leer: Hintergrund des Themes
    property string text: ""
    property bool on: false
    sound: "toggle"
    width: 120 * Ui.f
    height: Math.round(width * 9 / 16) + cap.height

    Rectangle {
        anchors.fill: parent
        color: wt.on ? Ui.c.surfaceActive : Ui.c.surfaceCard
    }
    Item {
        id: pic
        x: 2; y: 2
        width: parent.width - 4
        height: parent.height - cap.height - 2
        clip: true
        Background { anchors.fill: parent; wallpaper: wt.source; veil: false; fxRunning: false; fxCompact: true }
    }
    Item {
        id: cap
        anchors.bottom: parent.bottom
        width: parent.width
        height: 28 * Ui.f
        Txt {
            anchors.verticalCenter: parent.verticalCenter
            x: 8 * Ui.f
            width: parent.width - 16 * Ui.f
            text: (wt.on ? "✓ " : "") + wt.text
            color: wt.on ? Ui.c.pillOnText : Ui.c.textPrimary
            font.pixelSize: 13 * Ui.f
            elide: Text.ElideRight
        }
    }
    Rectangle {
        anchors.fill: parent
        color: "transparent"
        border.width: 2
        border.color: wt.focused ? Ui.c.borderFocus : "transparent"
    }
}
