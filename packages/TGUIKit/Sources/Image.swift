import Foundation
import ImageIO
import Accelerate
import AppKit


public func addAvatarBubblePath(context: CGContext, rect: CGRect) {
    if let path = try? convertSvgPath("M60,30.274903 C60,46.843446 46.568544,60.274904 30,60.274904 C13.431458,60.274904 0,46.843446 0,30.274903 C0,23.634797 2.158635,17.499547 5.810547,12.529785 L6.036133,12.226074 C6.921364,10.896042 7.367402,8.104698 5.548828,5.316895 C3.606939,2.340088 1.186019,0.979668 2.399414,0.470215 C3.148032,0.156204 7.572027,0.000065 10.764648,1.790527 C12.148517,2.56662 13.2296,3.342422 14.09224,4.039734 C14.42622,4.309704 14.892063,4.349773 15.265962,4.138523 C19.618079,1.679604 24.644722,0.274902 30,0.274902 C46.568544,0.274902 60,13.70636 60,30.274903 Z ") {
        let sx = rect.width / 60.0
        let sy = rect.height / 60.0
        var transform = CGAffineTransform(
            a: sx, b: 0.0,
            c: 0.0, d: -sy,
            tx: rect.minX,
            ty: rect.minY + rect.height
        )
        let transformedPath = path.copy(using: &transform)!
        context.addPath(transformedPath)
    }
}
    

public func downsampledImage(contentsOfFile path: String, maxPixelSize: CGFloat) -> NSImage? {
    return autoreleasepool {
        guard maxPixelSize >= 1, let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else {
            return nil
        }
        var thumbnailMaxPixelSize = maxPixelSize
        var pointSize: NSSize?
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
           let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
           max(width, height) <= Double(maxPixelSize) {
            guard let image = NSImage(contentsOfFile: path) else {
                return nil
            }
            thumbnailMaxPixelSize = CGFloat(max(width, height))
            pointSize = image.size
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxPixelSize,
            kCGImageSourceShouldCache: false
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return NSImage(contentsOfFile: path)
        }
        let image = decodedBitmapImage(thumbnail) ?? thumbnail
        return NSImage(cgImage: image, size: pointSize ?? NSMakeSize(CGFloat(image.width), CGFloat(image.height)))
    }
}

private func decodedBitmapImage(_ image: CGImage) -> CGImage? {
    let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    let makeContext: (CGColorSpace) -> CGContext? = { space in
        return CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: bitmapInfo)
    }
    let sourceSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
    guard let context = sourceSpace.flatMap(makeContext) ?? makeContext(CGColorSpace(name: CGColorSpace.sRGB)!) else {
        return nil
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return context.makeImage()
}

public func roundImage(_ data:Data, _ s:NSSize, cornerRadius:CGFloat = -1, reversed:Bool = false, scale:CGFloat = 1.0, bubble: Bool = false) -> CGImage? {
    return autoreleasepool {
        guard s.width > 0 && s.height > 0 && scale > 0 else {
            return nil
        }
        guard let img = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let size = NSMakeSize(s.width * scale, s.height * scale)
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height),
            kCGImageSourceShouldCache: false
        ]
        guard let c = CGImageSourceCreateThumbnailAtIndex(img, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        
        let context = DrawingContext(size: size, scale: 1)
        context.withContext { ctx in
            ctx.clear(size.bounds)
            if bubble {
                let rect = CGRect(origin: CGPoint(), size: size)
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.scaleBy(x: 1.0, y: -1.0)
                ctx.translateBy(x: -rect.midX, y: -rect.midY)
                addAvatarBubblePath(context: ctx, rect: rect)
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.scaleBy(x: 1.0, y: -1.0)
                ctx.translateBy(x: -rect.midX, y: -rect.midY)
                ctx.clip()
            } else {
                if cornerRadius == -1 {
                    var startAngle: Float = Float(2 * Double.pi)
                    var endAngle: Float = 0.0
                    let radius:Float = Float(size.width/2.0)
                    let center = NSMakePoint(size.width/2.0, size.height/2.0)
                    
                    startAngle = startAngle - Float(Double.pi / 2)
                    endAngle = endAngle - Float(Double.pi / 2)
                    ctx.addArc(center: center, radius: CGFloat(radius), startAngle: CGFloat(startAngle), endAngle: CGFloat(endAngle), clockwise: false)
                } else if cornerRadius > 0 {
                    var cornerRadius = cornerRadius * scale
                    let minx:CGFloat = 0, midx = size.width/2.0, maxx = size.width
                    let miny:CGFloat = 0, midy = size.height/2.0, maxy = size.height
                    
                    if size.width < 40, cornerRadius / 2 == size.width / 3 {
                        cornerRadius = size.width / 3
                    }
                    
                    ctx.move(to: NSMakePoint(minx, midy))
                    ctx.addArc(tangent1End: NSMakePoint(minx, miny), tangent2End: NSMakePoint(midx, miny), radius: cornerRadius)
                    ctx.addArc(tangent1End: NSMakePoint(maxx, miny), tangent2End: NSMakePoint(maxx, midy), radius: cornerRadius)
                    ctx.addArc(tangent1End: NSMakePoint(maxx, maxy), tangent2End: NSMakePoint(midx, maxy), radius: cornerRadius)
                    ctx.addArc(tangent1End: NSMakePoint(minx, maxy), tangent2End: NSMakePoint(minx, midy), radius: cornerRadius)
                }
                
                if cornerRadius > 0 || cornerRadius == -1 {
                    ctx.closePath()
                    ctx.clip()
                }
            }
            
            if reversed {
                ctx.translateBy(x: size.width/2.0, y: size.height/2.0)
                ctx.scaleBy(x: 1.0, y: -1.0)
                ctx.translateBy(x: -(size.width/2.0), y: -(size.height/2.0))
            }
            ctx.interpolationQuality = .low
            if s.width != s.height {
                let imageSize = NSSize(width: CGFloat(c.width), height: CGFloat(c.height))
                ctx.draw(c, in: size.bounds.focus(size.aspectFilled(imageSize.aspectFitted(size))))
            } else {
                ctx.draw(c, in: size.bounds)
            }
        }
        return context.generateImage()
    }
}




