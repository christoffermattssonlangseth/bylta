// Renders the app icon from Bylta/Views/Logo.swift.
// Run: scripts/render-icon.sh
import SwiftUI
import AppKit

@main
struct RenderIcon {
    @MainActor static func main() {
        let out = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"
        let renderer = ImageRenderer(content: ByltaLogo().frame(width: 1024, height: 1024))
        renderer.scale = 1
        guard let cg = renderer.cgImage else { fatalError("render failed") }
        let rep = NSBitmapImageRep(cgImage: cg)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
        print("wrote \(out)")
    }
}
