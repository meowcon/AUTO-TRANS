import Foundation
import UIKit
import CoreMedia
import CoreVideo

struct SubtitleRenderState: Equatable {
    var vietnameseText: String
    var japaneseText: String
    var romajiText: String
    var displayMode: SubtitleDisplayMode
    var theme: SubtitleTheme
    var fontSizeScale: Double
    var backgroundOpacity: Double
    var canvasSize: CGSize
    var isListening: Bool
    var isPaused: Bool
    var isBroadcastConnected: Bool
    var audioLevel: Float
    var engineBadge: String

    @MainActor
    static func initial(settings: AppSettings) -> SubtitleRenderState {
        SubtitleRenderState(
            vietnameseText: "JP2Vi Sub sẵn sàng — Hãy phát video tiếng Nhật",
            japaneseText: "日本語の動画を再生してください",
            romajiText: "Nihongo no douga o saisei shite kudasai",
            displayMode: settings.displayMode,
            theme: settings.theme,
            fontSizeScale: settings.fontSizeScale,
            backgroundOpacity: settings.backgroundOpacity,
            canvasSize: settings.pipAspectPreset.pixelSize,
            isListening: false,
            isPaused: false,
            isBroadcastConnected: false,
            audioLevel: 0,
            engineBadge: settings.translationEngine.shortBadge
        )
    }
}

/// Renders crisp bilingual / trilingual Vietnamese + Japanese subtitle frames into
/// IOSurface-backed `CVPixelBuffer`s wrapped as `CMSampleBuffer`s for `AVSampleBufferDisplayLayer` PiP.
final class SubtitleFrameRenderer {
    private var pixelBufferPool: CVPixelBufferPool?
    private var poolSize: CGSize = .zero

    func makeSampleBuffer(for state: SubtitleRenderState) -> CMSampleBuffer? {
        let width = max(320, Int(state.canvasSize.width))
        let height = max(160, Int(state.canvasSize.height))
        let targetSize = CGSize(width: width, height: height)

        guard let pixelBuffer = dequeuePixelBuffer(size: targetSize) else {
            return nil
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return nil
        }

        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let context = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        // Flip coordinates so UIKit/NSAttributedString renders upright (origin top-left)
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        UIGraphicsPushContext(context)
        drawFrame(in: CGRect(x: 0, y: 0, width: width, height: height), state: state)
        UIGraphicsPopContext()

        var formatDesc: CMVideoFormatDescription?
        let fmtStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDesc
        )
        guard fmtStatus == noErr, let formatDesc = formatDesc else {
            return nil
        }

        let nowPTS = CMClockGetTime(CMClockGetHostTimeClock())
        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: nowPTS,
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDesc,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )

        guard sbStatus == noErr, let buffer = sampleBuffer else {
            return nil
        }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }

        return buffer
    }

    // MARK: - Drawing

    private func drawFrame(in bounds: CGRect, state: SubtitleRenderState) {
        let palette = ThemePalette.palette(for: state.theme, opacity: state.backgroundOpacity)

        // Clear outer frame to dark cinema backdrop
        palette.outerFill.setFill()
        UIRectFill(bounds)

        // Subtle inner rounded subtitle card
        let inset: CGFloat = 14
        let cardRect = bounds.insetBy(dx: inset, dy: inset)
        let cardPath = UIBezierPath(roundedRect: cardRect, cornerRadius: 22)
        palette.cardFill.setFill()
        cardPath.fill()

        palette.borderColor.setStroke()
        cardPath.lineWidth = 2.0
        cardPath.stroke()

        // Top micro status bar
        let padX: CGFloat = 24
        let topY = cardRect.minY + 18
        let dotDiameter: CGFloat = 12
        let dotRect = CGRect(x: cardRect.minX + padX, y: topY + 5, width: dotDiameter, height: dotDiameter)
        statusDotColor(for: state).setFill()
        UIBezierPath(ovalIn: dotRect).fill()

        let statusText: String
        if state.isPaused {
            statusText = "TẠM DỪNG • \(state.engineBadge)"
        } else if state.isBroadcastConnected {
            statusText = "ĐANG THU HỆ THỐNG • \(state.engineBadge)"
        } else if state.isListening {
            statusText = "ĐANG NGHE TIẾNG NHẬT • \(state.engineBadge)"
        } else {
            statusText = "CHỜ ÂM THANH • \(state.engineBadge)"
        }

        let badgeAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 17, weight: .bold),
            .foregroundColor: palette.badgeText
        ]
        (statusText as NSString).draw(
            at: CGPoint(x: dotRect.maxX + 10, y: topY),
            withAttributes: badgeAttrs
        )

        // Mini audio level visualizer bars at top-right
        drawAudioBars(
            level: state.isPaused ? 0 : state.audioLevel,
            topRight: CGPoint(x: cardRect.maxX - padX, y: topY + 2),
            accentColor: palette.accentColor
        )

        // Subtitle content area
        let contentTop = topY + 34
        let contentWidth = cardRect.width - (padX * 2)
        let contentHeight = max(80, cardRect.maxY - contentTop - 16)
        let contentRect = CGRect(x: cardRect.minX + padX, y: contentTop, width: contentWidth, height: contentHeight)

        let viText = state.vietnameseText.trimmingCharacters(in: .whitespacesAndNewlines)
        let jpText = state.japaneseText.trimmingCharacters(in: .whitespacesAndNewlines)
        let romajiText = state.romajiText.trimmingCharacters(in: .whitespacesAndNewlines)

        let displayVI = viText.isEmpty ? "Đang lắng nghe lời thoại tiếng Nhật..." : viText

        let hasJP = (state.displayMode == .bilingual || state.displayMode == .trilingualWithRomaji) && !jpText.isEmpty
        let hasRomaji = state.displayMode == .trilingualWithRomaji && !romajiText.isEmpty

        let viBudgetRatio: CGFloat = hasJP ? (hasRomaji ? 0.56 : 0.68) : 0.96
        let viMaxHeight = contentRect.height * viBudgetRatio

        let viAttrString = fittedVietnameseString(
            text: displayVI,
            maxWidth: contentRect.width,
            maxHeight: viMaxHeight,
            scale: CGFloat(state.fontSizeScale),
            color: palette.vietnameseColor
        )

        let viBounding = viAttrString.boundingRect(
            with: CGSize(width: contentRect.width, height: viMaxHeight),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        let actualVIHeight = ceil(viBounding.height)

        // Center vertically when showing Vietnamese only; stack cleanly otherwise
        var currentY = contentRect.minY
        if !hasJP && !hasRomaji {
            currentY = contentRect.minY + max(0, (contentRect.height - actualVIHeight) * 0.45)
        }

        let viRect = CGRect(x: contentRect.minX, y: currentY, width: contentRect.width, height: actualVIHeight + 4)
        viAttrString.draw(with: viRect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        currentY = viRect.maxY + 8

        if hasJP && currentY < contentRect.maxY - 22 {
            let jpRemaining = contentRect.maxY - currentY - (hasRomaji ? 26 : 0)
            let jpFontSize = max(17, min(26, 22 * CGFloat(state.fontSizeScale)))
            let jpPara = NSMutableParagraphStyle()
            jpPara.alignment = .center
            jpPara.lineBreakMode = .byTruncatingTail

            let jpAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: jpFontSize, weight: .medium),
                .foregroundColor: palette.japaneseColor,
                .paragraphStyle: jpPara
            ]
            let jpAttr = NSAttributedString(string: jpText, attributes: jpAttrs)
            let jpRect = CGRect(
                x: contentRect.minX,
                y: currentY,
                width: contentRect.width,
                height: max(24, jpRemaining)
            )
            jpAttr.draw(with: jpRect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)

            let jpMeasured = jpAttr.boundingRect(
                with: jpRect.size,
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            currentY += min(jpRect.height, ceil(jpMeasured.height)) + 4
        }

        if hasRomaji && currentY < contentRect.maxY - 16 {
            let romajiFontSize = max(14, min(20, 17 * CGFloat(state.fontSizeScale)))
            let romajiPara = NSMutableParagraphStyle()
            romajiPara.alignment = .center
            romajiPara.lineBreakMode = .byTruncatingTail

            let romajiAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: romajiFontSize, weight: .regular),
                .foregroundColor: palette.romajiColor,
                .paragraphStyle: romajiPara
            ]
            let romajiAttr = NSAttributedString(string: romajiText, attributes: romajiAttrs)
            let romajiRect = CGRect(
                x: contentRect.minX,
                y: currentY,
                width: contentRect.width,
                height: max(20, contentRect.maxY - currentY)
            )
            romajiAttr.draw(with: romajiRect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
    }

    private func fittedVietnameseString(
        text: String,
        maxWidth: CGFloat,
        maxHeight: CGFloat,
        scale: CGFloat,
        color: UIColor
    ) -> NSAttributedString {
        let baseFontSize = 38.0 * max(0.75, min(1.45, scale))
        let minFontSize: CGFloat = 20.0
        var candidateSize = baseFontSize

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 3

        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.75)
        shadow.shadowOffset = CGSize(width: 0, height: 2)
        shadow.shadowBlurRadius = 4

        while candidateSize > minFontSize {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: candidateSize, weight: .bold),
                .foregroundColor: color,
                .paragraphStyle: paragraph,
                .shadow: shadow
            ]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let rect = attrStr.boundingRect(
                with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            if ceil(rect.height) <= maxHeight {
                return attrStr
            }
            candidateSize -= 2.5
        }

        let fallbackAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: minFontSize, weight: .bold),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
            .shadow: shadow
        ]
        return NSAttributedString(string: text, attributes: fallbackAttrs)
    }

    private func drawAudioBars(level: Float, topRight: CGPoint, accentColor: UIColor) {
        let barCount = 5
        let barWidth: CGFloat = 5
        let gap: CGFloat = 4
        let maxBarHeight: CGFloat = 18
        let normalized = CGFloat(max(0, min(1, level * 5.0)))

        for i in 0..<barCount {
            let weight = CGFloat(i + 1) / CGFloat(barCount)
            let active = normalized >= (weight * 0.65)
            let h = max(5, maxBarHeight * (0.35 + 0.65 * weight))
            let x = topRight.x - CGFloat(barCount - i) * (barWidth + gap)
            let y = topRight.y + (maxBarHeight - h)
            let rect = CGRect(x: x, y: y, width: barWidth, height: h)
            (active ? accentColor : accentColor.withAlphaComponent(0.24)).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: 2.5).fill()
        }
    }

    private func statusDotColor(for state: SubtitleRenderState) -> UIColor {
        if state.isPaused {
            return UIColor.systemOrange
        } else if state.isBroadcastConnected || state.isListening {
            return UIColor.systemGreen
        } else {
            return UIColor.systemCyan
        }
    }

    // MARK: - CVPixelBufferPool (IOSurface-backed)

    private func dequeuePixelBuffer(size: CGSize) -> CVPixelBuffer? {
        if pixelBufferPool == nil || poolSize != size {
            pixelBufferPool = createPool(size: size)
            poolSize = size
        }

        guard let pool = pixelBufferPool else { return nil }
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
        if status == kCVReturnSuccess {
            return pixelBuffer
        }
        return nil
    }

    private func createPool(size: CGSize) -> CVPixelBufferPool? {
        let poolAttributes: [String: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey as String: 3
        ]
        let pixelAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]

        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            poolAttributes as CFDictionary,
            pixelAttributes as CFDictionary,
            &pool
        )
        return pool
    }
}

private struct ThemePalette {
    let outerFill: UIColor
    let cardFill: UIColor
    let borderColor: UIColor
    let badgeText: UIColor
    let accentColor: UIColor
    let vietnameseColor: UIColor
    let japaneseColor: UIColor
    let romajiColor: UIColor

    static func palette(for theme: SubtitleTheme, opacity: Double) -> ThemePalette {
        let alpha = CGFloat(max(0.65, min(1.0, opacity)))
        switch theme {
        case .cinemaDark:
            return ThemePalette(
                outerFill: UIColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1.0),
                cardFill: UIColor(red: 0.09, green: 0.11, blue: 0.17, alpha: alpha),
                borderColor: UIColor(red: 0.31, green: 0.27, blue: 0.90, alpha: 0.55),
                badgeText: UIColor(white: 0.78, alpha: 1.0),
                accentColor: UIColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1.0),
                vietnameseColor: .white,
                japaneseColor: UIColor(red: 0.99, green: 0.83, blue: 0.40, alpha: 0.95),
                romajiColor: UIColor(white: 0.75, alpha: 0.88)
            )
        case .netflixYellow:
            return ThemePalette(
                outerFill: UIColor.black,
                cardFill: UIColor(red: 0.07, green: 0.07, blue: 0.08, alpha: alpha),
                borderColor: UIColor(red: 0.98, green: 0.75, blue: 0.14, alpha: 0.50),
                badgeText: UIColor(white: 0.75, alpha: 1.0),
                accentColor: UIColor(red: 0.98, green: 0.75, blue: 0.14, alpha: 1.0),
                vietnameseColor: UIColor(red: 1.0, green: 0.86, blue: 0.24, alpha: 1.0),
                japaneseColor: UIColor(white: 0.92, alpha: 0.92),
                romajiColor: UIColor(white: 0.70, alpha: 0.85)
            )
        case .highContrast:
            return ThemePalette(
                outerFill: UIColor.black,
                cardFill: UIColor(white: 0.03, alpha: alpha),
                borderColor: UIColor.systemCyan.withAlphaComponent(0.75),
                badgeText: UIColor.systemCyan,
                accentColor: UIColor.systemCyan,
                vietnameseColor: UIColor(red: 0.35, green: 0.95, blue: 1.0, alpha: 1.0),
                japaneseColor: .white,
                romajiColor: UIColor(white: 0.80, alpha: 0.90)
            )
        case .midnightBlue:
            return ThemePalette(
                outerFill: UIColor(red: 0.03, green: 0.06, blue: 0.14, alpha: 1.0),
                cardFill: UIColor(red: 0.07, green: 0.13, blue: 0.27, alpha: alpha),
                borderColor: UIColor(red: 0.38, green: 0.65, blue: 0.98, alpha: 0.60),
                badgeText: UIColor(red: 0.72, green: 0.85, blue: 1.0, alpha: 1.0),
                accentColor: UIColor(red: 0.38, green: 0.82, blue: 1.0, alpha: 1.0),
                vietnameseColor: .white,
                japaneseColor: UIColor(red: 0.65, green: 0.85, blue: 1.0, alpha: 0.95),
                romajiColor: UIColor(red: 0.70, green: 0.78, blue: 0.90, alpha: 0.88)
            )
        }
    }
}
