import UIKit

/// 家庭成长周报（PDF）：把 `/parent/summary` 的聚合数据排成一份 A4 周报，
/// 可打印或导出 PDF 分享给家人。
///
/// 纯客户端生成（不需要新后端接口）；数据全部来自 `ParentSummaryDTO`。
enum ParentWeeklyReportService {
    /// A4 = 210×297mm@72dpi（PDF 单位 pt）
    private static let a4 = CGSize(width: 595.28, height: 841.89)

    struct Input {
        var familyName: String
        var family: ParentFamilyDTO
        var members: [ParentMemberDTO]
        var mentionPhonemes: Bool
    }

    static func makePDF(_ input: Input) -> Data? {
        guard !input.members.isEmpty else { return nil }

        let media = a4
        let margin: CGFloat = 44
        let contentWidth = media.width - margin * 2
        let bottomLimit = media.height - margin - 48

        let titleFont = UIFont.systemFont(ofSize: 24, weight: .bold)
        let subtitleFont = UIFont.systemFont(ofSize: 10)
        let sectionFont = UIFont.systemFont(ofSize: 13, weight: .bold)
        let memberFont = UIFont.systemFont(ofSize: 12, weight: .bold)
        let bodyFont = UIFont.systemFont(ofSize: 10)
        let smallFont = UIFont.systemFont(ofSize: 9)
        let footerFont = UIFont.systemFont(ofSize: 9)

        let titleAttrs = attrs(titleFont)
        let subtitleAttrs = attrs(subtitleFont, UIColor(white: 0.35, alpha: 1))
        let sectionAttrs = attrs(sectionFont)
        let memberAttrs = attrs(memberFont)
        let bodyAttrs = attrs(bodyFont, lineSpacing: 3)
        let smallAttrs = attrs(smallFont, UIColor(white: 0.3, alpha: 1))
        let footerAttrs = attrs(footerFont, UIColor(white: 0.3, alpha: 1))

        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: media))
        return renderer.pdfData { ctx in
            var page = 0
            var y: CGFloat = margin

            func beginPage() {
                ctx.beginPage()
                page += 1
                y = margin
            }

            func endPage() {
                drawFooter(page: page, media: media, margin: margin, attrs: footerAttrs)
            }

            func ensure(_ height: CGFloat) {
                if y + height > bottomLimit {
                    endPage()
                    beginPage()
                }
            }

            beginPage()

            // 标题区
            drawText("家庭成长周报", at: CGPoint(x: margin, y: y), width: contentWidth, attrs: titleAttrs)
            y += textSize("家庭成长周报", width: contentWidth, attrs: titleAttrs).height + 4
            let subtitle = "\(input.familyName) · 近 7 天 · 生成于 \(todayText())"
            drawText(subtitle, at: CGPoint(x: margin, y: y), width: contentWidth, attrs: subtitleAttrs)
            y += textSize(subtitle, width: contentWidth, attrs: subtitleAttrs).height + 10
            strokeLine(from: CGPoint(x: margin, y: y), to: CGPoint(x: media.width - margin, y: y), color: UIColor(white: 0.55, alpha: 1))
            y += 14

            // 家庭概览
            drawText("🏠 家庭概览", at: CGPoint(x: margin, y: y), width: contentWidth, attrs: sectionAttrs)
            y += textSize("🏠 家庭概览", width: contentWidth, attrs: sectionAttrs).height + 6

            let overview = [
                "本周练习：\(minutesText(input.family.minutes7d)) 分钟",
                "今日练习：\(minutesText(input.family.minutesToday)) 分钟",
                "家庭成员：\(input.family.members ?? input.members.count) 人 · 孩子 \(input.family.children?.count ?? childCount(input.members)) 人",
                "可练习语料：\(input.family.sentenceCount ?? 0) 句 · 对话场景：\(input.family.scenarioCount ?? 0) 个"
            ]
            for line in overview {
                ensure(16)
                drawText("· \(line)", at: CGPoint(x: margin, y: y), width: contentWidth, attrs: bodyAttrs)
                y += textSize(line, width: contentWidth - 12, attrs: bodyAttrs).height + 5
            }
            y += 8

            // 逐成员
            drawText("👧🧑 成员表现", at: CGPoint(x: margin, y: y), width: contentWidth, attrs: sectionAttrs)
            y += textSize("👧🧑 成员表现", width: contentWidth, attrs: sectionAttrs).height + 8

            for member in input.members {
                var lines: [String] = []
                let name = (member.displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let title = name.isEmpty ? "成员" : name
                let roleText = member.role == "child" ? "孩子" : "家长"
                let levelText = (member.cefrLevel ?? "").uppercased()
                var meta = "\(roleText)"
                if !levelText.isEmpty { meta += " · 等级 \(levelText)" }
                if let today = member.today, let remaining = today.remainingMinutes {
                    meta += " · 今日剩余 \(minutesText(remaining)) 分钟"
                } else if let limit = member.dailyLimitMinutes {
                    meta += " · 每日上限 \(limit) 分钟"
                }

                let week = member.week
                lines.append("本周：练习 \(minutesText(week?.minutes)) 分钟 · 朗读 \(week?.attempts ?? 0) 次 · 平均发音 \(scoreText(week?.avgPron))")
                if let today = member.today {
                    lines.append("今日：练习 \(minutesText(today.totalMinutes ?? today.minutes)) 分钟 · 朗读 \(today.attemptCount ?? 0) 次 · 对话 \(today.chatTurns ?? 0) 轮")
                }
                if let totals = member.totals {
                    lines.append("累计：朗读 \(totals.attempts ?? 0) 次 · 对话 \(totals.chatSessions ?? 0) 场 · 平均发音 \(scoreText(totals.avgPron))")
                }
                if let trend = member.trend, !trend.isEmpty {
                    let tail = trend.suffix(7).map { point in
                        "\(shortDate(point.date)) \(scoreText(point.avgPron))（\(point.attempts ?? 0) 次）"
                    }
                    lines.append("近期曲线：" + tail.joined(separator: " · "))
                }
                if input.mentionPhonemes, let phonemes = member.topPhonemes, !phonemes.isEmpty {
                    let weak = phonemes.prefix(3).map { item in
                        "/\(item.phoneme ?? "")/ \(scoreText(item.avgScore))"
                    }
                    lines.append("最需要练的音：" + weak.joined(separator: "、"))
                }
                if let words = member.topWords, !words.isEmpty {
                    let top = words.prefix(3).map { item in
                        "\(item.word ?? "")（\(item.count ?? 0) 次）"
                    }
                    lines.append("高频词：" + top.joined(separator: "、"))
                }
                if let blind = member.blind, let current = blind.current, let score = current.avgPron {
                    var line = "盲测：最近 \(scoreText(score)) 分"
                    if let delta = blind.deltaPron {
                        line += "（较上次 \(deltaText(delta))）"
                    }
                    if let items = current.itemCount, items > 0 {
                        line += " · \(items) 题"
                    }
                    lines.append(line)
                }

                // 估算整块高度，避免标题与内容被分页拆开
                let headerHeight = textSize(title, width: contentWidth, attrs: memberAttrs).height
                let metaHeight = textSize(meta, width: contentWidth, attrs: smallAttrs).height
                let bodyHeight = lines.reduce(CGFloat(0)) { sum, line in
                    sum + textSize(line, width: contentWidth - 12, attrs: bodyAttrs).height + 4
                }
                ensure(headerHeight + metaHeight + bodyHeight + 28)

                drawText(title, at: CGPoint(x: margin, y: y), width: contentWidth, attrs: memberAttrs)
                y += headerHeight + 1
                drawText(meta, at: CGPoint(x: margin, y: y), width: contentWidth, attrs: smallAttrs)
                y += metaHeight + 5
                strokeLine(
                    from: CGPoint(x: margin, y: y),
                    to: CGPoint(x: media.width - margin, y: y),
                    color: UIColor(white: 0.85, alpha: 1)
                )
                y += 6
                for line in lines {
                    let height = textSize(line, width: contentWidth - 12, attrs: bodyAttrs).height
                    ensure(height + 6)
                    drawText("· \(line)", at: CGPoint(x: margin, y: y), width: contentWidth - 12, attrs: bodyAttrs)
                    y += height + 4
                }
                y += 12
            }

            // 结尾提示
            ensure(40)
            strokeLine(
                from: CGPoint(x: margin, y: y),
                to: CGPoint(x: media.width - margin, y: y),
                color: UIColor(white: 0.8, alpha: 1)
            )
            y += 10
            drawText(
                "说明：分数为服务端语音评测的综合分（0–100）；本周数据按最近 7 天统计。周报只包含汇总与诊断，不含孩子的录音内容。",
                at: CGPoint(x: margin, y: y),
                width: contentWidth,
                attrs: smallAttrs
            )

            endPage()
        }
    }

    // MARK: - 工具

    private static func childCount(_ members: [ParentMemberDTO]) -> Int {
        members.filter { $0.role == "child" }.count
    }

    private static func minutesText(_ value: Double?) -> String {
        guard let value else { return "—" }
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        return String(format: "%.1f", rounded)
    }

    private static func scoreText(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f", value)
    }

    private static func deltaText(_ value: Double) -> String {
        let sign = value >= 0 ? "+" : ""
        return "\(sign)\(String(format: "%.1f", value))"
    }

    private static func shortDate(_ raw: String?) -> String {
        guard let raw, raw.count >= 10 else { return "—" }
        return String(raw.dropFirst(5))
    }

    private static func todayText() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy/M/d"
        return formatter.string(from: Date())
    }

    private static func attrs(
        _ font: UIFont,
        _ color: UIColor = .black,
        lineSpacing: CGFloat = 0
    ) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.lineBreakMode = .byWordWrapping
        return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    }

    private static func textSize(_ text: String, width: CGFloat, attrs: [NSAttributedString.Key: Any]) -> CGSize {
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs,
            context: nil
        )
        return CGSize(width: ceil(rect.width), height: ceil(rect.height))
    }

    private static func drawText(
        _ text: String,
        at origin: CGPoint,
        width: CGFloat,
        attrs: [NSAttributedString.Key: Any]
    ) {
        (text as NSString).draw(
            with: CGRect(x: origin.x, y: origin.y, width: width, height: 20_000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs,
            context: nil
        )
    }

    private static func strokeLine(from: CGPoint, to: CGPoint, color: UIColor) {
        color.setStroke()
        let path = UIBezierPath()
        path.move(to: from)
        path.addLine(to: to)
        path.lineWidth = 0.6
        path.stroke()
    }

    private static func drawFooter(
        page: Int,
        media: CGSize,
        margin: CGFloat,
        attrs: [NSAttributedString.Key: Any]
    ) {
        let footerY = media.height - margin - 20
        strokeLine(
            from: CGPoint(x: margin, y: footerY - 8),
            to: CGPoint(x: media.width - margin, y: footerY - 8),
            color: UIColor(white: 0.75, alpha: 1)
        )
        drawText("英语教练 · 家庭成长周报", at: CGPoint(x: margin, y: footerY), width: media.width - margin * 2 - 70, attrs: attrs)
        let right = "第 \(page) 页"
        let width = textSize(right, width: media.width, attrs: attrs).width
        drawText(right, at: CGPoint(x: media.width - margin - width, y: footerY), width: width + 1, attrs: attrs)
    }
}
