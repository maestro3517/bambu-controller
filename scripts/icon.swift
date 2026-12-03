// Renders the app icon: swift scripts/icon.swift <out.png>. A nozzle laying down a print, one spool colour per layer.
import SwiftUI

struct Icon: View {
    let accent = Color(red: 0.86, green: 0.52, blue: 0.40)
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.21, green: 0.22, blue: 0.24), Color(red: 0.11, green: 0.115, blue: 0.125)],
                           startPoint: .top, endPoint: .bottom)
            // filament feeding the nozzle
            Capsule().fill(accent.opacity(0.85)).frame(width: 12, height: 330).position(x: 512, y: 255)
            RoundedRectangle(cornerRadius: 16)
                .fill(LinearGradient(colors: [Color(white: 0.80), Color(white: 0.56)], startPoint: .top, endPoint: .bottom))
                .frame(width: 176, height: 72).position(x: 512, y: 432)
            Trapezoid().fill(LinearGradient(colors: [Color(white: 0.70), Color(white: 0.48)], startPoint: .top, endPoint: .bottom))
                .frame(width: 104, height: 58).position(x: 512, y: 497)
            Circle().fill(Color(red: 1, green: 0.55, blue: 0.25).opacity(0.6)).frame(width: 34, height: 34).blur(radius: 10).position(x: 512, y: 530)
            // the print: the layer going down now, then earlier layers in other spools
            VStack(spacing: 10) {
                layer(accent, 250)
                layer(Color(white: 0.86), 300)
                layer(Color(white: 0.58), 300)
                layer(Color(white: 0.40), 300)
            }
            .position(x: 512, y: 660)
            // bed
            Capsule().fill(Color(white: 1, opacity: 0.10)).frame(width: 520, height: 14).position(x: 512, y: 772)
        }
        .frame(width: 1024, height: 1024)
        .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous).inset(by: 100))
        .overlay(RoundedRectangle(cornerRadius: 185, style: .continuous).inset(by: 100).strokeBorder(.white.opacity(0.08), lineWidth: 2))
    }
    func layer(_ c: Color, _ w: CGFloat) -> some View {
        Capsule().fill(c).frame(width: w, height: 26)
    }
}

struct Trapezoid: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.midX + 14, y: r.maxY)); p.addLine(to: CGPoint(x: r.midX - 14, y: r.maxY)); p.closeSubpath()
        }
    }
}

@MainActor func render() {
    let r = ImageRenderer(content: Icon())
    r.scale = 1
    guard let cg = r.cgImage else { fatalError("render failed") }
    let rep = NSBitmapImageRep(cgImage: cg)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
MainActor.assumeIsolated { render() }
