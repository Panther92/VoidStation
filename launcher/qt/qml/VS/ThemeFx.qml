// SPDX-License-Identifier: GPL-3.0-or-later
// Festliche Hintergrund-Effekte fuer Themes mit --fx-scene (z. B. xmas-2026*).
// Nutzt ausschliesslich QtQuick und QtQuick.Shapes (OpenGL + Software-Renderer).
// Ein einzelner Takt (t) treibt Lichterglanz, Polarlicht, Sterne und Schneefall/Funken an.
import QtQuick
import QtQuick.Shapes

Item {
    id: fx
    property string scene: Ui.c.fxScene || ""
    property bool running: true
    property bool hasWallpaper: false
    property bool compact: false

    readonly property bool isNordic: scene === "nordic"
    readonly property bool isHearth: scene === "hearth"
    readonly property bool isClassic: scene === "classic" || scene === "classic-light"
    readonly property bool isLight: scene === "classic-light"
    readonly property bool showGarland: isClassic || isHearth

    readonly property color colSnow: Ui.c.fxSnow || "#b8f4efe6"
    readonly property color colStar: Ui.c.fxStar || "#d9ffecb3"
    readonly property color colGlow: Ui.c.fxGlow || "#33f2c76e"
    readonly property color colHorizon: Ui.c.fxHorizon || "#b80f261d"
    readonly property color colLight1: Ui.c.fxLight1 || "#ffe299"
    readonly property color colLight2: Ui.c.fxLight2 || "#ef636b"
    readonly property color colLight3: Ui.c.fxLight3 || "#6edba0"

    // Deterministische Partikel-Liste (3 Tiefenebenen)
    readonly property var particles: [
        { x: 0.04, s: 0.036, p: 0.05, r: 2.2, d: 0.012, a: 0.50 },
        { x: 0.09, s: 0.052, p: 0.34, r: 3.1, d: 0.018, a: 0.78 },
        { x: 0.14, s: 0.029, p: 0.68, r: 1.8, d: 0.010, a: 0.42 },
        { x: 0.19, s: 0.046, p: 0.18, r: 2.7, d: 0.015, a: 0.68 },
        { x: 0.24, s: 0.060, p: 0.51, r: 3.6, d: 0.021, a: 0.84 },
        { x: 0.29, s: 0.033, p: 0.82, r: 2.0, d: 0.011, a: 0.46 },
        { x: 0.34, s: 0.048, p: 0.29, r: 2.9, d: 0.016, a: 0.72 },
        { x: 0.39, s: 0.038, p: 0.63, r: 2.4, d: 0.013, a: 0.56 },
        { x: 0.44, s: 0.055, p: 0.09, r: 3.3, d: 0.019, a: 0.80 },
        { x: 0.49, s: 0.031, p: 0.44, r: 1.9, d: 0.010, a: 0.45 },
        { x: 0.54, s: 0.050, p: 0.75, r: 3.0, d: 0.017, a: 0.74 },
        { x: 0.59, s: 0.035, p: 0.12, r: 2.2, d: 0.012, a: 0.52 },
        { x: 0.64, s: 0.058, p: 0.58, r: 3.4, d: 0.020, a: 0.82 },
        { x: 0.69, s: 0.030, p: 0.91, r: 1.9, d: 0.011, a: 0.44 },
        { x: 0.74, s: 0.047, p: 0.24, r: 2.8, d: 0.015, a: 0.70 },
        { x: 0.79, s: 0.040, p: 0.66, r: 2.5, d: 0.014, a: 0.60 },
        { x: 0.84, s: 0.054, p: 0.37, r: 3.2, d: 0.018, a: 0.76 },
        { x: 0.89, s: 0.032, p: 0.79, r: 2.0, d: 0.010, a: 0.48 },
        { x: 0.94, s: 0.045, p: 0.15, r: 2.7, d: 0.015, a: 0.66 },
        { x: 0.97, s: 0.037, p: 0.55, r: 2.3, d: 0.012, a: 0.54 },
        { x: 0.12, s: 0.042, p: 0.93, r: 2.5, d: 0.014, a: 0.62 },
        { x: 0.27, s: 0.034, p: 0.40, r: 2.1, d: 0.011, a: 0.48 },
        { x: 0.42, s: 0.057, p: 0.86, r: 3.5, d: 0.020, a: 0.80 },
        { x: 0.57, s: 0.039, p: 0.31, r: 2.3, d: 0.013, a: 0.56 },
        { x: 0.72, s: 0.051, p: 0.71, r: 3.0, d: 0.017, a: 0.72 },
        { x: 0.82, s: 0.028, p: 0.07, r: 1.7, d: 0.009, a: 0.40 },
        { x: 0.36, s: 0.044, p: 0.49, r: 2.6, d: 0.015, a: 0.64 },
        { x: 0.66, s: 0.041, p: 0.19, r: 2.4, d: 0.014, a: 0.58 }
    ]

    readonly property var stars: [
        { x: 0.10, y: 0.13, r: 5.5, ph: 0.2 },
        { x: 0.19, y: 0.08, r: 3.8, ph: 1.1 },
        { x: 0.29, y: 0.18, r: 4.5, ph: 2.3 },
        { x: 0.38, y: 0.11, r: 3.6, ph: 3.4 },
        { x: 0.44, y: 0.06, r: 4.2, ph: 0.8 },
        { x: 0.57, y: 0.07, r: 4.0, ph: 2.9 },
        { x: 0.65, y: 0.15, r: 5.0, ph: 1.6 },
        { x: 0.75, y: 0.09, r: 3.9, ph: 4.1 },
        { x: 0.84, y: 0.17, r: 5.2, ph: 0.5 },
        { x: 0.92, y: 0.11, r: 4.0, ph: 2.0 }
    ]

    readonly property int bulbCount: 11

    // Einheitliche Animations-Uhr (wie LoadSplash.qml)
    property real t: 12.5
    NumberAnimation on t {
        from: 0; to: 1000
        duration: 1000000
        running: fx.running && fx.visible
        loops: Animation.Infinite
    }

    function garlandY(frac) {
        var u = frac * 2 - 1
        return height * (0.018 + (1 - u * u) * 0.052)
    }

    function bulbColor(i) {
        var m = i % 3
        return m === 0 ? colLight1 : (m === 1 ? colLight2 : colLight3)
    }

    // ---- 1. Sanft pulsierendes Umgebungslicht ----
    Shape {
        anchors.fill: parent
        visible: !fx.hasWallpaper
        preferredRendererType: Shape.CurveRenderer
        opacity: 0.78 + 0.22 * Math.sin(fx.t * 0.8)
        ShapePath {
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: fx.width * 0.5
                centerY: fx.isHearth ? fx.height * 1.02 : fx.height * 0.08
                focalX: centerX; focalY: centerY
                centerRadius: Math.max(fx.width, fx.height) * (fx.isHearth ? 0.62 : 0.52)
                GradientStop { position: 0.0; color: fx.colGlow }
                GradientStop { position: 1.0; color: "transparent" }
            }
            PathRectangle { x: 0; y: 0; width: fx.width; height: fx.height }
        }
        ShapePath {
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: fx.isHearth ? fx.width * 0.12 : fx.width * 0.85
                centerY: fx.isHearth ? fx.height * 0.94 : fx.height * 0.16
                focalX: centerX; focalY: centerY
                centerRadius: Math.max(fx.width, fx.height) * 0.34
                GradientStop { position: 0.0; color: Ui.alpha(fx.colLight1, fx.isLight ? 0.10 : 0.08) }
                GradientStop { position: 1.0; color: "transparent" }
            }
            PathRectangle { x: 0; y: 0; width: fx.width; height: fx.height }
        }
    }

    // ---- 2. Polarlicht (nur nordic, ohne Wallpaper) ----
    Item {
        anchors.fill: parent
        visible: fx.isNordic && !fx.hasWallpaper
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            opacity: 0.55 + 0.22 * Math.sin(fx.t * 0.45)
            ShapePath {
                strokeWidth: -1
                fillGradient: LinearGradient {
                    x1: 0; y1: 0; x2: fx.width; y2: fx.height * 0.22
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 0.22; color: Ui.alpha(fx.colLight1, 0.26) }
                    GradientStop { position: 0.55; color: Ui.alpha(fx.colLight2, 0.28) }
                    GradientStop { position: 0.82; color: Ui.alpha(fx.colLight3, 0.22) }
                    GradientStop { position: 1.0; color: "transparent" }
                }
                startX: -fx.width * 0.05
                startY: fx.height * (0.24 + 0.025 * Math.sin(fx.t * 0.32))
                PathQuad {
                    x: fx.width * 0.36
                    y: fx.height * (0.13 + 0.03 * Math.cos(fx.t * 0.28))
                    controlX: fx.width * 0.14
                    controlY: fx.height * (0.04 + 0.025 * Math.sin(fx.t * 0.36))
                }
                PathQuad {
                    x: fx.width * 0.72
                    y: fx.height * (0.19 + 0.025 * Math.sin(fx.t * 0.30 + 1.4))
                    controlX: fx.width * 0.54
                    controlY: fx.height * (0.26 + 0.03 * Math.cos(fx.t * 0.25))
                }
                PathQuad {
                    x: fx.width * 1.05
                    y: fx.height * (0.10 + 0.025 * Math.cos(fx.t * 0.33))
                    controlX: fx.width * 0.90
                    controlY: fx.height * (0.05 + 0.02 * Math.sin(fx.t * 0.29))
                }
                PathLine { x: fx.width * 1.05; y: fx.height * 0.36 }
                PathQuad {
                    x: fx.width * 0.62
                    y: fx.height * (0.33 + 0.02 * Math.cos(fx.t * 0.26))
                    controlX: fx.width * 0.85
                    controlY: fx.height * 0.24
                }
                PathQuad {
                    x: fx.width * 0.20
                    y: fx.height * (0.38 + 0.02 * Math.sin(fx.t * 0.24))
                    controlX: fx.width * 0.42
                    controlY: fx.height * 0.44
                }
                PathLine { x: -fx.width * 0.05; y: fx.height * 0.34 }
            }
        }
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            opacity: 0.38 + 0.18 * Math.cos(fx.t * 0.38 + 1.1)
            ShapePath {
                strokeWidth: -1
                fillGradient: LinearGradient {
                    x1: fx.width * 0.1; y1: fx.height * 0.08; x2: fx.width * 0.95; y2: fx.height * 0.28
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 0.30; color: Ui.alpha(fx.colLight3, 0.22) }
                    GradientStop { position: 0.65; color: Ui.alpha(fx.colLight1, 0.24) }
                    GradientStop { position: 1.0; color: "transparent" }
                }
                startX: -fx.width * 0.05
                startY: fx.height * (0.14 + 0.02 * Math.cos(fx.t * 0.27))
                PathQuad {
                    x: fx.width * 0.50
                    y: fx.height * (0.21 + 0.025 * Math.sin(fx.t * 0.23 + 0.9))
                    controlX: fx.width * 0.24
                    controlY: fx.height * (0.28 + 0.02 * Math.sin(fx.t * 0.31))
                }
                PathQuad {
                    x: fx.width * 1.05
                    y: fx.height * (0.15 + 0.02 * Math.sin(fx.t * 0.29 + 2.1))
                    controlX: fx.width * 0.78
                    controlY: fx.height * (0.08 + 0.02 * Math.cos(fx.t * 0.22))
                }
                PathLine { x: fx.width * 1.05; y: fx.height * 0.29 }
                PathQuad {
                    x: fx.width * 0.45
                    y: fx.height * 0.34
                    controlX: fx.width * 0.76
                    controlY: fx.height * 0.25
                }
                PathLine { x: -fx.width * 0.05; y: fx.height * 0.26 }
            }
        }
    }

    // ---- 3. Dezente Horizont-Silhouette (Tannenwald / Alpenkamm / Kaminglut) ----
    Shape {
        anchors.fill: parent
        visible: !fx.hasWallpaper && fx.isClassic
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeWidth: -1
            fillColor: fx.colHorizon
            startX: 0; startY: fx.height
            PathLine { x: 0; y: fx.height * 0.89 }
            PathLine { x: fx.width * 0.03; y: fx.height * 0.82 }
            PathLine { x: fx.width * 0.06; y: fx.height * 0.89 }
            PathLine { x: fx.width * 0.09; y: fx.height * 0.84 }
            PathLine { x: fx.width * 0.13; y: fx.height * 0.91 }
            PathLine { x: fx.width * 0.17; y: fx.height * 0.85 }
            PathLine { x: fx.width * 0.21; y: fx.height * 0.92 }
            PathLine { x: fx.width * 0.28; y: fx.height * 0.88 }
            PathLine { x: fx.width * 0.35; y: fx.height * 0.93 }
            PathLine { x: fx.width * 0.46; y: fx.height * 0.91 }
            PathLine { x: fx.width * 0.56; y: fx.height * 0.94 }
            PathLine { x: fx.width * 0.67; y: fx.height * 0.90 }
            PathLine { x: fx.width * 0.75; y: fx.height * 0.86 }
            PathLine { x: fx.width * 0.79; y: fx.height * 0.91 }
            PathLine { x: fx.width * 0.84; y: fx.height * 0.83 }
            PathLine { x: fx.width * 0.88; y: fx.height * 0.90 }
            PathLine { x: fx.width * 0.92; y: fx.height * 0.82 }
            PathLine { x: fx.width * 0.96; y: fx.height * 0.88 }
            PathLine { x: fx.width * 0.99; y: fx.height * 0.84 }
            PathLine { x: fx.width; y: fx.height * 0.89 }
            PathLine { x: fx.width; y: fx.height }
        }
    }

    Shape {
        anchors.fill: parent
        visible: !fx.hasWallpaper && fx.isNordic
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeWidth: -1
            fillColor: fx.colHorizon
            startX: 0; startY: fx.height
            PathLine { x: 0; y: fx.height * 0.86 }
            PathLine { x: fx.width * 0.11; y: fx.height * 0.76 }
            PathLine { x: fx.width * 0.22; y: fx.height * 0.86 }
            PathLine { x: fx.width * 0.34; y: fx.height * 0.80 }
            PathLine { x: fx.width * 0.46; y: fx.height * 0.90 }
            PathLine { x: fx.width * 0.58; y: fx.height * 0.84 }
            PathLine { x: fx.width * 0.71; y: fx.height * 0.90 }
            PathLine { x: fx.width * 0.84; y: fx.height * 0.77 }
            PathLine { x: fx.width * 0.93; y: fx.height * 0.84 }
            PathLine { x: fx.width; y: fx.height * 0.79 }
            PathLine { x: fx.width; y: fx.height }
        }
    }

    Shape {
        anchors.fill: parent
        visible: !fx.hasWallpaper && fx.isHearth
        preferredRendererType: Shape.CurveRenderer
        opacity: 0.65 + 0.2 * Math.sin(fx.t * 1.9)
        ShapePath {
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: fx.width * 0.82; centerY: fx.height * 1.05
                focalX: centerX; focalY: centerY
                centerRadius: Math.max(fx.width, fx.height) * 0.44
                GradientStop { position: 0.0; color: Ui.alpha(fx.colLight3, 0.22) }
                GradientStop { position: 0.55; color: Ui.alpha(fx.colLight2, 0.08) }
                GradientStop { position: 1.0; color: "transparent" }
            }
            PathRectangle { x: 0; y: 0; width: fx.width; height: fx.height }
        }
    }

    // ---- 4. Funkelnde Sterne + Leitstern oben mittig (ohne Wallpaper) ----
    Item {
        anchors.fill: parent
        visible: !fx.hasWallpaper && !fx.compact
        // Leitstern (Nordstern / Weihnachtsstern)
        Item {
            readonly property real sz: Math.max(12, Math.min(28, fx.height * 0.032))
            x: fx.width * 0.5 - sz
            y: fx.height * 0.085 - sz
            width: sz * 2; height: sz * 2
            opacity: 0.62 + 0.30 * Math.sin(fx.t * 1.4)
            Rectangle {
                anchors.centerIn: parent
                width: parent.width * 1.5; height: width; radius: width / 2
                color: Ui.alpha(fx.colStar, fx.isLight ? 0.14 : 0.18)
            }
            Rectangle {
                anchors.centerIn: parent
                width: parent.width; height: Math.max(1.5, parent.height * 0.10)
                radius: height / 2; color: fx.colStar
            }
            Rectangle {
                anchors.centerIn: parent
                width: Math.max(1.5, parent.width * 0.10); height: parent.height
                radius: width / 2; color: fx.colStar
            }
            Rectangle {
                anchors.centerIn: parent
                width: parent.width * 0.56; height: Math.max(1.2, parent.height * 0.07)
                radius: height / 2; rotation: 45; color: fx.colStar; opacity: 0.85
            }
            Rectangle {
                anchors.centerIn: parent
                width: parent.width * 0.56; height: Math.max(1.2, parent.height * 0.07)
                radius: height / 2; rotation: -45; color: fx.colStar; opacity: 0.85
            }
        }
        Repeater {
            model: fx.stars
            Item {
                readonly property real sz: modelData.r * Math.max(0.7, fx.height / 720)
                x: fx.width * modelData.x - sz
                y: fx.height * modelData.y - sz
                width: sz * 2; height: sz * 2
                opacity: 0.25 + 0.68 * (0.5 + 0.5 * Math.sin(fx.t * 1.8 + modelData.ph))
                Rectangle {
                    anchors.centerIn: parent
                    width: parent.width; height: Math.max(1, sz * 0.26)
                    radius: height / 2; color: fx.colStar
                }
                Rectangle {
                    anchors.centerIn: parent
                    width: Math.max(1, sz * 0.26); height: parent.height
                    radius: width / 2; color: fx.colStar
                }
            }
        }
    }

    // ---- 5. Lichterkette am oberen Rand (classic / classic-light / hearth) ----
    Item {
        anchors.fill: parent
        visible: fx.showGarland && !fx.hasWallpaper && !fx.compact
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                fillColor: "transparent"
                strokeColor: Ui.alpha(fx.colLight1, fx.isLight ? 0.42 : 0.34)
                strokeWidth: Math.max(1, fx.height / 540)
                startX: 0; startY: fx.garlandY(0)
                PathQuad {
                    x: fx.width; y: fx.garlandY(1)
                    controlX: fx.width * 0.5
                    controlY: fx.height * 0.122
                }
            }
        }
        Repeater {
            model: fx.bulbCount
            Item {
                readonly property real frac: (index + 0.5) / fx.bulbCount
                readonly property real pulse: 0.55 + 0.45 * (0.5 + 0.5 * Math.sin(fx.t * 2.2 + index * 0.9))
                readonly property color bc: fx.bulbColor(index)
                readonly property real core: Math.max(4, Math.min(8, fx.height * 0.0085))
                x: fx.width * frac - core * 2.4
                y: fx.garlandY(frac) - core * 2.4
                width: core * 4.8; height: core * 4.8
                opacity: pulse
                Rectangle {
                    anchors.centerIn: parent
                    width: parent.width; height: width; radius: width / 2
                    color: Ui.alpha(bc, fx.isLight ? 0.16 : 0.22)
                }
                Rectangle {
                    anchors.centerIn: parent
                    width: core * 2; height: width; radius: width / 2
                    color: Ui.alpha(bc, fx.isLight ? 0.34 : 0.40)
                }
                Rectangle {
                    anchors.centerIn: parent
                    width: core; height: width; radius: width / 2
                    color: bc
                }
            }
        }
    }

    // ---- 6. Animierter Schneefall / aufsteigende Kaminfunken ----
    Item {
        anchors.fill: parent
        Repeater {
            model: fx.compact ? 12 : fx.particles.length
            Rectangle {
                readonly property var pt: fx.particles[index]
                readonly property real prog: (fx.t * pt.s + pt.p) % 1
                readonly property real yNorm: fx.isHearth ? (1 - prog) : prog
                readonly property real sway: Math.sin(fx.t * (0.7 + pt.s * 12) + pt.p * 6.28318) * pt.d
                readonly property real edgeFade: Math.min(1, yNorm / 0.12, (1 - yNorm) / 0.16)
                readonly property real sz: pt.r * (fx.compact ? 0.85 : Math.max(0.85, fx.height / 720)) * (fx.hasWallpaper ? 0.9 : 1.0)
                width: sz * 2; height: sz * 2; radius: sz
                color: fx.colSnow
                x: (pt.x + sway) * fx.width - sz
                y: yNorm * fx.height - sz
                opacity: pt.a * edgeFade * (fx.hasWallpaper ? 0.52 : (fx.compact ? 0.72 : 1.0))
            }
        }
    }
}
