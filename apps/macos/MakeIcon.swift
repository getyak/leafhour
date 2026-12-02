import Foundation

let input = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let sizes = [(16, "icp4"), (32, "icp5"), (64, "icp6"), (128, "ic07"), (256, "ic08"), (512, "ic09"), (1024, "ic10")]

func appendLength(_ length: Int, to data: inout Data) {
    var size = UInt32(length).bigEndian
    withUnsafeBytes(of: &size) { data.append(contentsOf: $0) }
}

// The ICNS container wraps each PNG with a four-byte type and length.
var chunks = Data()
for (size, type) in sizes {
    let png = try Data(contentsOf: input.appendingPathComponent("\(size).png"))
    chunks.append(contentsOf: type.utf8)
    appendLength(png.count + 8, to: &chunks)
    chunks.append(png)
}
var icon = Data("icns".utf8)
appendLength(chunks.count + 8, to: &icon)
icon.append(chunks)
try icon.write(to: output, options: .atomic)
