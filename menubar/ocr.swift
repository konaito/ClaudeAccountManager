// menubar/preview.sh が描いた PNG の文字を、macOS の Vision で読んで1行ずつ出す。
// 使い方: swiftc -O menubar/ocr.swift -o <出力> && <出力> <png>
import AppKit
import Vision

guard CommandLine.arguments.count == 2,
      let image = NSImage(contentsOfFile: CommandLine.arguments[1]),
      let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    FileHandle.standardError.write("使い方: ocr <png>\n".data(using: .utf8)!)
    exit(2)
}
let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.recognitionLanguages = ["ja-JP", "en-US"]
request.usesLanguageCorrection = false
try VNImageRequestHandler(cgImage: cgImage).perform([request])
for observation in request.results ?? [] {
    if let line = observation.topCandidates(1).first { print(line.string) }
}
