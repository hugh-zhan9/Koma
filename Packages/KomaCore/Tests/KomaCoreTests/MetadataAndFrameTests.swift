import CoreImage
import Foundation
import ImageIO
import KomaCore
import Testing
import UniformTypeIdentifiers

func jpeg(_ image: CGImage, properties: [CFString: Any] = [:]) throws -> Data {
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
}

struct EXIFTests {
    @Test(arguments: [1, 4, 5, 6, 7, 8])
    func realJPEG(orientation: Int) throws {
        let image = try #require(testContext.createCGImage(solid(.red), from: testBounds))
        let exif: [CFString: Any] = [
            kCGImagePropertyExifFocalLenIn35mmFilm: 50,
            kCGImagePropertyExifFNumber: 2.8,
            kCGImagePropertyExifExposureTime: 1.0 / 250,
            kCGImagePropertyExifISOSpeedRatings: [320],
            kCGImagePropertyExifExposureBiasValue: -0.5,
            kCGImagePropertyExifLensModel: "Prime 50",
            kCGImagePropertyExifDateTimeOriginal: "2026:12:25 17:04:03"
        ]
        let data = try jpeg(image, properties: [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyExifDictionary: exif,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Koma Camera"]
        ])
        let metadata = EXIFExtractor.extractMetadata(
            from: data, filename: "photo.jpg", format: .heif, aspectRatio: .fourThree
        )
        #expect(metadata.filename == "photo.jpg")
        #expect(metadata.fileSizeBytes == Int64(data.count))
        #expect(metadata.pixelWidth == (orientation >= 5 ? 240 : 320))
        #expect(metadata.pixelHeight == (orientation >= 5 ? 320 : 240))
        #expect(metadata.focalLength35mm == 50)
        #expect(abs(metadata.aperture - 2.8) < 0.000001)
        #expect(abs(metadata.shutterSeconds - 0.004) < 0.000001)
        #expect(metadata.iso == 320 && metadata.evBias == -0.5)
        #expect(metadata.lensName == "Prime 50" && metadata.deviceModel == "Koma Camera")
        let date = Calendar(identifier: .gregorian).date(from: DateComponents(
            year: 2026, month: 12, day: 25, hour: 17, minute: 4, second: 3
        ))
        #expect(metadata.capturedAt == date)
    }

    @Test func missingTags() throws {
        let image = try #require(testContext.createCGImage(solid(.black), from: testBounds))
        let data = try jpeg(image, properties: [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifExposureBiasValue: 0.0]
        ])
        let metadata = EXIFExtractor.extractMetadata(
            from: data, filename: "fallback.jpg", format: .raw, aspectRatio: .threeTwo,
            fallbackFocalLength35mm: 35, fallbackAperture: 2, fallbackShutterSeconds: 0.02,
            fallbackISO: 800, fallbackEVBias: 1, fallbackLensName: "Lens", fallbackDeviceModel: "Body"
        )
        #expect(metadata.focalLength35mm == 35 && metadata.aperture == 2)
        #expect(metadata.iso == 800 && metadata.shutterSeconds == 0.02)
        #expect(metadata.lensName == "Lens" && metadata.deviceModel == "Body")
        #expect(metadata.evBias == 0)
        #expect(metadata.format == .raw && metadata.aspectRatio == .threeTwo)
        let absent = EXIFExtractor.extractMetadata(
            from: try jpeg(image), filename: "no-exif.jpg", format: .heif, aspectRatio: .fourThree,
            fallbackEVBias: 0.75
        )
        #expect(absent.evBias == 0.75)
    }

    @Test(arguments: ExportFormat.allCases)
    func imageExporterEXIFRoundTrip(format: ExportFormat) throws {
        let rect = CGRect(x: 0, y: 0, width: 480, height: 320)
        let cgImage = try #require(testContext.createCGImage(solid(CIColor(red: 0.4, green: 0.55, blue: 0.7), in: rect), from: rect))

        let captureDate = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(
            year: 2026, month: 12, day: 25, hour: 14, minute: 32, second: 18
        )))
        let original = PhotoMetadata(
            filename: "KOMA_0042.HEIC",
            capturedAt: captureDate,
            focalLength35mm: 35,
            aperture: 1.8,
            shutterSeconds: 1.0 / 500.0,
            iso: 640,
            evBias: -0.7,
            fileSizeBytes: 0,
            pixelWidth: 480,
            pixelHeight: 320,
            format: .heif,
            aspectRatio: .threeTwo,
            lensName: "iPhone 17 Pro back camera 35mm f/1.8",
            deviceModel: "iPhone 17 Pro"
        )

        let encoded = try #require(ImageExporter.encodeImage(
            cgImage,
            metadata: original,
            recipeName: "Portra 400",
            format: format,
            quality: 0.95
        ))
        #expect(!encoded.isEmpty)

        let detectedExt = ImageExporter.fileExtension(for: encoded, fallback: format)
        #expect(detectedExt == "HEIC" || detectedExt == "JPG")
        if format == .jpeg {
            #expect(detectedExt == "JPG")
        }

        // Verify EXIF round-trip via EXIFExtractor with deliberately different fallbacks so we prove
        // every field came from embedded EXIF/TIFF rather than defaults.
        let extracted = EXIFExtractor.extractMetadata(
            from: encoded,
            filename: "exported.\(detectedExt)",
            format: .heif,
            aspectRatio: .threeTwo,
            fallbackFocalLength35mm: 99,
            fallbackAperture: 9.9,
            fallbackShutterSeconds: 5.0,
            fallbackISO: 9999,
            fallbackEVBias: 2.0,
            fallbackLensName: "WRONG_LENS",
            fallbackDeviceModel: "WRONG_DEVICE"
        )
        #expect(extracted.focalLength35mm == 35)
        #expect(abs(extracted.aperture - 1.8) < 0.001)
        #expect(abs(extracted.shutterSeconds - 0.002) < 0.0001)
        #expect(extracted.iso == 640)
        #expect(abs(extracted.evBias - (-0.7)) < 0.005)
        #expect(abs(extracted.capturedAt.timeIntervalSince(captureDate)) < 1.0)
        #expect(extracted.deviceModel == "iPhone 17 Pro")
        #expect(extracted.lensName == "iPhone 17 Pro back camera 35mm f/1.8")
        #expect(extracted.pixelWidth == 480 && extracted.pixelHeight == 320)

        // Verify raw TIFF/EXIF tags (Make, Software, DateTimeDigitized, UserComment).
        let source = try #require(CGImageSourceCreateWithData(encoded as CFData, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let tiff = try #require(props[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        let exif = try #require(props[kCGImagePropertyExifDictionary] as? [CFString: Any])
        #expect(tiff[kCGImagePropertyTIFFMake] as? String == "Apple")
        #expect(tiff[kCGImagePropertyTIFFModel] as? String == "iPhone 17 Pro")
        #expect(tiff[kCGImagePropertyTIFFSoftware] as? String == "Koma")
        #expect(exif[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:12:25 14:32:18")
        #expect(exif[kCGImagePropertyExifDateTimeDigitized] as? String == "2026:12:25 14:32:18")
        let comment = try #require(exif[kCGImagePropertyExifUserComment] as? String)
        #expect(comment.contains("Portra 400"))

        // Verify nil recipeName writes default UserComment cleanly.
        let noRecipeEncoded = try #require(ImageExporter.encodeImage(
            cgImage,
            metadata: original,
            recipeName: nil,
            format: .jpeg,
            quality: 0.9
        ))
        let noRecipeSrc = try #require(CGImageSourceCreateWithData(noRecipeEncoded as CFData, nil))
        let noRecipeProps = try #require(CGImageSourceCopyPropertiesAtIndex(noRecipeSrc, 0, nil) as? [CFString: Any])
        let noRecipeExif = try #require(noRecipeProps[kCGImagePropertyExifDictionary] as? [CFString: Any])
        #expect((noRecipeExif[kCGImagePropertyExifUserComment] as? String)?.contains("Koma") == true)
    }
}

struct FrameTests {
    @Test(arguments: PhotoFrameStyle.allCases)
    func layoutAndStamp(style: PhotoFrameStyle) throws {
        let rect = CGRect(x: 0, y: 0, width: 800, height: 600)
        let source = try #require(testContext.createCGImage(solid(.black, in: rect), from: rect))
        let metadata = PhotoMetadata(filename: "photo.heic", iso: 200)
        func render(_ stamp: Bool, dark: Bool = false) -> CGImage {
            FrameRenderer.render(
                image: source, metadata: metadata, recipeName: "Nino Neg", recipeShortCode: "CC",
                options: FrameOptions(style: style, darkSurface: dark, showDateStamp: stamp, customCaption: "Kyoto")
            )
        }
        let result = render(false)
        let (width, height, side, bottom) = switch style {
        case .none, .dateStamp: (800, 600, 0, 0)
        case .galleryMat: (872, 714, 36, 78)
        case .leicaPlate: (830, 687, 15, 72)
        case .polaroid: (866, 753, 33, 120)
        }
        #expect(result.width == width && result.height == height)
        if style == .none { #expect(result === source) }
        let stamped = render(true, dark: true)
        let corner = CGRect(x: side + 640, y: bottom, width: 160, height: 60)
        let original = pixels(CIImage(cgImage: result).cropped(to: corner))
        let dated = pixels(CIImage(cgImage: stamped).cropped(to: corner))
        let red = stride(from: 0, to: dated.count, by: 4)
        #expect(red.contains { dated[$0] > 180 && dated[$0] > dated[$0 + 1] && dated[$0 + 1] > dated[$0 + 2] })
        #expect(red.contains { original[$0] > 180 } == (style == .dateStamp))
        if bottom > 0 {
            let footer = CGRect(x: 0, y: 0, width: width, height: bottom - 1)
            let paper = pixels(CIImage(cgImage: result).cropped(to: footer))
            let dark = pixels(CIImage(cgImage: stamped).cropped(to: footer))
            #expect(Array(paper.prefix(3)) == [248, 247, 244])
            #expect(Array(dark.prefix(3)) == [20, 20, 19])
            #expect(paper.contains { $0 < 140 })
        }
    }

    @Test(arguments: [
        (600, 800),   // 3:4 portrait
        (540, 960),   // 9:16 portrait
        (800, 600),   // 4:3 landscape
        (960, 540),   // 16:9 landscape
        (700, 700),   // 1:1 square
    ])
    func multiAspectRatiosCJKAndNoOverlap(size: (Int, Int)) throws {
        let (w, h) = size
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        let source = try #require(testContext.createCGImage(solid(.black, in: rect), from: rect))
        let date = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(
            year: 2026, month: 12, day: 25, hour: 16, minute: 0, second: 0
        )))
        let metadata = PhotoMetadata(
            filename: "KOMA_0008.HEIC",
            capturedAt: date,
            focalLength35mm: 24,
            aperture: 1.8,
            shutterSeconds: 1.0 / 125.0,
            iso: 400,
            evBias: 0.3,
            pixelWidth: w,
            pixelHeight: h,
            deviceModel: "iPhone 17 Pro Max"
        )

        let edge = CGFloat(min(w, h))
        for style in [PhotoFrameStyle.galleryMat, .leicaPlate, .polaroid, .dateStamp] {
            let options = FrameOptions(
                style: style,
                darkSurface: false,
                showDeviceModel: true,
                showRecipeBadge: true,
                showExifParams: true,
                showDateStamp: true,
                customCaption: "京都 · 岚山秋日漫步"
            )
            let rendered = FrameRenderer.render(
                image: source,
                metadata: metadata,
                recipeName: "Cine 800T",
                recipeShortCode: "8T",
                options: options
            )

            let (padding, footerRatio): (CGFloat, CGFloat) = switch style {
            case .none, .dateStamp: (0, 0)
            case .galleryMat: (0.06, 0.13)
            case .leicaPlate: (0.025, 0.12)
            case .polaroid: (0.055, 0.20)
            }
            let side = Int((edge * padding).rounded())
            let bottom = Int((edge * footerRatio).rounded())
            #expect(rendered.width == w + side * 2)
            #expect(rendered.height == h + side + bottom)

            // Verify glowing 90s quartz date stamp rendered inside bottom-right of the photo across every aspect ratio.
            let stampW = min(w, Int((edge * 0.28).rounded()))
            let stampH = min(h, Int((edge * 0.12).rounded()))
            let corner = CGRect(x: side + w - stampW, y: bottom, width: stampW, height: stampH)
            let cornerBytes = pixels(CIImage(cgImage: rendered).cropped(to: corner))
            let hasGlowingAmber = stride(from: 0, to: cornerBytes.count, by: 4).contains {
                cornerBytes[$0] > 180 && cornerBytes[$0] > cornerBytes[$0 + 1] && cornerBytes[$0 + 1] > cornerBytes[$0 + 2]
            }
            #expect(hasGlowingAmber, "Date stamp missing for \(style) at \(w)x\(h)")

            // Verify footer has crisp ink pixels (CJK caption + EXIF telemetry + recipe badge).
            if bottom > 0 {
                let footerRect = CGRect(x: side, y: 0, width: w, height: max(1, bottom - 2))
                let footerBytes = pixels(CIImage(cgImage: rendered).cropped(to: footerRect))
                let inkCount = stride(from: 0, to: footerBytes.count, by: 4).filter { footerBytes[$0] < 160 }.count
                #expect(inkCount > 40, "Footer typography missing for \(style) at \(w)x\(h)")
            }

            // On narrow Leica Plate, verify there is a clean background gutter column between
            // the left model+pill lockup and right EXIF telemetry row (no text collision!).
            if style == .leicaPlate {
                let rowY = Int((CGFloat(bottom) * 0.45).rounded())
                let rowH = max(4, Int((CGFloat(bottom) * 0.40).rounded()))
                let rowRect = CGRect(x: side, y: rowY, width: w, height: min(rowH, bottom - rowY - 2))
                let rowBytes = pixels(CIImage(cgImage: rendered).cropped(to: rowRect))
                let rowWidth = Int(rowRect.width)
                let rowHeight = Int(rowRect.height)
                var hasCleanMiddleColumn = false
                for x in (rowWidth * 35 / 100)...(rowWidth * 55 / 100) {
                    var columnClean = true
                    for y in 0..<rowHeight {
                        let idx = (y * rowWidth + x) * 4
                        if rowBytes[idx] < 220 {
                            columnClean = false
                            break
                        }
                    }
                    if columnClean {
                        hasCleanMiddleColumn = true
                        break
                    }
                }
                #expect(hasCleanMiddleColumn, "Leica plate left lockup collided with telemetry at \(w)x\(h)")
            }
        }
    }
}
