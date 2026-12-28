// HarnessImage.swift — the pixel side of the regression harness.
//
// Not part of any Xcode target: harness-run.sh and harness-diff compile it
// on demand (swiftc, cached by content hash) into `harness-image`.
//
//   harness-image anim <shot.png> <frame.png>... -o <mask.png>
//       Animation mask: a pixel is "animating" when any extra frame differs
//       from the capture-time screenshot. Written as an opaque PNG, white
//       where animating, black elsewhere, grown by 2 px so antialiased
//       edges of a moving thing count too. Prints the animating fraction.
//
//   harness-image diff <a.png> <b.png> [--mask <mask.png>]... [-o <out.png>]
//       Pixels that differ between a and b, ignoring any pixel white in a
//       mask (pass both sides' .anim.png). Prints
//       "size=WxH changed=N fraction=F" (or "size-mismatch ..."); with -o,
//       writes b dimmed, changed pixels in red. Exit 0 always unless the
//       files can't be read (exit 2).

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct Bitmap {
    let width: Int
    let height: Int
    var pixels: [UInt8] // RGBA, premultiplied, 8 bits per channel

    init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    init?(path: String) {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let source = CGImageSourceCreateWithURL(url, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        width = image.width
        height = image.height
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let ok: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        if !ok { return nil }
    }

    func write(to path: String) -> Bool {
        var copy = pixels
        let space = CGColorSpaceCreateDeviceRGB()
        let image: CGImage? = copy.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            return context.makeImage()
        }
        guard let image,
              let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL,
                                                                UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }

    /// Largest per-channel difference at pixel `i` (index of the pixel, not
    /// the byte).
    func distance(to other: Bitmap, at i: Int) -> Int {
        let o = i * 4
        return max(abs(Int(pixels[o]) - Int(other.pixels[o])),
                   abs(Int(pixels[o + 1]) - Int(other.pixels[o + 1])),
                   abs(Int(pixels[o + 2]) - Int(other.pixels[o + 2])))
    }
}

/// Differences at or below this (out of 255, per channel) are noise:
/// dithering, compression.
let threshold = 12

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

func grow(_ mask: [Bool], width: Int, height: Int, by radius: Int) -> [Bool] {
    var out = mask
    for y in 0 ..< height {
        for x in 0 ..< width where mask[y * width + x] {
            for dy in -radius ... radius {
                let yy = y + dy
                guard yy >= 0, yy < height else { continue }
                for dx in -radius ... radius {
                    let xx = x + dx
                    guard xx >= 0, xx < width else { continue }
                    out[yy * width + xx] = true
                }
            }
        }
    }
    return out
}

func anim(_ arguments: [String]) {
    var inputs: [String] = []
    var output: String?
    var index = 0
    while index < arguments.count {
        if arguments[index] == "-o", index + 1 < arguments.count {
            output = arguments[index + 1]
            index += 2
        } else {
            inputs.append(arguments[index])
            index += 1
        }
    }
    guard let output, inputs.count >= 1 else { fail("usage: harness-image anim <shot.png> <frame.png>... -o <mask.png>") }
    guard let base = Bitmap(path: inputs[0]) else { fail("cannot read \(inputs[0])") }
    var mask = [Bool](repeating: false, count: base.width * base.height)
    for path in inputs.dropFirst() {
        guard let frame = Bitmap(path: path) else { fail("cannot read \(path)") }
        guard frame.width == base.width, frame.height == base.height else { continue }
        for i in 0 ..< mask.count where !mask[i] && base.distance(to: frame, at: i) > threshold {
            mask[i] = true
        }
    }
    mask = grow(mask, width: base.width, height: base.height, by: 2)
    var pixels = [UInt8](repeating: 0, count: mask.count * 4)
    var count = 0
    for i in 0 ..< mask.count {
        let v: UInt8 = mask[i] ? 255 : 0
        if mask[i] { count += 1 }
        pixels[i * 4] = v; pixels[i * 4 + 1] = v; pixels[i * 4 + 2] = v; pixels[i * 4 + 3] = 255
    }
    guard Bitmap(width: base.width, height: base.height, pixels: pixels).write(to: output) else {
        fail("cannot write \(output)")
    }
    print(String(format: "animating=%.4f", Double(count) / Double(max(1, mask.count))))
}

func diff(_ arguments: [String]) {
    var inputs: [String] = []
    var masks: [String] = []
    var output: String?
    var index = 0
    while index < arguments.count {
        switch arguments[index] {
        case "-o" where index + 1 < arguments.count:
            output = arguments[index + 1]; index += 2
        case "--mask" where index + 1 < arguments.count:
            masks.append(arguments[index + 1]); index += 2
        default:
            inputs.append(arguments[index]); index += 1
        }
    }
    guard inputs.count == 2 else { fail("usage: harness-image diff <a.png> <b.png> [--mask m.png]... [-o out.png]") }
    guard let a = Bitmap(path: inputs[0]) else { fail("cannot read \(inputs[0])") }
    guard let b = Bitmap(path: inputs[1]) else { fail("cannot read \(inputs[1])") }
    guard a.width == b.width, a.height == b.height else {
        print("size-mismatch a=\(a.width)x\(a.height) b=\(b.width)x\(b.height)")
        return
    }
    var ignore = [Bool](repeating: false, count: a.width * a.height)
    for path in masks {
        guard let mask = Bitmap(path: path), mask.width == a.width, mask.height == a.height else { continue }
        for i in 0 ..< ignore.count where mask.pixels[i * 4] > 127 { ignore[i] = true }
    }
    var changed = 0
    var out = output == nil ? [] : b.pixels
    for i in 0 ..< ignore.count {
        let isChanged = !ignore[i] && a.distance(to: b, at: i) > threshold
        if isChanged { changed += 1 }
        guard output != nil else { continue }
        let o = i * 4
        if isChanged {
            out[o] = 255; out[o + 1] = 0; out[o + 2] = 0; out[o + 3] = 255
        } else {
            out[o] = out[o] / 4; out[o + 1] = out[o + 1] / 4; out[o + 2] = out[o + 2] / 4
        }
    }
    if let output {
        guard Bitmap(width: b.width, height: b.height, pixels: out).write(to: output) else {
            fail("cannot write \(output)")
        }
    }
    print(String(format: "size=%dx%d changed=%d fraction=%.4f", a.width, a.height, changed,
                 Double(changed) / Double(max(1, ignore.count))))
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "anim": anim(Array(arguments.dropFirst()))
case "diff": diff(Array(arguments.dropFirst()))
default: fail("usage: harness-image anim|diff …")
}
