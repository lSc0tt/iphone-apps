import UIKit

/// The PDF report: details, summary, a chart of the whole session, every time it went over the
/// threshold, and the user's notes. US Letter.
enum Report {
    static func pdf(_ s: NoiseSession, threshold: Double, minDuration: Int) throws -> URL {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let margin: CGFloat = 48
        let width = page.width - 2 * margin
        let summary = NoiseStats.summary(s, threshold: Float(threshold))
        let events = NoiseStats.exceedances(leq: s.leq, lmax: s.lmax, threshold: Float(threshold), minDuration: minDuration)

        let when = DateFormatter()
        when.dateStyle = .medium
        when.timeStyle = .short
        let time = DateFormatter()
        time.dateStyle = .none
        time.timeStyle = .medium
        let at = { (second: Int) in time.string(from: s.start.addingTimeInterval(Double(second))) }
        let db = { (v: Double) in String(format: "%.1f dB(A)", v) }

        let meta = UIGraphicsPDFRendererFormat()
        meta.documentInfo = [kCGPDFContextTitle as String: "Noise Level Report", kCGPDFContextCreator as String: "Noise Log"]
        let renderer = UIGraphicsPDFRenderer(bounds: page, format: meta)
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HHmm"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Noise report \(stamp.string(from: s.start)).pdf")

        try renderer.writePDF(to: url) { ctx in
            var y: CGFloat = 0
            var pageNumber = 0
            func newPage() {
                ctx.beginPage()
                pageNumber += 1
                y = margin
                draw("Noise Log · page \(pageNumber)", at: CGPoint(x: margin, y: page.height - margin + 12), size: 8, color: .gray)
            }
            func need(_ h: CGFloat) { if y + h > page.height - margin { newPage() } }
            func line(_ text: String, size: CGFloat = 11, bold: Bool = false, color: UIColor = .black, gap: CGFloat = 4) {
                let h = height(text, size: size, bold: bold, width: width)
                need(h)
                draw(text, in: CGRect(x: margin, y: y, width: width, height: h), size: size, bold: bold, color: color)
                y += h + gap
            }
            func row(_ cells: [String], widths: [CGFloat], bold: Bool = false) {
                need(16)
                var x = margin
                for (c, w) in zip(cells, widths) {
                    draw(c, in: CGRect(x: x, y: y, width: w - 6, height: 14), size: 10, bold: bold)
                    x += w
                }
                y += 16
            }

            newPage()
            line("Noise Level Report", size: 22, bold: true, gap: 10)
            line("Location: \(s.place ?? "Not recorded")")
            if let lat = s.latitude, let lon = s.longitude { line(String(format: "Coordinates: %.5f, %.5f", lat, lon)) }
            line("Started: \(when.string(from: s.start))")
            line("Ended: \(when.string(from: s.end))   (\(clock(s.seconds)) logged)")
            line("Threshold: \(Int(threshold)) dB(A) for at least \(minDuration) s   ·   Calibration: +\(String(format: "%.1f", s.calibration)) dB")
            y += 8

            if let m = summary {
                line("Summary", size: 14, bold: true)
                row(["Average (Leq)", "Highest (Lmax)", "L10", "L90", "Time over threshold"], widths: [100, 100, 80, 80, 156], bold: true)
                row([db(m.leq), db(Double(m.lmax)), db(m.l10), db(m.l90), clock(m.secondsAbove)], widths: [100, 100, 80, 80, 156])
                line("L10 is the level exceeded 10% of the time (the loud parts); L90 is exceeded 90% of the time (the background).",
                     size: 9, color: .darkGray, gap: 12)
            }

            need(250)
            line("Level over time", size: 14, bold: true)
            chart(s, threshold: threshold, in: CGRect(x: margin, y: y, width: width, height: 200), at: at)
            y += 230

            line("Times over \(Int(threshold)) dB(A)", size: 14, bold: true)
            if events.isEmpty {
                line("None lasting \(minDuration) s or longer.")
            } else {
                let w: [CGFloat] = [130, 100, 140, 146]
                row(["Started", "Lasted", "Average", "Peak"], widths: w, bold: true)
                for e in events { row([at(e.start), clock(e.duration), db(e.leq), db(Double(e.peak))], widths: w) }
            }
            y += 8

            if !s.marks.isEmpty {
                line("Notes", size: 14, bold: true)
                for m in s.marks { line("\(at(m.second))  \(m.note)", size: 10) }
                y += 8
            }

            line("How this was measured: the iPhone microphone in measurement mode (no automatic gain), A-weighted, Fast (125 ms) time weighting, one Leq and maximum per second. A phone is not a certified Class 1 or Class 2 sound level meter; levels are estimates whose accuracy depends on calibration.",
                 size: 8, color: .darkGray)
        }
        return url
    }

    private static func chart(_ s: NoiseSession, threshold: Double, in r: CGRect, at: (Int) -> String) {
        guard let ctx = UIGraphicsGetCurrentContext(), !s.leq.isEmpty else { return }
        let points = NoiseStats.downsample(s, bucket: max(1, s.seconds / 600))
        let lo = floor((min(points.map { $0.leq }.min() ?? 30, threshold) - 5) / 10) * 10
        let hi = ceil((max(Double(points.map { $0.max }.max() ?? 80), threshold) + 5) / 10) * 10
        let plot = CGRect(x: r.minX + 36, y: r.minY, width: r.width - 36, height: r.height - 16)
        let yOf = { (v: Double) in plot.maxY - CGFloat((v - lo) / (hi - lo)) * plot.height }
        let xOf = { (sec: Int) in plot.minX + CGFloat(sec) / CGFloat(max(1, s.seconds)) * plot.width }

        ctx.setLineWidth(0.5)
        UIColor.lightGray.setStroke()
        for v in stride(from: lo, through: hi, by: 10) {
            ctx.move(to: CGPoint(x: plot.minX, y: yOf(v)))
            ctx.addLine(to: CGPoint(x: plot.maxX, y: yOf(v)))
            ctx.strokePath()
            draw("\(Int(v))", in: CGRect(x: r.minX, y: yOf(v) - 6, width: 30, height: 12), size: 8, color: .gray, right: true)
        }
        for k in 0...4 {
            let sec = s.seconds * k / 4
            draw(at(sec), in: CGRect(x: xOf(sec) - 40, y: plot.maxY + 3, width: 80, height: 12), size: 8, color: .gray, center: true)
        }
        func trace(_ values: [Double], _ color: UIColor, _ width: CGFloat) {
            ctx.setLineWidth(width)
            color.setStroke()
            for (k, v) in values.enumerated() {
                let p = CGPoint(x: xOf(points[k].second), y: yOf(v))
                if k == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
            }
            ctx.strokePath()
        }
        trace(points.map { Double($0.max) }, UIColor.systemBlue.withAlphaComponent(0.3), 0.75)
        trace(points.map { $0.leq }, .systemBlue, 1.25)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.setLineWidth(1)
        UIColor.systemRed.setStroke()
        ctx.move(to: CGPoint(x: plot.minX, y: yOf(threshold)))
        ctx.addLine(to: CGPoint(x: plot.maxX, y: yOf(threshold)))
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        draw("dB(A). Dark line: average; light: highest; red dashes: threshold.", in: CGRect(x: plot.minX, y: plot.maxY + 15, width: plot.width, height: 12), size: 8, color: .gray)
    }

    private static func attrs(_ size: CGFloat, _ bold: Bool, _ color: UIColor, _ align: NSTextAlignment = .left) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.alignment = align
        p.lineBreakMode = .byWordWrapping
        return [.font: bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size), .foregroundColor: color, .paragraphStyle: p]
    }

    private static func height(_ text: String, size: CGFloat, bold: Bool, width: CGFloat) -> CGFloat {
        ceil((text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin],
                                             attributes: attrs(size, bold, .black), context: nil).height)
    }

    private static func draw(_ text: String, in r: CGRect, size: CGFloat, bold: Bool = false, color: UIColor = .black, right: Bool = false, center: Bool = false) {
        (text as NSString).draw(with: r, options: [.usesLineFragmentOrigin], attributes: attrs(size, bold, color, right ? .right : center ? .center : .left), context: nil)
    }

    private static func draw(_ text: String, at p: CGPoint, size: CGFloat, color: UIColor) {
        (text as NSString).draw(at: p, withAttributes: attrs(size, false, color))
    }
}
