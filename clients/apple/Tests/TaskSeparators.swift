#if FOCUS_SMOKE_TEST
    import SwiftUI

    // Empty labels isolate the row decoration: a pair followed by a single row
    // should paint exactly one horizontal run, including on a Retina display.
    @MainActor
    func checkTaskSeparators() {
        for scale in 1...3 {
            for scheme in [ColorScheme.light, .dark] {
                for direction in [LayoutDirection.leftToRight, .rightToLeft] {
                    let rows = VStack(spacing: Design.rowGap) {
                        Color.clear.frame(width: 180, height: 52)
                            .modifier(GroupedRowSurface(first: true, last: false, titleInset: TaskRow.titleInset))
                        Color.clear.frame(width: 180, height: 64)
                            .modifier(GroupedRowSurface(first: false, last: true))
                        Color.clear.frame(width: 180, height: 52)
                            .modifier(GroupedRowSurface(first: true, last: true))
                    }
                    .padding(.bottom, Design.rowGap)
                    .background(Design.canvas(scheme))
                    .environment(\.colorScheme, scheme)
                    .environment(\.layoutDirection, direction)
                    .environment(\.displayScale, CGFloat(scale))
                    let renderer = ImageRenderer(content: rows)
                    renderer.scale = CGFloat(scale)
                    guard let image = renderer.cgImage else { preconditionFailure("Missing task row render") }
                    let width = image.width, height = image.height
                    precondition(width == 180 * scale && height == 174 * scale)
                    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                    let left = (direction == .leftToRight ? 53 : 16) * scale
                    let right = width - (direction == .leftToRight ? 16 : 53) * scale
                    let canvas = scheme == .light ? 255 : 0
                    withExtendedLifetime(context) {
                        let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
                        var lines = [Int]()
                        for y in 0..<height {
                            let run = (0..<width).filter { x in
                                abs(Int(pixels[4 * (y * width + x)]) - canvas) > 2
                            }
                            if !run.isEmpty {
                                precondition(run == Array(left..<right), "Task separator insets changed")
                                lines.append(y)
                            }
                        }
                        precondition(lines.count == 1 && (52 * scale..<54 * scale).contains(lines[0]),
                                     "Expected a single physical pixel in the first task gap")
                    }
                }
            }
        }
    }
#endif
