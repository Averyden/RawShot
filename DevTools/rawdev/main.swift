import CoreGraphics
import CoreImage
import Foundation
import ImageIO

// Offline harness for RawDeveloper: develops a DNG file to JPEG + preview
// on macOS so the pipeline can be tuned without a device.
// Usage: rawdev <input.dng> <out.jpg> <out_preview.jpg>

let args = CommandLine.arguments
guard args.count == 4 else {
    print("usage: rawdev <input.dng> <out.jpg> <out_preview.jpg>")
    exit(2)
}

let dngURL = URL(fileURLWithPath: args[1])
let outURL = URL(fileURLWithPath: args[2])
let previewURL = URL(fileURLWithPath: args[3])

guard let dngData = try? Data(contentsOf: dngURL) else {
    print("cannot read \(args[1])")
    exit(1)
}

let developer = RawDeveloper()

do {
    let photo = try developer.develop(dngData: dngData)

    try photo.jpegData.write(to: outURL)
    print("wrote \(outURL.path) (\(photo.jpegData.count) bytes)")

    // Preview through ImageIO for a standalone PNG.
    let dest = CGImageDestinationCreateWithURL(previewURL as CFURL, "public.png" as CFString, 1, nil)
    guard let dest else { exit(1) }
    CGImageDestinationAddImage(dest, photo.previewImage, nil)
    CGImageDestinationFinalize(dest)
    print("wrote \(previewURL.path)")
    print("dng bytes: \(photo.dngData.count)")
} catch {
    print("develop failed: \(error)")
    exit(1)
}
