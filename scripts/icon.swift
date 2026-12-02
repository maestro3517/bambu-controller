// Renders the app icon: swift scripts/icon.swift <out.png>. A cupped hand holding a print in progress.
import SwiftUI

struct Icon: View {
    let green = LinearGradient(colors: [Color(red: 0.0, green: 0.80, blue: 0.44), Color(red: 0.0, green: 0.58, blue: 0.32)],
                               startPoint: .top, endPoint: .bottom)
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.18, green: 0.20, blue: 0.24), Color(red: 0.08, green: 0.09, blue: 0.11)],
                           startPoint: .top, endPoint: .bottom)
            // filament from the spool above, into the nozzle
            Capsule().fill(Color(red: 0.90, green: 0.22, blue: 0.21)).frame(width: 14, height: 260).position(x: 440, y: 190)
            RoundedRectangle(cornerRadius: 14)
                .fill(LinearGradient(colors: [Color(white: 0.88), Color(white: 0.55)], startPoint: .leading, endPoint: .trailing))
                .frame(width: 150, height: 66).position(x: 440, y: 350)
            Trapezoid().fill(LinearGradient(colors: [Color(white: 0.82), Color(white: 0.45)], startPoint: .leading, endPoint: .trailing))
                .frame(width: 90, height: 56).position(x: 440, y: 411)
            Circle().fill(Color(red: 1, green: 0.48, blue: 0.10)).frame(width: 40, height: 40).blur(radius: 12).position(x: 440, y: 446)
            Circle().fill(Color(red: 1, green: 0.66, blue: 0.30)).frame(width: 14, height: 14).position(x: 440, y: 444)
            // the print: layers in three spool colours, one manual swap at each pause
            VStack(spacing: 6) {
                layer(Color(red: 0.90, green: 0.22, blue: 0.21), 176)
                layer(Color(white: 0.96), 196)
                layer(Color(white: 0.96), 206)
                layer(Color(white: 0.13), 216)
                layer(Color(white: 0.13), 216)
            }
            .position(x: 440, y: 563)
            // the hand, side on: fingers to the left, thumb up, cuff to the right
            ForEach(0..<4) { i in
                Capsule().fill(green).frame(width: 400 - CGFloat(i) * 40, height: 50)
                    .overlay(Capsule().strokeBorder(.black.opacity(0.18), lineWidth: 3))
                    .position(x: 420 + CGFloat(i) * 20, y: 680 + CGFloat(i) * 52)
            }
            RoundedRectangle(cornerRadius: 80, style: .continuous).fill(green).frame(width: 300, height: 230).position(x: 660, y: 760)
            Capsule().fill(green).frame(width: 74, height: 200)
                .overlay(Capsule().strokeBorder(.black.opacity(0.18), lineWidth: 3))
                .rotationEffect(.degrees(-24)).position(x: 600, y: 630)
            RoundedRectangle(cornerRadius: 30, style: .continuous).fill(Color(red: 0.0, green: 0.42, blue: 0.24)).frame(width: 240, height: 260).position(x: 900, y: 770)
        }
        .frame(width: 1024, height: 1024)
        .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous).inset(by: 100))
    }
    func layer(_ c: Color, _ w: CGFloat) -> some View {
        Capsule().fill(c).frame(width: w, height: 30)
            .overlay(Capsule().strokeBorder(.black.opacity(0.25), lineWidth: 2))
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
