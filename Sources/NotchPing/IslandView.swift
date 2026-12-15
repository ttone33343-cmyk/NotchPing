import SwiftUI

extension Phase {
    var color: Color {
        switch self {
        case .running: Color(red: 0.42, green: 0.92, blue: 0.54)
        case .waiting: Color(red: 1, green: 0.74, blue: 0.29)
        case .completed: Color(red: 0.37, green: 1, blue: 0.81)
        }
    }
    var title: String {
        switch self {
        case .running: "Running"
        case .waiting: "Waiting for Approval"
        case .completed: "Completed"
        }
    }
    var icon: String {
        switch self {
        case .running: "waveform"
        case .waiting: "exclamationmark"
        case .completed: "checkmark"
        }
    }
}

private struct IslandSilhouette: Shape {
    var hardware: Bool
    var radius: CGFloat
    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height / 2)
        guard hardware else {
            return RoundedRectangle(cornerRadius: r, style: .continuous).path(in: rect)
        }
        let l = rect.minX, t = rect.minY, b = rect.maxY, h = rect.maxX
        let lip: CGFloat = 7
        return Path { p in
            p.move(to: CGPoint(x: l, y: t))
            p.addLine(to: CGPoint(x: h, y: t))
            p.addQuadCurve(to: CGPoint(x: h - lip, y: t + lip), control: CGPoint(x: h - lip, y: t))
            p.addLine(to: CGPoint(x: h - lip, y: b - r))
            p.addQuadCurve(to: CGPoint(x: h - lip - r, y: b), control: CGPoint(x: h - lip, y: b))
            p.addLine(to: CGPoint(x: l + lip + r, y: b))
            p.addQuadCurve(to: CGPoint(x: l + lip, y: b - r), control: CGPoint(x: l + lip, y: b))
            p.addLine(to: CGPoint(x: l + lip, y: t + lip))
            p.addQuadCurve(to: CGPoint(x: l, y: t), control: CGPoint(x: l + lip, y: t))
            p.closeSubpath()
        }
    }
}

struct IslandView: View {
    @ObservedObject var state: IslandState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var detailed: Bool { state.hovered || state.alert != nil }
    private var silhouette: IslandSilhouette {
        IslandSilhouette(hardware: state.topInset > 0, radius: detailed ? 24 : 16)
    }

    var body: some View {
        VStack(spacing: 0) {
            compactBar
            if state.hovered {
                expanded.transition(.opacity.combined(with: .offset(y: -6)))
            } else if let alert = state.alert {
                banner(alert).id(alert.id + alert.event.state.rawValue)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
        .frame(width: state.targetWidth, height: state.targetHeight, alignment: .top)
        .foregroundStyle(.white)
        .background {
            silhouette.fill(.black)
                .overlay {
                    if state.alert != nil {
                        RadialGradient(colors: [state.accent.color.opacity(0.22), .clear],
                                       center: .bottom, startRadius: 0, endRadius: 145)
                            .mask(alignment: .top) {
                                VStack(spacing: 0) {
                                    Color.clear.frame(height: state.compactHeight - 1)
                                    Color.white
                                }
                            }
                    }
                }
                .overlay {
                    silhouette.stroke(
                        LinearGradient(stops: [
                            .init(color: state.topInset > 0 ? .clear : .white.opacity(0.16), location: 0),
                            .init(color: .white.opacity(0.055), location: 0.52),
                            .init(color: state.alert == nil ? .white.opacity(0.2) : state.accent.color.opacity(0.55), location: 1)
                        ], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                        .mask(silhouette)
                }
        }
        .clipShape(silhouette)
        .shadow(color: .black.opacity(detailed ? 0.42 : 0.24), radius: detailed ? 10 : 5, y: 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var compactBar: some View {
        HStack {
            pulse(state.accent)
            Spacer(minLength: 10)
            HStack(spacing: 5) {
                if state.activeCount > 0 {
                    Text(state.activeCount.formatted())
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.73))
                        .contentTransition(.numericText())
                }
                Image(systemName: state.sessions.isEmpty ? "minus" : state.accent.icon)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(state.sessions.isEmpty ? .white.opacity(0.34) : state.accent.color)
            }
        }
        .padding(.horizontal, state.topInset > 0 ? 15 : 13)
        .frame(width: state.compactWidth, height: state.compactHeight)
        .accessibilityLabel(state.sessions.isEmpty ? "NotchPing idle" : "\(state.activeCount) active agents")
    }

    private func pulse(_ phase: Phase) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion || state.sessions.isEmpty)) { context in
            let speed = phase == .completed ? 7.0 : 3.2
            let beat = (sin(context.date.timeIntervalSinceReferenceDate * speed) + 1) / 2
            let color: Color = state.sessions.isEmpty ? .white.opacity(0.32) : phase.color
            Circle().fill(color).frame(width: 6, height: 6)
                .shadow(color: color.opacity(0.76), radius: CGFloat(2 + beat * 5))
                .opacity(reduceMotion || state.sessions.isEmpty ? 1 : 0.67 + beat * 0.33)
        }
        .accessibilityHidden(true)
    }

    private func banner(_ session: IslandState.Session) -> some View {
        let phase = session.event.state
        return HStack(spacing: 10) {
            Button { state.jump(session) } label: {
                HStack(spacing: 10) {
                    glyph(phase)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(session.event.agent) · \(phase.title)")
                            .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(phase.color)
                            .lineLimit(1)
                        Text(session.event.summary)
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.79)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Jump to \(session.event.app ?? session.event.agent)")
            Button(action: state.dismiss) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    .frame(width: 24, height: 24)
                    .background(.white.opacity(0.09), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss notification")
        }
        .padding(.horizontal, 18)
        .frame(height: 52)
    }

    private var expanded: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text("AGENT ACTIVITY").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.7)
                    .foregroundStyle(.white.opacity(0.63))
                Spacer()
                if state.alert != nil {
                    Button("Dismiss", action: state.dismiss).buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(state.accent.color)
                } else {
                    Text("\(state.activeCount) ACTIVE").font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.48))
                }
            }
            .frame(height: 23)
            if state.visibleSessions.isEmpty {
                Text("No active agents").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 13))
            } else {
                ForEach(state.visibleSessions) { session in
                    card(session)
                }
            }
            if let hint = state.jumpHint {
                Text(hint).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.53))
                    .frame(height: 19)
            }
        }
        .padding(.horizontal, 17)
    }

    private func glyph(_ phase: Phase) -> some View {
        Image(systemName: phase.icon)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(phase.color)
            .frame(width: 32, height: 32)
            .background(phase.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            .accessibilityHidden(true)
    }

    private func card(_ session: IslandState.Session) -> some View {
        let phase = session.event.state
        return HStack(spacing: 8) {
            glyph(phase)
            VStack(alignment: .leading, spacing: 3) {
                Text(session.event.agent).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(session.event.summary).font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.57)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                Text(phase == .waiting ? "Approval" : phase.title)
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(phase.color)
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    let seconds = max(0, Int((session.elapsedUntil ?? tick.date).timeIntervalSince(session.start)))
                    Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.54))
                }
            }
            Button { state.jump(session) } label: {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9, weight: .semibold)).frame(width: 23, height: 27)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .help("Jump to \(session.event.app ?? session.event.agent)")
            .accessibilityLabel("Jump to \(session.event.agent)")
        }
        .padding(.horizontal, 8)
        .frame(height: 54)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.065), lineWidth: 1).allowsHitTesting(false) }
    }
}
