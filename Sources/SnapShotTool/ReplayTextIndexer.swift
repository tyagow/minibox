@preconcurrency import AVFoundation
import AppKit
import Carbon.HIToolbox
import CoreGraphics
import ImageIO
import os
import UniformTypeIdentifiers
import Vision

// MARK: - Window context

/// What was in front on one screen at one instant: the app and its window title.
struct ReplayWindowContext: Sendable, Equatable {
    var bundleID: String
    var appName: String
    var windowTitle: String
    /// A password manager or another excluded app: nothing from this instant is indexed.
    var isPrivate = false
    /// A password field had the keyboard (secure input): nothing from this instant is indexed.
    var isSecureInput = false

    /// Moments split when this changes.
    var key: String { bundleID + "\u{1F}" + windowTitle }
}

/// Every context sample of the retention window, per screen. Memory only; thread-safe.
final class ReplayContextTimeline: Sendable {
    private struct State {
        var samples: [String: [(time: Date, context: ReplayWindowContext)]] = [:]
        var markers: [ReplaySearchMarker] = []
        var lastMarker: [String: String] = [:]
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func record(_ context: ReplayWindowContext, display: String, at time: Date) {
        state.withLock { state in
            if let last = state.samples[display]?.last, last.context == context { return }
            state.samples[display, default: []].append((time, context))
        }
    }

    /// A MiniBox window seen on a screen. Stored once per appearance.
    func mark(_ label: String, display: String, at time: Date) {
        state.withLock { state in
            guard state.lastMarker[display] != label else { return }
            state.lastMarker[display] = label
            state.markers.append(.init(time: time, displayID: display, label: label))
        }
    }

    func clearMarker(display: String) { state.withLock { $0.lastMarker[display] = nil } }

    /// The context that held at `time`: the newest sample at or before it. The sampler records changes only,
    /// so an old sample still holds. A frame from before the first sample takes a sample up to 3 s later.
    func context(display: String, at time: Date) -> ReplayWindowContext? {
        state.withLock { state in
            guard let list = state.samples[display], !list.isEmpty else { return nil }
            var low = 0, high = list.count
            while low < high {
                let mid = (low + high) / 2
                if list[mid].time <= time { low = mid + 1 } else { high = mid }
            }
            if low > 0 { return list[low - 1].context }
            return list[0].time.timeIntervalSince(time) <= 3 ? list[0].context : nil
        }
    }

    func markers(from start: Date, to end: Date) -> [ReplaySearchMarker] {
        state.withLock { $0.markers.filter { $0.time >= start && $0.time < end } }
    }

    func trim(before cutoff: Date) {
        state.withLock { state in
            for (display, list) in state.samples {
                // Keep the sample that still covers the cutoff instant.
                if let index = list.lastIndex(where: { $0.time <= cutoff }), index > 0 {
                    state.samples[display] = Array(list[index...])
                }
            }
            state.markers.removeAll { $0.time < cutoff }
        }
    }

    func clear() { state.withLock { $0 = State() } }
}

/// Reads which window is in front on each screen, every 2 s while Replay records. Window titles come from
/// the window server (Screen Recording permission, which Replay already has). Excluded apps leave only a private mark.
enum ReplayContextSampler {
    struct Screen: Sendable {
        let id: String
        let bounds: CGRect
    }

    static func sample(screens: [Screen], blocked: Set<String>, now: Date, into timeline: ReplayContextTimeline) {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let secure = IsSecureEventInputEnabled()
        var found: [String: ReplayWindowContext] = [:]
        var ownLabel: [String: String] = [:]
        for window in list {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let boundsInfo = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo), bounds.width >= 80, bounds.height >= 60,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t else { continue }
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            guard let screen = screens.first(where: { $0.bounds.contains(center) }), found[screen.id] == nil else { continue }
            let title = window[kCGWindowName as String] as? String ?? ""
            if pid == ownPID {
                if ownLabel[screen.id] == nil, !title.isEmpty { ownLabel[screen.id] = title }
                continue
            }
            let app = NSRunningApplication(processIdentifier: pid)
            let bundle = app?.bundleIdentifier ?? ""
            let name = app?.localizedName ?? window[kCGWindowOwnerName as String] as? String ?? ""
            if ReplayPrivacyGuard.isPrivate(bundle, blocked: blocked) {
                found[screen.id] = ReplayWindowContext(bundleID: "", appName: "", windowTitle: "", isPrivate: true)
            } else if ReplayPrivacyGuard.canRecord(bundle, pid: pid, blocked: blocked) {
                found[screen.id] = ReplayWindowContext(bundleID: bundle, appName: name, windowTitle: title, isSecureInput: secure)
            }
        }
        for screen in screens {
            if let context = found[screen.id] { timeline.record(context, display: screen.id, at: now) }
            if let label = ownLabel[screen.id] { timeline.mark(label, display: screen.id, at: now) } else { timeline.clearMarker(display: screen.id) }
        }
    }
}

// MARK: - Pixels

/// A small copy of a frame: enough to see what changed, and the color of a line of text.
struct ReplayFramePixels: Sendable {
    static let width = 720
    let width: Int
    let height: Int
    let rgba: [UInt8]
    let luma: [UInt8]

    init?(_ image: CGImage) {
        let width = Self.width
        let height = max(1, Int((Double(image.height) * Double(width) / Double(max(1, image.width))).rounded()))
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var luma = [UInt8](repeating: 0, count: width * height)
        for index in 0..<(width * height) {
            let r = Int(rgba[index * 4]), g = Int(rgba[index * 4 + 1]), b = Int(rgba[index * 4 + 2])
            luma[index] = UInt8((r * 54 + g * 183 + b * 19) >> 8)
        }
        self.width = width
        self.height = height
        self.rgba = rgba
        self.luma = luma
    }

    static let tile = 12

    /// Horizontal bands of the frame that changed since `previous`, from 0 to 1, top-left origin.
    /// Screen text runs in lines, so a band covers the full width: a changed word is read with its whole line.
    func changedBands(since previous: ReplayFramePixels) -> [ClosedRange<Double>] {
        guard previous.width == width, previous.height == height else { return [0...1] }
        let tile = Self.tile
        let rows = (height + tile - 1) / tile, columns = (width + tile - 1) / tile
        var changedRows = [Bool](repeating: false, count: rows)
        var changedTiles = 0
        var strongest = 0.0
        for row in 0..<rows {
            for column in 0..<columns {
                var sum = 0, count = 0
                var y = row * tile
                while y < min(height, (row + 1) * tile) {
                    var x = column * tile
                    let base = y * width
                    while x < min(width, (column + 1) * tile) {
                        sum += abs(Int(luma[base + x]) - Int(previous.luma[base + x]))
                        count += 1
                        x += 2
                    }
                    y += 2
                }
                let mean = Double(sum) / Double(max(1, count))
                if mean > 4 {
                    changedRows[row] = true
                    changedTiles += 1
                    strongest = max(strongest, mean)
                }
            }
        }
        // One faint tile is a blinking caret, not new text.
        if changedTiles == 1, strongest < 10 { return [] }
        var bands: [ClosedRange<Int>] = []
        for row in 0..<rows where changedRows[row] {
            let low = max(0, row - 1), high = min(rows - 1, row + 1)
            if let last = bands.last, low <= last.upperBound + 1 {
                bands[bands.count - 1] = last.lowerBound...max(last.upperBound, high)
            } else {
                bands.append(low...high)
            }
        }
        return bands.map { band in
            Double(band.lowerBound * tile) / Double(height)...min(1, Double((band.upperBound + 1) * tile) / Double(height))
        }
    }

    /// The color of a line: its letters first, then its background (a red banner with white text is red too).
    func tint(of box: CGRect) -> ReplaySearchTint {
        let x0 = max(0, Int(box.minX * Double(width))), x1 = min(width, Int(ceil(box.maxX * Double(width))))
        let y0 = max(0, Int(box.minY * Double(height))), y1 = min(height, Int(ceil(box.maxY * Double(height))))
        guard x1 > x0, y1 > y0 else { return .none }
        var lumas: [UInt8] = []
        lumas.reserveCapacity((x1 - x0) * (y1 - y0))
        for y in y0..<y1 { for x in x0..<x1 { lumas.append(luma[y * width + x]) } }
        let sorted = lumas.sorted()
        let background = Int(sorted[sorted.count / 2])
        var ink = (r: 0, g: 0, b: 0, n: 0), paper = (r: 0, g: 0, b: 0, n: 0)
        for y in y0..<y1 {
            for x in x0..<x1 {
                let index = (y * width + x) * 4
                let r = Int(rgba[index]), g = Int(rgba[index + 1]), b = Int(rgba[index + 2])
                if abs(Int(luma[y * width + x]) - background) > 45 {
                    ink.r += r; ink.g += g; ink.b += b; ink.n += 1
                } else {
                    paper.r += r; paper.g += g; paper.b += b; paper.n += 1
                }
            }
        }
        func classify(_ color: (r: Int, g: Int, b: Int, n: Int)) -> ReplaySearchTint {
            guard color.n > 0 else { return .none }
            let r = Double(color.r) / Double(color.n) / 255, g = Double(color.g) / Double(color.n) / 255, b = Double(color.b) / Double(color.n) / 255
            let high = max(r, g, b), low = min(r, g, b), chroma = high - low
            guard chroma > 0.2, high > 0.3 else { return .none }
            var hue: Double
            if high == r { hue = 60 * ((g - b) / chroma).truncatingRemainder(dividingBy: 6) }
            else if high == g { hue = 60 * ((b - r) / chroma + 2) }
            else { hue = 60 * ((r - g) / chroma + 4) }
            if hue < 0 { hue += 360 }
            switch hue {
            case ..<18, 335...: return .red
            case 18..<68: return .yellow
            case 75..<170: return .green
            case 185..<265: return .blue
            default: return .none
            }
        }
        let letters = classify(ink)
        return letters != .none ? letters : classify(paper)
    }
}

// MARK: - Text recognition

struct ReplayRecognizedLine: Sendable, Equatable {
    let text: String
    /// 0 to 1, top-left origin.
    let box: CGRect
    let confidence: Float
}

protocol ReplayTextRecognizing: Sendable {
    /// Reads the text inside each band of the frame (or the whole frame for 0...1).
    func recognize(_ image: CGImage, bands: [ClosedRange<Double>]) -> [ReplayRecognizedLine]
}

/// Apple Vision, accurate mode, Portuguese and English. Runs on this Mac only.
struct ReplayVisionTextRecognizer: ReplayTextRecognizing {
    func recognize(_ image: CGImage, bands: [ClosedRange<Double>]) -> [ReplayRecognizedLine] {
        let requests = bands.map { band -> (VNRecognizeTextRequest, CGRect) in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["pt-BR", "en-US"]
            request.usesLanguageCorrection = true
            // Vision's origin is the bottom left.
            let region = CGRect(x: 0, y: 1 - band.upperBound, width: 1, height: band.upperBound - band.lowerBound)
            request.regionOfInterest = region
            return (request, region)
        }
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform(requests.map(\.0)) } catch { return [] }
        var lines: [ReplayRecognizedLine] = []
        for (request, region) in requests {
            for observation in request.results ?? [] {
                guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.3 else { continue }
                let box = observation.boundingBox
                let x = region.minX + box.minX * region.width
                let y = region.minY + box.minY * region.height
                let width = box.width * region.width, height = box.height * region.height
                lines.append(.init(text: candidate.string, box: CGRect(x: x, y: 1 - (y + height), width: width, height: height),
                                   confidence: candidate.confidence))
            }
        }
        return lines
    }
}

// MARK: - Indexer

/// Reads the text of recorded frames and groups it into moments. Runs at background priority, one frame at a
/// time, and only reads the bands of a frame that changed. Excluded apps and secure input are skipped whole.
actor ReplayTextIndexer {
    struct Frame: Sendable {
        let image: CGImage
        let time: Date
    }

    struct Stats: Sendable, Equatable {
        var frames = 0
        var skippedPrivate = 0
        var unchanged = 0
        var recognized = 0
        /// Share of frame height sent to text recognition, summed.
        var bandCoverage = 0.0
        var milliseconds = 0.0
    }

    private struct ActiveLine {
        let key: String
        let box: CGRect
    }

    private struct DisplayState {
        var moment: ReplaySearchMoment?
        var contextKey = ""
        var lastTime = Date.distantPast
        var previous: ReplayFramePixels?
        var active: [ActiveLine] = []
        var lineIndex: [String: Int] = [:]
    }

    static let frameInterval: TimeInterval = 2
    /// A pause longer than this starts a new moment even in the same window.
    static let momentGap: TimeInterval = 45

    private let recognizer: ReplayTextRecognizing
    private let semantic: ReplaySemanticModel?
    private let pause: Duration
    private var displays: [String: DisplayState] = [:]
    private(set) var stats = Stats()

    init(recognizer: ReplayTextRecognizing = ReplayVisionTextRecognizer(), semantic: ReplaySemanticModel? = nil,
         pause: Duration = .milliseconds(40)) {
        self.recognizer = recognizer
        self.semantic = semantic
        self.pause = pause
    }

    func reset() { displays = [:] }

    /// Reads one recorded movie, a frame every 2 s, and returns the moments it touched.
    func index(segment: ReplaySegment, displayName: String, contexts: ReplayContextTimeline,
               blocked: Set<String>) async -> [ReplaySearchMoment] {
        let asset = AVURLAsset(url: segment.url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1440, height: 1440)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 4)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 4)
        let duration = max(0, segment.end.timeIntervalSince(segment.start))
        let times = stride(from: 0.25, through: max(0.25, duration - 0.05), by: Self.frameInterval).map {
            CMTime(seconds: $0, preferredTimescale: 600)
        }
        var touched: [UUID: ReplaySearchMoment] = [:]
        for await result in generator.images(for: times) {
            guard !Task.isCancelled else { break }
            guard let image = try? result.image else { continue }
            let actual = (try? result.actualTime).map(\.seconds) ?? result.requestedTime.seconds
            let time = segment.start.addingTimeInterval(actual.isFinite ? actual : 0)
            let context = contexts.context(display: segment.displayID, at: time)
            if let moment = index(Frame(image: image, time: time), display: segment.displayID, displayName: displayName,
                                  segment: segment.id, context: context, blocked: blocked) {
                touched[moment.id] = moment
            }
            try? await Task.sleep(for: pause)
        }
        return finish(Array(touched.values))
    }

    /// Adds the meaning vector to moments whose words changed.
    func finish(_ moments: [ReplaySearchMoment]) -> [ReplaySearchMoment] {
        guard let semantic else { return moments }
        return moments.map { moment in
            var moment = moment
            let document = ([moment.appName, moment.windowTitle] + moment.lines.prefix(40).map(\.text)).joined(separator: ". ")
            if let vector = semantic.vector(for: String(document.prefix(1200))) {
                moment.vector = vector.vector
                moment.vectorLanguage = vector.language
            }
            if let display = displays[moment.displayID], display.moment?.id == moment.id {
                displays[moment.displayID]?.moment?.vector = moment.vector
                displays[moment.displayID]?.moment?.vectorLanguage = moment.vectorLanguage
            }
            return moment
        }
    }

    /// Reads one frame. Returns the moment it belongs to, or nil when the frame is private and skipped.
    func index(_ frame: Frame, display: String, displayName: String, segment: UUID, context: ReplayWindowContext?,
               blocked: Set<String>) -> ReplaySearchMoment? {
        let began = DispatchTime.now().uptimeNanoseconds
        defer { stats.milliseconds += Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000 }
        stats.frames += 1
        var state = displays[display] ?? DisplayState()
        let context = context ?? ReplayWindowContext(bundleID: "", appName: "", windowTitle: "")
        if context.isPrivate || context.isSecureInput || (!context.bundleID.isEmpty && ReplayPrivacyGuard.isPrivate(context.bundleID, blocked: blocked)) {
            // Forget what was on screen, so the next frame is read whole and nothing private is carried over.
            stats.skippedPrivate += 1
            state.previous = nil
            state.active = []
            state.moment = nil
            state.contextKey = ""
            displays[display] = state
            return nil
        }
        guard let pixels = ReplayFramePixels(frame.image) else { return nil }

        let bands: [ClosedRange<Double>]
        if let previous = state.previous {
            let changed = pixels.changedBands(since: previous)
            let height = changed.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
            bands = height > 0.5 ? [0...1] : changed
        } else {
            bands = [0...1]
        }
        let isBreak = frame.time.timeIntervalSince(state.lastTime) > Self.momentGap
        if isBreak { state.active = [] }
        // Lines in the bands about to be read again are replaced by what the reading finds.
        state.active.removeAll { line in bands.contains { $0.overlaps(line.box.minY...line.box.maxY) } }

        if state.moment == nil || state.contextKey != context.key || isBreak {
            let carried = state.moment.map { moment in state.active.compactMap { line in state.lineIndex[line.key].map { moment.lines[$0] } } } ?? []
            var fresh = ReplaySearchMoment(id: UUID(), displayID: display, displayName: displayName, bundleID: context.bundleID,
                                           appName: context.appName, windowTitle: context.windowTitle, start: frame.time, end: frame.time,
                                           segments: [], lines: [], thumbnails: [], vector: nil, vectorLanguage: nil)
            state.lineIndex = [:]
            // Lines still on screen in the parts that did not change belong to the new moment from its first frame.
            for line in carried {
                state.lineIndex[ReplaySearchText.fold(line.text)] = fresh.lines.count
                fresh.lines.append(ReplaySearchLine(text: line.text, box: line.box, tint: line.tint, hasPrice: line.hasPrice,
                                                    first: frame.time, last: frame.time, firstSegment: segment, segments: [segment]))
            }
            state.moment = fresh
            state.contextKey = context.key
        }
        var moment = state.moment!

        var seen = Set<String>()
        if bands.isEmpty {
            stats.unchanged += 1
        } else {
            stats.recognized += 1
            stats.bandCoverage += bands.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
            for found in recognizer.recognize(frame.image, bands: bands) {
                guard let text = ReplaySearchText.redact(found.text.trimmingCharacters(in: .whitespacesAndNewlines)), text.count >= 2 else { continue }
                let key = ReplaySearchText.fold(text)
                guard seen.insert(key).inserted else { continue }
                if let index = state.lineIndex[key] {
                    touch(&moment.lines[index], time: frame.time, segment: segment)
                } else {
                    state.lineIndex[key] = moment.lines.count
                    moment.lines.append(ReplaySearchLine(
                        text: text, box: ReplaySearchBox(x: found.box.minX, y: found.box.minY, width: found.box.width, height: found.box.height),
                        tint: pixels.tint(of: found.box), hasPrice: ReplaySearchText.hasPrice(text),
                        first: frame.time, last: frame.time, firstSegment: segment, segments: [segment]))
                }
                state.active.append(ActiveLine(key: key, box: found.box))
            }
        }
        // Lines in the parts that did not change are still on screen.
        for line in state.active where !seen.contains(line.key) {
            if let index = state.lineIndex[line.key] { touch(&moment.lines[index], time: frame.time, segment: segment) }
        }
        if !moment.segments.contains(segment) { moment.segments.append(segment) }
        if !moment.thumbnails.contains(where: { $0.segment == segment }), let jpeg = Self.thumbnail(frame.image) {
            moment.thumbnails.append(.init(segment: segment, time: frame.time, jpeg: jpeg))
        }
        moment.end = max(moment.end, frame.time)
        state.moment = moment
        state.previous = pixels
        state.lastTime = frame.time
        displays[display] = state
        return moment
    }

    private func touch(_ line: inout ReplaySearchLine, time: Date, segment: UUID) {
        line.last = max(line.last, time)
        if !line.segments.contains(segment) { line.segments.append(segment) }
    }

    /// A 320-pixel-wide JPEG of the frame for the result list.
    static func thumbnail(_ image: CGImage, width: Int = 320) -> Data? {
        let height = max(1, Int(Double(image.height) * Double(width) / Double(max(1, image.width))))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let small = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, small, [kCGImageDestinationLossyCompressionQuality: 0.62] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
