import CoreGraphics
import CoreText
import Foundation

public enum FrameRenderer {
    public static func render(
        image: CGImage,
        metadata: PhotoMetadata,
        recipeName: String,
        recipeShortCode: String,
        options: FrameOptions
    ) -> CGImage {
        if options.style == .none && !options.showDateStamp { return image }

        let edge = CGFloat(min(image.width, image.height))
        guard edge > 0 else { return image }

        let (padding, footer): (CGFloat, CGFloat) = switch options.style {
        case .none, .dateStamp: (0, 0)
        case .galleryMat: (0.06, 0.13)
        case .leicaPlate: (0.025, 0.12)
        case .polaroid: (0.055, 0.20)
        }
        let side = (edge * padding).rounded()
        let bottom = (edge * footer).rounded()
        let photo = CGRect(x: side, y: bottom, width: CGFloat(image.width), height: CGFloat(image.height))
        let canvas = CGRect(x: 0, y: 0, width: photo.maxX + side, height: photo.maxY + side)
        guard let context = CGContext(
            data: nil,
            width: Int(canvas.width),
            height: Int(canvas.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }

        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(true)
        context.setShouldSmoothFonts(true)

        let light = CGColor(srgbRed: 248 / 255, green: 247 / 255, blue: 244 / 255, alpha: 1)
        let dark = CGColor(srgbRed: 20 / 255, green: 20 / 255, blue: 19 / 255, alpha: 1)
        let paper = options.darkSurface ? dark : light
        let ink = options.darkSurface ? light : dark
        let muted = ink.copy(alpha: 0.72)!
        if padding > 0 {
            context.setFillColor(paper)
            context.fill(canvas)
        }
        context.draw(image, in: photo)
        if options.style == .dateStamp || options.showDateStamp {
            stamp(metadata.quartzDateStamp, in: photo, context: context)
        }

        struct MeasuredLine {
            let ctLine: CTLine
            let width: CGFloat
            let ascent: CGFloat
            let descent: CGFloat
            let capHeight: CGFloat
            let containsNonASCII: Bool
        }

        func makeLine(_ text: String, size: CGFloat, font: String, color: CGColor) -> MeasuredLine? {
            guard !text.isEmpty, size > 0 else { return nil }
            let face = CTFontCreateWithName(font as CFString, size, nil)
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): face,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
            ]
            let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let length = CGFloat(CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading))
            guard length > 0 else { return nil }
            let nonASCII = text.unicodeScalars.contains { !$0.isASCII }
            return MeasuredLine(
                ctLine: ctLine,
                width: length,
                ascent: ascent,
                descent: descent,
                capHeight: CTFontGetCapHeight(face),
                containsNonASCII: nonASCII
            )
        }

        @discardableResult
        func drawLine(
            _ measured: MeasuredLine,
            at x: CGFloat,
            _ y: CGFloat,
            maxWidth: CGFloat,
            alignment: CGFloat = 0
        ) -> CGFloat {
            guard maxWidth > 0, measured.width > 0 else { return 0 }
            let scale = min(1.0, maxWidth / measured.width)
            // Center CJK/mixed glyphs by real typographic ascent-descent so tall ideographs
            // never clip or drift, while keeping Latin/monospace cap-centered for crisp alignment.
            let verticalOffset = measured.containsNonASCII
                ? -(measured.ascent - measured.descent) * 0.5
                : -measured.capHeight * 0.5
            context.saveGState()
            context.translateBy(x: x - measured.width * scale * alignment, y: y)
            context.scaleBy(x: scale, y: scale)
            context.textPosition = CGPoint(x: 0, y: verticalOffset)
            CTLineDraw(measured.ctLine, context)
            context.restoreGState()
            return measured.width * scale
        }

        @discardableResult
        func label(
            _ text: String,
            at x: CGFloat,
            _ y: CGFloat,
            width: CGFloat,
            size: CGFloat,
            font: String = "Menlo-Regular",
            color: CGColor,
            alignment: CGFloat = 0
        ) -> CGFloat {
            guard let measured = makeLine(text, size: size, font: font, color: color) else { return 0 }
            return drawLine(measured, at: x, y, maxWidth: width, alignment: alignment)
        }

        @discardableResult
        func drawRecipePill(
            code: String,
            leftX: CGFloat,
            centerY: CGFloat,
            height: CGFloat,
            fontSize: CGFloat,
            maxPillWidth: CGFloat,
            filled: Bool
        ) -> CGFloat {
            let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, height > 0, maxPillWidth > height else { return 0 }
            let textColor = filled ? paper : ink
            guard let measured = makeLine(trimmed, size: fontSize, font: "Menlo-Bold", color: textColor) else {
                return 0
            }
            let horizontalPad = height * 0.45
            let desiredWidth = max(height * 1.65, measured.width + horizontalPad * 2)
            let pillWidth = min(maxPillWidth, desiredWidth)
            let pillRect = CGRect(x: leftX, y: centerY - height / 2, width: pillWidth, height: height)
            let radius = height / 2
            let path = CGPath(roundedRect: pillRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            context.saveGState()
            if filled {
                context.setFillColor(ink)
                context.addPath(path)
                context.fillPath()
            } else {
                context.setStrokeColor(ink.copy(alpha: 0.45)!)
                context.setLineWidth(max(1, edge * 0.0016))
                context.addPath(path)
                context.strokePath()
            }
            context.restoreGState()
            drawLine(measured, at: pillRect.midX, centerY, maxWidth: pillWidth - horizontalPad, alignment: 0.5)
            return pillWidth
        }

        let caption = options.customCaption.trimmingCharacters(in: .whitespacesAndNewlines)
        let telemetry = options.showExifParams ? metadata.telemetryLine : ""
        let trimmedRecipeName = options.showRecipeBadge ? recipeName.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let trimmedShortCode = options.showRecipeBadge ? recipeShortCode.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let left = photo.minX
        let right = photo.maxX
        let width = photo.width

        switch options.style {
        case .none, .dateStamp:
            break

        case .galleryMat:
            let subtitleText = [trimmedRecipeName, caption]
                .filter { !$0.isEmpty }
                .joined(separator: "   ·   ")
            let hasBadge = !trimmedShortCode.isEmpty
            let hasBottomRow = hasBadge || !subtitleText.isEmpty
            let twoLines = hasBottomRow && !telemetry.isEmpty

            if !telemetry.isEmpty {
                label(
                    telemetry,
                    at: photo.midX,
                    bottom * (twoLines ? 0.65 : 0.50),
                    width: width * 0.96,
                    size: edge * 0.022,
                    color: ink,
                    alignment: 0.5
                )
            }

            if hasBottomRow {
                let rowY = bottom * (twoLines ? 0.31 : 0.50)
                let pillHeight = edge * 0.032
                let pillFontSize = edge * 0.018
                let pillGap = edge * 0.014
                let subtitleFontSize = edge * 0.023
                let maxRowWidth = width * 0.96

                if hasBadge && !subtitleText.isEmpty {
                    let badgeMeasure = makeLine(trimmedShortCode, size: pillFontSize, font: "Menlo-Bold", color: ink)
                    let pillWidth = min(
                        maxRowWidth * 0.25,
                        max(pillHeight * 1.65, (badgeMeasure?.width ?? 0) + pillHeight * 0.9)
                    )
                    let textBudget = max(1, maxRowWidth - pillWidth - pillGap)
                    let subtitleMeasure = makeLine(subtitleText, size: subtitleFontSize, font: "HelveticaNeue-Medium", color: muted)
                    let drawnTextWidth = min(textBudget, subtitleMeasure?.width ?? 0)
                    let totalWidth = pillWidth + pillGap + drawnTextWidth
                    let startX = photo.midX - totalWidth / 2
                    let actualPillWidth = drawRecipePill(
                        code: trimmedShortCode,
                        leftX: startX,
                        centerY: rowY,
                        height: pillHeight,
                        fontSize: pillFontSize,
                        maxPillWidth: pillWidth,
                        filled: false
                    )
                    if let subtitleMeasure {
                        drawLine(subtitleMeasure, at: startX + actualPillWidth + pillGap, rowY, maxWidth: textBudget, alignment: 0)
                    }
                } else if hasBadge {
                    let badgeMeasure = makeLine(trimmedShortCode, size: pillFontSize, font: "Menlo-Bold", color: ink)
                    let pillWidth = min(
                        maxRowWidth * 0.35,
                        max(pillHeight * 1.65, (badgeMeasure?.width ?? 0) + pillHeight * 0.9)
                    )
                    drawRecipePill(
                        code: trimmedShortCode,
                        leftX: photo.midX - pillWidth / 2,
                        centerY: rowY,
                        height: pillHeight,
                        fontSize: pillFontSize,
                        maxPillWidth: pillWidth,
                        filled: false
                    )
                } else {
                    label(
                        subtitleText,
                        at: photo.midX,
                        rowY,
                        width: maxRowWidth,
                        size: subtitleFontSize,
                        font: "HelveticaNeue-Medium",
                        color: muted,
                        alignment: 0.5
                    )
                }
            }

        case .leicaPlate:
            let hairline = max(1.0, (edge * 0.0015).rounded())
            context.setFillColor(ink.copy(alpha: 0.22)!)
            context.fill(CGRect(x: left, y: bottom - hairline, width: width, height: hairline))

            let hasCaption = !caption.isEmpty
            let primaryY = hasCaption ? bottom * 0.62 : bottom * 0.50
            let hasBadge = !trimmedShortCode.isEmpty
            let model = options.showDeviceModel ? metadata.deviceModel.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let gap = edge * 0.014
            let minGutter = max(edge * 0.022, width * 0.03)

            // Reserve guaranteed non-overlapping space between left lockup (model + pill) and right telemetry.
            let leftClusterBudget = telemetry.isEmpty ? width : width * 0.44
            let pillHeight = edge * 0.038
            let pillFontSize = edge * 0.021
            let maxPillWidth = hasBadge ? min(edge * 0.125, leftClusterBudget * 0.38) : 0
            let modelBudget = max(0, leftClusterBudget - (hasBadge ? maxPillWidth + gap : 0))

            var cursorX = left
            if !model.isEmpty {
                let modelWidth = label(
                    model,
                    at: cursorX,
                    primaryY,
                    width: modelBudget,
                    size: edge * 0.032,
                    font: "HelveticaNeue-Bold",
                    color: ink
                )
                cursorX += modelWidth
                if hasBadge && modelWidth > 0 {
                    cursorX += gap
                }
            }

            if hasBadge {
                let pillWidth = drawRecipePill(
                    code: trimmedShortCode,
                    leftX: cursorX,
                    centerY: primaryY,
                    height: pillHeight,
                    fontSize: pillFontSize,
                    maxPillWidth: maxPillWidth,
                    filled: true
                )
                cursorX += pillWidth
            }

            if !telemetry.isEmpty {
                let leftUsed = cursorX - left
                let telemetryBudget = leftUsed > 0
                    ? max(width * 0.40, width - leftUsed - minGutter)
                    : width
                label(
                    telemetry,
                    at: right,
                    primaryY,
                    width: telemetryBudget,
                    size: edge * 0.022,
                    color: ink,
                    alignment: 1
                )
            }

            if hasCaption {
                label(
                    caption,
                    at: left,
                    bottom * 0.25,
                    width: width,
                    size: edge * 0.021,
                    font: "HelveticaNeue-Medium",
                    color: muted
                )
            }

        case .polaroid:
            let hasBadge = !trimmedShortCode.isEmpty
            let hasName = !trimmedRecipeName.isEmpty
            let hasLeftTop = hasName || hasBadge
            let twoLeftLines = hasLeftTop && !caption.isEmpty
            let leftBudget = width * 0.44
            let rightBudget = width * 0.50

            if hasLeftTop {
                let topY = bottom * (twoLeftLines ? 0.65 : 0.50)
                var cursorX = left
                if hasBadge {
                    let pillHeight = edge * 0.034
                    let pillWidth = drawRecipePill(
                        code: trimmedShortCode,
                        leftX: cursorX,
                        centerY: topY,
                        height: pillHeight,
                        fontSize: edge * 0.019,
                        maxPillWidth: min(edge * 0.11, leftBudget * 0.34),
                        filled: true
                    )
                    cursorX += pillWidth + (hasName ? edge * 0.014 : 0)
                }
                if hasName {
                    let remaining = max(1, left + leftBudget - cursorX)
                    label(
                        trimmedRecipeName,
                        at: cursorX,
                        topY,
                        width: remaining,
                        size: edge * 0.041,
                        font: "HelveticaNeue-Bold",
                        color: ink
                    )
                }
            }

            if !caption.isEmpty {
                label(
                    caption,
                    at: left,
                    bottom * (twoLeftLines ? 0.33 : 0.50),
                    width: leftBudget,
                    size: edge * 0.028,
                    font: "Georgia-Italic",
                    color: ink
                )
            }

            label(
                metadata.quartzDateStamp,
                at: right,
                bottom * (telemetry.isEmpty ? 0.50 : 0.63),
                width: rightBudget,
                size: edge * 0.024,
                color: muted,
                alignment: 1
            )
            if !telemetry.isEmpty {
                label(
                    telemetry,
                    at: right,
                    bottom * 0.36,
                    width: rightBudget,
                    size: edge * 0.019,
                    color: muted,
                    alignment: 1
                )
            }
        }
        return context.makeImage() ?? image
    }

    private static func stamp(_ date: String, in photo: CGRect, context: CGContext) {
        // Seven-segment 90s quartz date-back numerals in a 5 × 10 cell with segment join gaps.
        let masks = [0x3f, 0x06, 0x5b, 0x4f, 0x66, 0x6d, 0x7d, 0x07, 0x7f, 0x6f]
        let segments: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (0.65, 10, 4.35, 10),
            (5, 9.35, 5, 5.65),
            (5, 4.35, 5, 0.65),
            (0.65, 0, 4.35, 0),
            (0, 0.65, 0, 4.35),
            (0, 5.65, 0, 9.35),
            (0.65, 5, 4.35, 5)
        ]

        let path = CGMutablePath()
        var x: CGFloat = 0
        for character in date {
            if let digit = character.wholeNumberValue {
                for (index, segment) in segments.enumerated() where masks[digit] & (1 << index) != 0 {
                    path.move(to: CGPoint(x: x + segment.0, y: segment.1))
                    path.addLine(to: CGPoint(x: x + segment.2, y: segment.3))
                }
                x += 7.2
            } else {
                if character == "'" {
                    path.move(to: CGPoint(x: x + 1.2, y: 10))
                    path.addLine(to: CGPoint(x: x + 0.5, y: 7.4))
                }
                x += 3.0
            }
        }

        let unit = min(photo.width, photo.height) * 0.004
        let totalWidth = max(x, 52.0)
        let rightMargin: CGFloat = 8.8
        let bottomMargin: CGFloat = 9.0

        context.saveGState()
        context.clip(to: photo)
        context.translateBy(x: photo.maxX - (totalWidth + rightMargin) * unit, y: photo.minY + bottomMargin * unit)
        context.scaleBy(x: unit, y: unit)
        // Subtle 5° forward slant matching classic Contax/Yashica quartz LED backs.
        context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0.085, d: 1, tx: 0, ty: 0))
        context.setLineCap(.round)
        context.setLineJoin(.round)

        // Pass 1: Crimson optical halation bleed into film emulsion.
        context.setShadow(
            offset: .zero,
            blur: unit * 2.6,
            color: CGColor(srgbRed: 1.0, green: 0.14, blue: 0.0, alpha: 0.92)
        )
        context.setStrokeColor(CGColor(srgbRed: 1.0, green: 0.22, blue: 0.03, alpha: 0.68))
        context.setLineWidth(1.65)
        context.addPath(path)
        context.strokePath()

        // Pass 2: Hot glowing amber-orange LED core.
        context.setShadow(
            offset: .zero,
            blur: unit * 0.9,
            color: CGColor(srgbRed: 1.0, green: 0.28, blue: 0.02, alpha: 0.90)
        )
        context.setStrokeColor(CGColor(srgbRed: 1.0, green: 0.68, blue: 0.22, alpha: 0.98))
        context.setLineWidth(0.90)
        context.addPath(path)
        context.strokePath()

        context.restoreGState()
    }
}
