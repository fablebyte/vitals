import SwiftUI
import AppKit

/// System liquid glass (macOS 26+ `NSGlassEffectView`), discovered at runtime
/// so the binary still runs on older systems, where it falls back to the HUD
/// vibrancy material. The host view stays transparent above it.
struct LiquidGlassPane: NSViewRepresentable {
    var tint: NSColor? = nil
    var cornerRadius: CGFloat = 24
    /// Light gradient scrim inside the glass (white-on-glass) for the
    /// system look; keeps ink-dark type readable on any desktop.
    var scrimTop: CGFloat = 0.40
    var scrimBottom: CGFloat = 0.58

    func makeNSView(context: Context) -> NSView {
        let host = NSView()
        host.wantsLayer = true
        host.layer?.backgroundColor = .clear

        // Clip container: NSGlassEffectView draws a lens falloff slightly
        // beyond its rounded rect (visible as grey corner blobs on a
        // borderless window). Clipping it to our radius keeps the corners
        // crisp, matching how the material looks inside a titled window.
        let clip = NSView()
        clip.wantsLayer = true
        clip.layer?.cornerRadius = cornerRadius
        clip.layer?.masksToBounds = true
        clip.layer?.backgroundColor = .clear
        clip.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(clip)
        NSLayoutConstraint.activate([
            clip.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            clip.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            clip.topAnchor.constraint(equalTo: host.topAnchor),
            clip.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])

        let effect: NSView
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassClass.init()
            glass.wantsLayer = true
            glass.appearance = NSAppearance(named: .aqua)
            if let tint, glass.responds(to: Selector(("setTintColor:"))) {
                glass.setValue(tint, forKey: "tintColor")
            }
            // Radius comes from the clip container; the material fills it.
            if glass.responds(to: Selector(("setCornerRadius:"))) {
                glass.setValue(0 as CGFloat, forKey: "cornerRadius")
            }
            effect = glass
        } else {
            let vibrancy = NSVisualEffectView()
            vibrancy.material = .popover
            vibrancy.blendingMode = .behindWindow
            vibrancy.state = .active
            vibrancy.appearance = NSAppearance(named: .aqua)
            effect = vibrancy
        }

        effect.translatesAutoresizingMaskIntoConstraints = false
        clip.addSubview(effect)
        NSLayoutConstraint.activate([
            effect.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            effect.topAnchor.constraint(equalTo: clip.topAnchor),
            effect.bottomAnchor.constraint(equalTo: clip.bottomAnchor)
        ])

        if scrimTop > 0 || scrimBottom > 0 {
            let scrim = NSView()
            scrim.wantsLayer = true
            let gradient = CAGradientLayer()
            gradient.colors = [NSColor.white.withAlphaComponent(scrimTop).cgColor,
                               NSColor.white.withAlphaComponent(scrimBottom).cgColor]
            gradient.startPoint = CGPoint(x: 0.5, y: 1)   // top
            gradient.endPoint = CGPoint(x: 0.5, y: 0)     // bottom
            scrim.layer = gradient
            scrim.translatesAutoresizingMaskIntoConstraints = false
            scrim.allowedTouchTypes = []
            effect.addSubview(scrim)
            NSLayoutConstraint.activate([
                scrim.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
                scrim.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
                scrim.topAnchor.constraint(equalTo: effect.topAnchor),
                scrim.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
            ])
        }

        return host
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
