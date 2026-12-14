#!/usr/bin/env swift
// macOS Vision OCR fidelity check for Codex-generated visual cards.
// Usage: swift ocr_check.swift <codex_manifest.json> <ocr_results.json>

import Foundation
import Vision
import ImageIO

struct ImageSpec: Codable {
    let id: String
    let file: String
    let type: String
    let theme: String
    let injection: String?
    let seconds: Double?
    let expected_strings: [String]
}

struct StringCheck: Codable {
    let expected: String
    let found_exact: Bool
    let found_folded: Bool
}

struct ImageOCRResult: Codable {
    let id: String
    let file: String
    let type: String
    let theme: String
    let seconds: Double?
    let width: Int
    let height: Int
    let total_expected: Int
    let found_exact: Int
    let found_folded: Int
    let fidelity_exact_pct: Double
    let fidelity_folded_pct: Double
    let missed_exact: [String]
    let missed_folded: [String]
    let checks: [StringCheck]
    let ocr_lines: [String]
}

struct OCRSummary: Codable {
    let total_images: Int
    let total_expected_strings: Int
    let total_found_exact: Int
    let total_found_folded: Int
    let overall_exact_pct: Double
    let overall_folded_pct: Double
    let images_passing_98_exact: Int
    let images_passing_98_folded: Int
    let results: [ImageOCRResult]
}

func normalizeSpaces(_ s: String) -> String {
    s.lowercased()
        .replacingOccurrences(of: "\u{2013}", with: "-")
        .replacingOccurrences(of: "\u{2014}", with: "-")
        .replacingOccurrences(of: "\u{2212}", with: "-")
        .replacingOccurrences(of: "\u{2192}", with: "->")
        .components(separatedBy: .whitespacesAndNewlines)
        .filter { !$0.isEmpty }
        .joined(separator: " ")
}

func foldDiacritics(_ s: String) -> String {
    normalizeSpaces(s).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
}

func recognizeImage(at url: URL) throws -> (lines: [String], width: Int, height: Int) {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        throw NSError(domain: "OCRCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to load image: \(url.path)"])
    }

    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    request.recognitionLanguages = ["pt-BR", "en-US"]

    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    try handler.perform([request])

    let observations = request.results ?? []
    let lines = observations.compactMap { $0.topCandidates(1).first?.string }
    return (lines, cgImage.width, cgImage.height)
}

func main() throws {
    let args = CommandLine.arguments
    guard args.count >= 3 else {
        fputs("Usage: swift ocr_check.swift <manifest.json> <output.json>\n", stderr)
        exit(2)
    }

    let manifestURL = URL(fileURLWithPath: args[1])
    let outURL = URL(fileURLWithPath: args[2])
    let baseDir = manifestURL.deletingLastPathComponent()

    let data = try Data(contentsOf: manifestURL)
    let items = try JSONDecoder().decode([ImageSpec].self, from: data)

    var results: [ImageOCRResult] = []
    var totalExpected = 0
    var totalExact = 0
    var totalFolded = 0
    var pass98Exact = 0
    var pass98Folded = 0

    for item in items {
        let imgURL = baseDir.appendingPathComponent(item.file)
        let (lines, w, h) = try recognizeImage(at: imgURL)
        let joinedNorm = normalizeSpaces(lines.joined(separator: " "))
        let joinedFold = foldDiacritics(lines.joined(separator: " "))
        // Also prepare compact versions (no spaces) for spaced numbers like "13,4 kg" vs "13,4kg"
        let joinedNormCompact = joinedNorm.replacingOccurrences(of: " ", with: "")
        let joinedFoldCompact = joinedFold.replacingOccurrences(of: " ", with: "")

        var checks: [StringCheck] = []
        var exactCount = 0
        var foldedCount = 0
        var missedExact: [String] = []
        var missedFolded: [String] = []

        for exp in item.expected_strings {
            let expNorm = normalizeSpaces(exp)
            let expFold = foldDiacritics(exp)
            let expNormCompact = expNorm.replacingOccurrences(of: " ", with: "")
            let expFoldCompact = expFold.replacingOccurrences(of: " ", with: "")

            let okExact = joinedNorm.contains(expNorm) || joinedNormCompact.contains(expNormCompact)
            let okFolded = joinedFold.contains(expFold) || joinedFoldCompact.contains(expFoldCompact)

            if okExact { exactCount += 1 } else { missedExact.append(exp) }
            if okFolded { foldedCount += 1 } else { missedFolded.append(exp) }
            checks.append(StringCheck(expected: exp, found_exact: okExact, found_folded: okFolded))
        }

        let n = item.expected_strings.count
        let pctExact = n > 0 ? (Double(exactCount) * 100.0 / Double(n)).rounded(toPlaces: 1) : 100.0
        let pctFolded = n > 0 ? (Double(foldedCount) * 100.0 / Double(n)).rounded(toPlaces: 1) : 100.0

        totalExpected += n
        totalExact += exactCount
        totalFolded += foldedCount
        if pctExact >= 98.0 { pass98Exact += 1 }
        if pctFolded >= 98.0 { pass98Folded += 1 }

        let res = ImageOCRResult(
            id: item.id,
            file: item.file,
            type: item.type,
            theme: item.theme,
            seconds: item.seconds,
            width: w,
            height: h,
            total_expected: n,
            found_exact: exactCount,
            found_folded: foldedCount,
            fidelity_exact_pct: pctExact,
            fidelity_folded_pct: pctFolded,
            missed_exact: missedExact,
            missed_folded: missedFolded,
            checks: checks,
            ocr_lines: lines
        )
        results.append(res)
        let missNote = missedExact.isEmpty ? "" : " | missed exact: \(missedExact.joined(separator: ", "))"
        print(String(format: "%-28s %4dx%-4d  exact: %2d/%-2d (%5.1f%%)  folded: %2d/%-2d (%5.1f%%)%@",
                     (item.id as NSString).utf8String!, w, h, exactCount, n, pctExact, foldedCount, n, pctFolded, missNote))
    }

    let overallExact = totalExpected > 0 ? (Double(totalExact) * 100.0 / Double(totalExpected)).rounded(toPlaces: 1) : 100.0
    let overallFolded = totalExpected > 0 ? (Double(totalFolded) * 100.0 / Double(totalExpected)).rounded(toPlaces: 1) : 100.0

    let summary = OCRSummary(
        total_images: results.count,
        total_expected_strings: totalExpected,
        total_found_exact: totalExact,
        total_found_folded: totalFolded,
        overall_exact_pct: overallExact,
        overall_folded_pct: overallFolded,
        images_passing_98_exact: pass98Exact,
        images_passing_98_folded: pass98Folded,
        results: results
    )

    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    try enc.encode(summary).write(to: outURL)

    print("\n=== OCR SUMMARY ===")
    print("Images: \(results.count) | Expected strings: \(totalExpected)")
    print("Exact match:  \(totalExact)/\(totalExpected) (\(overallExact)%) | >=98%: \(pass98Exact)/\(results.count)")
    print("Folded match: \(totalFolded)/\(totalExpected) (\(overallFolded)%) | >=98%: \(pass98Folded)/\(results.count)")
}

extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let m = pow(10.0, Double(places))
        return (self * m).rounded() / m
    }
}

try main()
