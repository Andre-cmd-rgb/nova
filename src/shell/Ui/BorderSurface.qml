import QtQuick
import QtQuick.Shapes
import Quickshell
import qs.Commons

// A Rectangle framed by a Border spec, <frame>: one colour is the Rectangle's
// own border, a gradient a ring drawn over it, under what the surface holds.
// <edge> is the frame's width on each side, <inset> that and the padding.
Rectangle {
  id: surface

  property var frame: Border.none()
  property real padding: 0
  property real padX: padding
  property real padY: padding

  readonly property var edge: frame?.widths ?? Border.none().widths
  readonly property var inset: ({ top: edge.top + padY, right: edge.right + padX, bottom: edge.bottom + padY, left: edge.left + padX })

  // <px> on a whole pixel of the screen, for a card that stands by itself: with
  // an edge between two, it and what it holds are smeared at 125% and 150%.
  function sharp(px) { return Style.onPixel(px, QsWindow.window?.devicePixelRatio || 1) }

  readonly property bool _ring: edge.top > 0 && frame?.gradient?.enabled === true

  border.width: _ring ? 0 : edge.top
  border.color: frame?.color ?? "transparent"

  Loader {
    anchors.fill: parent
    active: surface._ring
    sourceComponent: Shape {
      id: ring

      readonly property real line: surface.edge.top
      readonly property var colors: surface.frame.gradient.colors
      // The gradient's line goes through the middle, as long as the box is
      // across in its direction, as CSS and Hyprland draw one.
      readonly property real turn: surface.frame.gradient.angle * Math.PI / 180
      readonly property real dx: Math.cos(turn)
      readonly property real dy: Math.sin(turn)
      readonly property real reach: (Math.abs(width * dx) + Math.abs(height * dy)) / 2

      // A gradient's stops are fixed in number: the last colour fills those
      // past its own.
      component Stop: GradientStop {
        property int at: 0
        position: Math.min(1, at / (ring.colors.length - 1))
        color: ring.colors[Math.min(at, ring.colors.length - 1)]
      }

      preferredRendererType: Shape.CurveRenderer

      ShapePath {
        strokeWidth: 0
        strokeColor: "transparent"
        fillRule: ShapePath.OddEvenFill
        fillGradient: LinearGradient {
          x1: ring.width / 2 - ring.dx * ring.reach
          y1: ring.height / 2 - ring.dy * ring.reach
          x2: ring.width / 2 + ring.dx * ring.reach
          y2: ring.height / 2 + ring.dy * ring.reach
          Stop {}
          Stop { at: 1 }
          Stop { at: 2 }
          Stop { at: 3 }
          Stop { at: 4 }
        }
        PathRectangle {
          width: ring.width
          height: ring.height
          radius: surface.radius
        }
        PathRectangle {
          x: ring.line
          y: ring.line
          width: Math.max(0, ring.width - 2 * ring.line)
          height: Math.max(0, ring.height - 2 * ring.line)
          radius: Math.max(0, surface.radius - ring.line)
        }
      }
    }
  }
}
