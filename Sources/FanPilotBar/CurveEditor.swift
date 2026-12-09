import FanPilotCore
import SwiftUI

/// 온도(가로) × 팬 속도%(세로) 그래프. 점을 드래그해서 옮기고, 빈 곳을 클릭하면 점이 추가된다.
struct CurveEditor: View {
    @Binding var points: [CurvePoint]
    @Binding var selection: Int?
    var currentTemp: Double?

    static let tempRange: ClosedRange<Double> = 30...100
    private let inset: CGFloat = 32
    @State private var dragging: Int?

    var body: some View {
        GeometryReader { geo in
            let plot = CGRect(x: inset, y: 10, width: geo.size.width - inset - 10, height: geo.size.height - inset - 10)
            ZStack {
                Canvas { ctx, _ in draw(ctx, plot) }
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { g in dragChanged(g, plot) }
                        .onEnded { g in dragEnded(g, plot) })
            }
        }
        .frame(minHeight: 220)
    }

    // MARK: 좌표 변환

    private func toPoint(_ p: CurvePoint, _ r: CGRect) -> CGPoint {
        let t = Self.tempRange
        let x = r.minX + r.width * (p.temp - t.lowerBound) / (t.upperBound - t.lowerBound)
        let y = r.maxY - r.height * p.percent / 100
        return CGPoint(x: x, y: y)
    }

    private func toValue(_ pt: CGPoint, _ r: CGRect) -> CurvePoint {
        let t = Self.tempRange
        let temp = t.lowerBound + Double((pt.x - r.minX) / r.width) * (t.upperBound - t.lowerBound)
        let pct = Double((r.maxY - pt.y) / r.height) * 100
        return CurvePoint(temp: min(t.upperBound, max(t.lowerBound, temp.rounded())),
                          percent: min(100, max(0, (pct / 5).rounded() * 5)))
    }

    private func hit(_ location: CGPoint, _ r: CGRect) -> Int? {
        points.indices.min { a, b in
            dist(toPoint(points[a], r), location) < dist(toPoint(points[b], r), location)
        }.flatMap { dist(toPoint(points[$0], r), location) < 14 ? $0 : nil }
    }

    private func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    // MARK: 제스처

    private func dragChanged(_ g: DragGesture.Value, _ r: CGRect) {
        if dragging == nil {
            dragging = hit(g.startLocation, r)
            selection = dragging
        }
        guard let i = dragging, i < points.count else { return }
        points[i] = toValue(g.location, r)
    }

    private func dragEnded(_ g: DragGesture.Value, _ r: CGRect) {
        defer { dragging = nil }
        if dragging == nil, hypot(g.translation.width, g.translation.height) < 3, r.contains(g.location) {
            points.append(toValue(g.location, r))
            selection = points.count - 1
        }
        // 정렬 후 선택 인덱스 유지
        let selected = selection.flatMap { $0 < points.count ? points[$0] : nil }
        points.sort { $0.temp < $1.temp }
        selection = selected.flatMap { s in points.firstIndex(of: s) }
    }

    // MARK: 그리기

    private func draw(_ ctx: GraphicsContext, _ r: CGRect) {
        let grid = Color.secondary.opacity(0.18)
        for pct in stride(from: 0.0, through: 100, by: 25) {
            let y = r.maxY - r.height * pct / 100
            ctx.stroke(Path { $0.move(to: CGPoint(x: r.minX, y: y)); $0.addLine(to: CGPoint(x: r.maxX, y: y)) }, with: .color(grid))
            ctx.draw(Text("\(Int(pct))%").font(.system(size: 9)).foregroundColor(.secondary),
                     at: CGPoint(x: r.minX - 15, y: y))
        }
        for temp in stride(from: Self.tempRange.lowerBound, through: Self.tempRange.upperBound, by: 10) {
            let x = toPoint(CurvePoint(temp: temp, percent: 0), r).x
            ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: r.minY)); $0.addLine(to: CGPoint(x: x, y: r.maxY)) }, with: .color(grid))
            ctx.draw(Text("\(Int(temp))°").font(.system(size: 9)).foregroundColor(.secondary),
                     at: CGPoint(x: x, y: r.maxY + 10))
        }

        let sorted = points.sorted { $0.temp < $1.temp }
        if let first = sorted.first, let last = sorted.last {
            var line = Path()
            line.move(to: toPoint(CurvePoint(temp: Self.tempRange.lowerBound, percent: first.percent), r))
            sorted.forEach { line.addLine(to: toPoint($0, r)) }
            line.addLine(to: toPoint(CurvePoint(temp: Self.tempRange.upperBound, percent: last.percent), r))
            var fill = line
            fill.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            fill.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            ctx.fill(fill, with: .color(.accentColor.opacity(0.12)))
            ctx.stroke(line, with: .color(.accentColor), lineWidth: 2)
        }

        if let t = currentTemp, Self.tempRange.contains(t) {
            let pct = FanCurve.percent(at: t, points)
            let p = toPoint(CurvePoint(temp: t, percent: pct), r)
            ctx.stroke(Path { $0.move(to: CGPoint(x: p.x, y: r.minY)); $0.addLine(to: CGPoint(x: p.x, y: r.maxY)) },
                       with: .color(.orange.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(.orange))
            ctx.draw(Text(L("now ", "지금 ") + String(format: "%.0f°", t)).font(.system(size: 9)).foregroundColor(.orange),
                     at: CGPoint(x: p.x, y: r.minY + 6))
        }

        for (i, pt) in points.enumerated() {
            let c = toPoint(pt, r)
            let size: CGFloat = i == selection ? 12 : 9
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - size / 2, y: c.y - size / 2, width: size, height: size)),
                     with: .color(i == selection ? .accentColor : .white))
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - size / 2, y: c.y - size / 2, width: size, height: size)),
                       with: .color(.accentColor), lineWidth: 2)
        }
    }
}
