// ocr: print the text that Vision finds in each image, so CI logs show what a
// headless VM's screen said. Usage: ocr IMAGE...
import Foundation
import Vision

for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.usesLanguageCorrection = false
    let h = VNImageRequestHandler(url: url)
    do { try h.perform([req]) } catch { print("== \(url.lastPathComponent): \(error)"); continue }
    let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    print("== \(url.lastPathComponent): \(lines.count) lines")
    for l in lines { print("   " + l) }
}
