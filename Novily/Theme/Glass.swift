import SwiftUI

#if compiler(>=6.2)
@available(iOS 26.0, *)
private func makeGlass(tint: Color?, interactive: Bool) -> Glass {
    var glass = Glass.regular
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}
#endif

/// Black, gray and white: the accent is white in dark mode and black in light mode.
enum Ink {
    static let accent = Color(UIColor { $0.userInterfaceStyle == .dark ? .white : .black })
    static let onAccent = Color(UIColor { $0.userInterfaceStyle == .dark ? .black : .white })
}

extension View {
    /// Liquid Glass on iOS 26 and later; frosted material on earlier versions.
    @ViewBuilder
    func glassSurface<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(makeGlass(tint: tint, interactive: interactive), in: shape)
        } else {
            self.background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint { shape.fill(tint.opacity(0.85)) }
                }
            }
        }
        #else
        self.background {
            ZStack {
                shape.fill(.ultraThinMaterial)
                if let tint { shape.fill(tint.opacity(0.85)) }
            }
        }
        #endif
    }

    /// A glass capsule around a button label.
    func glassCapsuleLabel(prominent: Bool = false) -> some View {
        self
            .font(.body.weight(.semibold))
            .foregroundStyle(prominent ? Ink.onAccent : Color.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .glassSurface(in: Capsule(), tint: prominent ? Ink.accent : nil, interactive: true)
    }

    /// A round glass button background for an icon.
    func glassCircleLabel(size: CGFloat = 44) -> some View {
        self
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Color.primary)
            .frame(width: size, height: size)
            .glassSurface(in: Circle(), interactive: true)
    }
}

/// Opts the tab bar into the iOS 26 behavior of shrinking while you scroll.
struct MinimizeTabBar: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            content
        }
        #else
        content
        #endif
    }
}
