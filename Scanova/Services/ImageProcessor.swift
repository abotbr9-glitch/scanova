import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

enum ImageProcessor {
    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    static func apply(_ filter: ImageFilter, to image: UIImage,
                      brightness: Double = 0, contrast: Double = 0) -> UIImage {
        guard let ci = CIImage(image: image) else { return image }
        var out: CIImage = ci
        switch filter {
        case .original:
            break
        case .autoEnhance:
            let f = CIFilter.colorControls()
            f.inputImage = ci; f.saturation = 1.15; f.contrast = 1.12; f.brightness = 0.03
            out = f.outputImage ?? ci
            let sharp = CIFilter.sharpenLuminance()
            sharp.inputImage = out; sharp.sharpness = 0.6
            out = sharp.outputImage ?? out
        case .document:
            // Shadow removal approximation: strong contrast + slight desaturation + highlight lift.
            let f = CIFilter.colorControls()
            f.inputImage = ci; f.saturation = 0.35; f.contrast = 1.35; f.brightness = 0.06
            out = f.outputImage ?? ci
            let gamma = CIFilter.gammaAdjust()
            gamma.inputImage = out; gamma.power = 0.85
            out = gamma.outputImage ?? out
        case .blackWhite:
            let f = CIFilter.colorControls()
            f.inputImage = ci; f.saturation = 0; f.contrast = 1.9; f.brightness = 0.05
            out = f.outputImage ?? ci
            let mono = CIFilter.colorMonochrome()
            mono.inputImage = out; mono.color = CIColor.white; mono.intensity = 0.0
            out = mono.outputImage ?? out
        case .grayscale:
            let f = CIFilter.colorControls()
            f.inputImage = ci; f.saturation = 0; f.contrast = 1.1
            out = f.outputImage ?? ci
        case .colorEnhance:
            let f = CIFilter.vibrance()
            f.inputImage = ci; f.amount = 0.6
            out = f.outputImage ?? ci
        case .highContrast:
            let f = CIFilter.colorControls()
            f.inputImage = ci; f.contrast = 1.6; f.saturation = 1.1
            out = f.outputImage ?? ci
        case .photo:
            let f = CIFilter.photoEffectChrome()
            f.inputImage = ci
            out = f.outputImage ?? ci
        }
        if brightness != 0 || contrast != 0 {
            let f = CIFilter.colorControls()
            f.inputImage = out
            f.brightness = Float(brightness)
            f.contrast = Float(1 + contrast)
            out = f.outputImage ?? out
        }
        guard let cg = context.createCGImage(out, from: out.extent) else { return image }
        return UIImage(cgImage: cg, scale: image.scale, orientation: image.imageOrientation)
    }

    static func rotated(_ image: UIImage, quarterTurns: Int) -> UIImage {
        var result = image
        for _ in 0..<((quarterTurns % 4 + 4) % 4) {
            let size = CGSize(width: result.size.height, height: result.size.width)
            let renderer = UIGraphicsImageRenderer(size: size)
            result = renderer.image { ctx in
                ctx.cgContext.translateBy(x: size.width / 2, y: size.height / 2)
                ctx.cgContext.rotate(by: .pi / 2)
                result.draw(in: CGRect(x: -result.size.width / 2, y: -result.size.height / 2,
                                       width: result.size.width, height: result.size.height))
            }
        }
        return result
    }

    /// Center crop to aspect ratio (w/h). Used for ID/business-card modes after capture.
    static func cropped(_ image: UIImage, aspect: CGFloat) -> UIImage {
        let w = image.size.width, h = image.size.height
        let current = w / h
        var rect = CGRect(x: 0, y: 0, width: w, height: h)
        if current > aspect {
            let nw = h * aspect; rect = CGRect(x: (w - nw) / 2, y: 0, width: nw, height: h)
        } else {
            let nh = w / aspect; rect = CGRect(x: 0, y: (h - nh) / 2, width: w, height: nh)
        }
        guard let cg = image.cgImage?.cropping(to: CGRect(
            x: rect.origin.x * image.scale, y: rect.origin.y * image.scale,
            width: rect.width * image.scale, height: rect.height * image.scale)) else { return image }
        return UIImage(cgImage: cg, scale: image.scale, orientation: image.imageOrientation)
    }

    /// Perspective correction with four normalized corner points (0...1, origin top-left).
    static func perspectiveCorrected(_ image: UIImage, topLeft: CGPoint, topRight: CGPoint,
                                     bottomRight: CGPoint, bottomLeft: CGPoint) -> UIImage {
        guard let ci = CIImage(image: image) else { return image }
        let w = ci.extent.width, h = ci.extent.height
        func p(_ pt: CGPoint) -> CGPoint { CGPoint(x: pt.x * w, y: (1 - pt.y) * h) }
        let f = CIFilter.perspectiveCorrection()
        f.inputImage = ci
        f.topLeft = p(topLeft); f.topRight = p(topRight)
        f.bottomRight = p(bottomRight); f.bottomLeft = p(bottomLeft)
        guard let out = f.outputImage,
              let cg = context.createCGImage(out, from: out.extent) else { return image }
        return UIImage(cgImage: cg)
    }

    static func resized(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let maxSide = max(image.size.width, image.size.height)
        guard maxSide > maxDimension else { return image }
        let scale = maxDimension / maxSide
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static func jpegData(_ image: UIImage, quality: CGFloat = 0.85) -> Data? {
        image.jpegData(compressionQuality: quality)
    }
}
