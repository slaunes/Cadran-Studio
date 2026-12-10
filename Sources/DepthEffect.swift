import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

enum DepthEffect {
    enum Failure: LocalizedError {
        case invalidPhoto, noSubject, invalidPNG, missingTransparency, mismatchedFrame

        var errorDescription: String? {
            switch self {
            case .invalidPhoto:
                "La photo de fond est illisible."
            case .noSubject:
                "Le détourage automatique n’a pas trouvé de sujet utilisable. Vous pouvez importer un PNG détouré."
            case .invalidPNG:
                "Choisissez un fichier PNG valide de moins de 80 Mo."
            case .missingTransparency:
                "Le PNG doit contenir un sujet visible entouré de zones transparentes."
            case .mismatchedFrame:
                "Conservez le cadre et les proportions de la photo de fond dans votre PNG détouré."
            }
        }
    }

    static func segment(_ data: Data) throws -> Data {
        guard let photo = Renderer.photoImage(data) else { throw Failure.invalidPhoto }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: photo, orientation: .up)
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else { throw Failure.noSubject }

        let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler,
                                                     croppedToInstancesExtent: false)
        let masked = CIImage(cvPixelBuffer: buffer)
        let bounds = CGRect(x: 0, y: 0, width: photo.width, height: photo.height)
        guard masked.extent == bounds,
              let subject = CIContext().createCGImage(masked, from: bounds, format: .RGBA8,
                                                      colorSpace: CGColorSpace(name: CGColorSpace.sRGB)),
              hasCutout(subject) else { throw Failure.noSubject }
        return Renderer.png(subject)
    }

    static func isValidSubject(_ data: Data, matching background: Data? = nil) -> Bool {
        (try? subjectImage(data, matching: background)) != nil
    }

    static func normalizedSubject(_ data: Data, matching background: Data? = nil) throws -> Data {
        let subject = try subjectImage(data, matching: background)
        guard let background, let photo = Renderer.photoImage(background),
              subject.width != photo.width || subject.height != photo.height else {
            return Renderer.png(subject)
        }
        let aligned = Renderer.image(photo.width, photo.height) { context in
            context.interpolationQuality = .high
            Renderer.draw(subject, at: CGRect(x: 0, y: 0, width: photo.width, height: photo.height), in: context)
        }
        guard hasCutout(aligned) else { throw Failure.missingTransparency }
        return Renderer.png(aligned)
    }

    private static func subjectImage(_ data: Data, matching background: Data?) throws -> CGImage {
        guard data.count < 80_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source).map({ $0 as String }) == UTType.png.identifier,
              let subject = Renderer.photoImage(data) else { throw Failure.invalidPNG }
        guard hasCutout(subject) else { throw Failure.missingTransparency }
        if let background {
            guard let photo = Renderer.photoImage(background) else { throw Failure.invalidPhoto }
            // ImageIO rounds thumbnail dimensions independently.
            let difference = abs(subject.width * photo.height - subject.height * photo.width)
            let tolerance = max(subject.width, subject.height) + max(photo.width, photo.height)
            guard difference <= tolerance else { throw Failure.mismatchedFrame }
        }
        return subject
    }

    private static func hasCutout(_ image: CGImage) -> Bool {
        let width = image.width, height = image.height
        let rgba = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: rgba),
              let buffer = context.data else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var visible = false, transparent = false
        for y in 0..<height {
            let row = buffer.advanced(by: y * context.bytesPerRow).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                let alpha = row[4 * x + 3]
                visible = visible || alpha > 4
                transparent = transparent || alpha <= 4
                if visible && transparent { return true }
            }
        }
        return false
    }
}

extension Renderer {
    static func depthSprite(_ face: Face) -> Sprite? {
        guard let data = face.depthForeground, let subject = photoImage(data) else { return nil }
        let overlay = image(Int(screen.width), Int(screen.height)) { context in
            if face.hasDepthRelief, let shadow = depthShadow(subject, on: face) {
                draw(shadow, at: screen, in: context)
            }
            drawBackgroundPhoto(subject, on: face, in: context)
            if face.photo != nil && face.darkness > 0 {
                context.setBlendMode(.sourceAtop)
                context.setFillColor(gray: 0, alpha: face.darkness)
                context.fill(screen)
            }
        }
        return Sprite(field: .image, x: 0, y: 0, images: [overlay])
    }

    private static func depthShadow(_ subject: CGImage, on face: Face) -> CGImage? {
        let silhouette = image(Int(screen.width), Int(screen.height)) { context in
            context.saveGState()
            context.translateBy(x: 4, y: 6)
            drawBackgroundPhoto(subject, on: face, in: context)
            context.restoreGState()
            context.setBlendMode(.sourceIn)
            context.setFillColor(gray: 0, alpha: 0.30)
            context.fill(screen)
        }
        return gaussianBlur(silhouette, radius: 4.8)
    }
}

extension Studio {
    func generateDepthForeground() {
        guard !generatingDepth, let photo = face.photo else { return }
        let projectID = face.id
        let existingSubject = face.depthForeground
        generatingDepth = true
        message("Détourage de la photo…")
        let task = Task.detached(priority: .userInitiated) { try DepthEffect.segment(photo) }
        Task { [weak self] in
            let result = await task.result
            guard let self else { return }
            self.generatingDepth = false
            guard self.face.id == projectID, self.face.photo == photo,
                  self.face.depthForeground == existingSubject else { return }
            switch result {
            case .success(let subject):
                self.change { $0.depthForeground = subject }
                self.ambient = false
                self.message("Sujet placé au premier plan")
            case .failure(let failure):
                self.error = (failure as? DepthEffect.Failure)?.localizedDescription
                    ?? "Le détourage automatique est indisponible sur ce Mac. Vous pouvez importer un PNG détouré."
            }
        }
    }

    func importDepthForeground() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png]
        panel.title = "Importer un sujet détouré"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let subject = try DepthEffect.normalizedSubject(data, matching: face.photo)
            change { $0.depthForeground = subject }
            ambient = false
            message("Sujet placé au premier plan")
        } catch { self.error = error.localizedDescription }
    }

    func removeDepthForeground() {
        change { $0.depthForeground = nil }
    }
}
