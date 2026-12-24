//  Iconos — Copyright © 2026. Todos los derechos reservados.

import IconosCore
import SwiftUI

/// Un icono, carpeta o widget en su hueco. Solo recibe valores: no observa el estado general.
struct TileView: View, Equatable {
    enum Mark { case none, folder, merge }

    let name: String
    let art: Art
    let unit: Unit
    let size: CGSize
    var badge: String?
    var selected = false
    var lifted = false
    var focused = false
    var bouncing = false
    var mark = Mark.none
    var showName = true
    var onWallpaper = true

    @State private var hovering = false

    static func == (a: TileView, b: TileView) -> Bool {
        a.name == b.name && a.art == b.art && a.unit == b.unit && a.size == b.size && a.badge == b.badge
            && a.selected == b.selected && a.lifted == b.lifted && a.focused == b.focused && a.bouncing == b.bouncing && a.mark == b.mark
            && a.showName == b.showName && a.onWallpaper == b.onWallpaper
    }

    private var isWidget: Bool {
        if case .widget = art { return true }
        return false
    }

    private var artSize: CGSize {
        isWidget
            ? CGSize(width: size.width - unit.side * 2, height: size.height - (unit.cell.height - unit.icon))
            : CGSize(width: unit.icon, height: unit.icon)
    }

    var body: some View {
        let radius = isWidget ? min(24, min(artSize.width, artSize.height) * 0.17) : ArtView.radius(unit.icon)
        VStack(spacing: 5 * unit.scale) {
            ZStack {
                if lifted {
                    // El hueco donde caerá
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(onWallpaper ? Color.white.opacity(0.16) : Color.primary.opacity(0.07))
                } else {
                    if mark != .none {
                        RoundedRectangle(cornerRadius: radius * 1.25, style: .continuous)
                            .fill(.white.opacity(0.45)).padding(-8 * unit.scale)
                    }
                    ArtView(art: art, size: artSize)
                        .scaleEffect(mark == .merge ? 0.72 : 1)
                        .shadow(color: .black.opacity(isWidget ? 0 : 0.16), radius: 3 * unit.scale, y: 1.5 * unit.scale)
                }
            }
            .frame(width: artSize.width, height: artSize.height)
            .overlay(alignment: .bottomTrailing) { if let badge, !lifted { tag(badge) } }
            .overlay { if (selected || focused) && !lifted { ring(radius) } }
            .overlay(alignment: .topTrailing) { if selected && !lifted { check } }
            .scaleEffect(hovering && !lifted && !isWidget ? 1.05 : 1)
            .phaseAnimator([1, 1.22, 1, 1.12, 1], trigger: bouncing) { view, size in
                view.scaleEffect(bouncing && !Motion.reduced ? size : 1)
            } animation: { _ in .easeInOut(duration: 0.17) }

            if showName {
                Text(name)
                    .font(.system(size: unit.label, weight: onWallpaper ? .medium : .regular))
                    .foregroundStyle(onWallpaper ? Color.white : .primary)
                    .shadow(color: .black.opacity(onWallpaper ? 0.35 : 0), radius: 2, y: 0.5)
                    .lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, 2)
                    .opacity(lifted ? 0 : 1)
            }
        }
        .padding(.top, unit.top)
        .frame(width: size.width, height: size.height, alignment: .top)
        .contentShape(Rectangle())
        .onHover { inside in withAnimation(Motion.spring) { hovering = inside } }
    }

    private func ring(_ radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius + 4, style: .continuous)
            .strokeBorder(selected ? (onWallpaper ? Color.white : .accentColor) : .primary.opacity(0.55),
                          lineWidth: selected ? 2.5 : 2)
            .padding(-4.5)
    }

    private var check: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: max(14, 20 * unit.scale), weight: .semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, Color.accentColor)
            .background(Circle().fill(.white).padding(-1))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .offset(x: 9 * unit.scale, y: -9 * unit.scale)
            .transition(.scale(scale: 0.3).combined(with: .opacity))
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.system(size: max(8, 9 * unit.scale), weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(.black.opacity(0.6), in: Capsule()).padding(3)
    }
}

/// Los iconos en el aire, siguiendo al ratón: un montoncito con el número, como en iOS.
struct LiftedStack: View {
    let arts: [Art]
    let count: Int
    let unit: Unit
    let refused: Bool

    var body: some View {
        ZStack {
            ForEach(Array(arts.prefix(3).enumerated().reversed()), id: \.offset) { i, art in
                let wide = { if case .widget = art { return true } else { return false } }()
                ArtView(art: art, size: CGSize(width: unit.icon * (wide ? 2 : 1), height: unit.icon))
                    .rotationEffect(.degrees([0, -7, 6][i]))
                    .offset(x: [0, -7, 8][i] * unit.scale, y: [0, 4, 6][i] * unit.scale)
            }
        }
        .scaleEffect(1.14)
        .shadow(color: .black.opacity(0.35), radius: 16, y: 10)
        .overlay(alignment: .topTrailing) {
            if refused {
                Image(systemName: "nosign").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    .padding(5).background(.red, in: Circle()).offset(x: 14, y: -14)
            } else if count > 1 {
                Text("\(count)").font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 7).frame(minWidth: 24, minHeight: 24)
                    .background(.red, in: Capsule()).offset(x: 14, y: -14)
            }
        }
    }
}
