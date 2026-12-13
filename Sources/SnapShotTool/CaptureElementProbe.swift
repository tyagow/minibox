import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

// MARK: - 2i · Raio-X: what is under the point

/// What macOS says about the element under one screen point, next to what the screen shows there.
public struct ElementProbeSnapshot: Equatable, Sendable {
    public var appName: String?
    public var bundleIdentifier: String?
    public var windowTitle: String?
    public var axRole: String?
    public var axSubrole: String?
    public var axTitle: String?
    public var axDescription: String?
    public var axIdentifier: String?
    public var axEnabled: Bool?
    /// Element frame in global Quartz points (top-left origin of the main display).
    public var axFrame: CGRect?
    public var visibleOCRText: String?
    public var hasAccessibilityPermission: Bool

    public init(
        appName: String? = nil,
        bundleIdentifier: String? = nil,
        windowTitle: String? = nil,
        axRole: String? = nil,
        axSubrole: String? = nil,
        axTitle: String? = nil,
        axDescription: String? = nil,
        axIdentifier: String? = nil,
        axEnabled: Bool? = nil,
        axFrame: CGRect? = nil,
        visibleOCRText: String? = nil,
        hasAccessibilityPermission: Bool
    ) {
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.windowTitle = windowTitle
        self.axRole = axRole
        self.axSubrole = axSubrole
        self.axTitle = axTitle
        self.axDescription = axDescription
        self.axIdentifier = axIdentifier
        self.axEnabled = axEnabled
        self.axFrame = axFrame
        self.visibleOCRText = visibleOCRText
        self.hasAccessibilityPermission = hasAccessibilityPermission
    }

    /// The accessibility label a screen reader or a UI test would use.
    public var accessibilityLabel: String? {
        Self.nonEmpty(axTitle) ?? Self.nonEmpty(axDescription)
    }

    /// True when the screen shows one label and accessibility exposes a different one.
    /// Case, accents, punctuation and one label containing the other (e.g. a shortcut suffix) do not count.
    public var hasLabelDivergence: Bool {
        guard let label = accessibilityLabel, let visible = Self.nonEmpty(visibleOCRText) else { return false }
        let lhs = Self.normalized(label)
        let rhs = Self.normalized(visible)
        guard !lhs.isEmpty, !rhs.isEmpty, lhs != rhs else { return false }
        return !lhs.contains(rhs) && !rhs.contains(lhs)
    }

    public var formattedReportPTBR: String {
        var lines = ["Raio-X do elemento", "", "Aplicativo / Janela"]
        let window = Self.rows([
            ("App", appName),
            ("Bundle", bundleIdentifier),
            ("Janela", windowTitle),
        ])
        lines += window.isEmpty ? ["  nenhuma janela encontrada neste ponto"] : window

        lines += ["", "Acessibilidade (AX)"]
        if !hasAccessibilityPermission {
            lines.append("  sem permissão: ative o MiniBox em Ajustes do Sistema › Privacidade e Segurança › Acessibilidade")
        } else {
            let ax = Self.rows([
                ("Papel", axRole),
                ("Subpapel", axSubrole),
                ("Título", axTitle),
                ("Descrição", axDescription),
                ("Identificador", axIdentifier),
                ("Ativo", axEnabled.map { $0 ? "sim" : "não" }),
                ("Quadro", axFrame.map(Self.frameText)),
            ])
            lines += ax.isEmpty ? ["  o app não expôs nenhum atributo neste ponto"] : ax
        }

        if let visible = Self.nonEmpty(visibleOCRText) {
            lines += ["", "Texto visível (OCR)"]
            lines += visible.split(whereSeparator: \.isNewline).map { "  \($0)" }
            if hasLabelDivergence, let label = accessibilityLabel {
                lines += ["", "⚠ Divergência: a tela mostra “\(Self.oneLine(visible))”, mas a acessibilidade diz “\(label)”."]
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Formatting helpers

    static let labelWidth = 14

    private static func rows(_ fields: [(String, String?)]) -> [String] {
        fields.compactMap { name, value in
            guard let value = nonEmpty(value) else { return nil }
            let padded = name.padding(toLength: labelWidth, withPad: " ", startingAt: 0)
            return "  \(padded)\(oneLine(value))"
        }
    }

    private static func frameText(_ rect: CGRect) -> String {
        "x \(Int(rect.minX.rounded())) · y \(Int(rect.minY.rounded())) · \(Int(rect.width.rounded()))×\(Int(rect.height.rounded()))"
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    static func normalized(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
        let kept = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(kept).split(separator: " ").joined(separator: " ")
    }
}

/// The topmost window found under a point.
public struct ProbeWindowHit: Equatable, Sendable {
    public let pid: pid_t
    public let ownerName: String?
    public let windowTitle: String?
    public let bounds: CGRect
}

/// The accessibility fields read from one element.
public struct AXElementFields: Equatable, Sendable {
    public var role: String?
    public var subrole: String?
    public var title: String?
    public var elementDescription: String?
    public var identifier: String?
    public var enabled: Bool?
    public var frame: CGRect?

    public init(role: String? = nil, subrole: String? = nil, title: String? = nil, elementDescription: String? = nil,
                identifier: String? = nil, enabled: Bool? = nil, frame: CGRect? = nil) {
        self.role = role
        self.subrole = subrole
        self.title = title
        self.elementDescription = elementDescription
        self.identifier = identifier
        self.enabled = enabled
        self.frame = frame
    }
}

public enum CaptureElementProbe {
    /// Hard ceiling for the accessibility query, so a slow app never stalls a capture.
    public static let accessibilityTimeout: TimeInterval = 0.25

    /// Probes the element at `screenPoint` (global Quartz points, top-left origin; see `quartzPoint(fromAppKit:)`).
    /// Windows owned by `excludingPID` are skipped, so the SnapShot overlay never answers for the app below it.
    public static func probe(
        at screenPoint: CGPoint,
        excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        visibleOCRText: String? = nil
    ) async -> ElementProbeSnapshot {
        await probe(
            at: screenPoint,
            excludingPID: excludingPID,
            visibleOCRText: visibleOCRText,
            windowList: { currentWindowList() },
            isTrusted: { AXIsProcessTrusted() },
            axReader: { pid, point in readAXFields(pid: pid, at: point) },
            appInfo: { pid in
                let app = NSRunningApplication(processIdentifier: pid)
                return (app?.localizedName, app?.bundleIdentifier)
            },
            timeout: accessibilityTimeout
        )
    }

    /// Same probe with every system call injected, for tests.
    static func probe(
        at screenPoint: CGPoint,
        excludingPID: pid_t,
        visibleOCRText: String?,
        windowList: @Sendable () -> [[String: Any]],
        isTrusted: @Sendable () -> Bool,
        axReader: @escaping @Sendable (pid_t, CGPoint) -> AXElementFields?,
        appInfo: @Sendable (pid_t) -> (name: String?, bundleID: String?),
        timeout: TimeInterval
    ) async -> ElementProbeSnapshot {
        let trusted = isTrusted()
        var snapshot = ElementProbeSnapshot(
            visibleOCRText: ElementProbeSnapshot.nonEmpty(visibleOCRText),
            hasAccessibilityPermission: trusted
        )
        guard let hit = topmostWindow(at: screenPoint, in: windowList(), excludingPID: excludingPID) else {
            return snapshot
        }
        let info = appInfo(hit.pid)
        snapshot.appName = ElementProbeSnapshot.nonEmpty(info.name) ?? ElementProbeSnapshot.nonEmpty(hit.ownerName)
        snapshot.bundleIdentifier = ElementProbeSnapshot.nonEmpty(info.bundleID)
        snapshot.windowTitle = ElementProbeSnapshot.nonEmpty(hit.windowTitle)

        guard trusted else { return snapshot }
        let pid = hit.pid
        guard let fields = await runWithDeadline(timeout, { axReader(pid, screenPoint) }) else { return snapshot }
        snapshot.axRole = ElementProbeSnapshot.nonEmpty(fields.role)
        snapshot.axSubrole = ElementProbeSnapshot.nonEmpty(fields.subrole)
        snapshot.axTitle = ElementProbeSnapshot.nonEmpty(fields.title)
        snapshot.axDescription = ElementProbeSnapshot.nonEmpty(fields.elementDescription)
        snapshot.axIdentifier = ElementProbeSnapshot.nonEmpty(fields.identifier)
        snapshot.axEnabled = fields.enabled
        snapshot.axFrame = fields.frame
        return snapshot
    }

    /// Converts a global AppKit point (bottom-left origin) into Quartz/AX coordinates (top-left origin).
    @MainActor
    public static func quartzPoint(fromAppKit point: CGPoint) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    // MARK: Window lookup

    static func currentWindowList() -> [[String: Any]] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (info as? [[String: Any]]) ?? []
    }

    /// The list is front to back, so the first visible window containing the point is the topmost one.
    static func topmostWindow(at point: CGPoint, in windows: [[String: Any]], excludingPID: pid_t) -> ProbeWindowHit? {
        for window in windows {
            guard let pidNumber = window[kCGWindowOwnerPID as String] as? NSNumber else { continue }
            let pid = pid_t(pidNumber.int32Value)
            guard pid != excludingPID else { continue }
            if let alpha = window[kCGWindowAlpha as String] as? NSNumber, alpha.doubleValue <= 0 { continue }
            guard let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.contains(point) else { continue }
            return ProbeWindowHit(
                pid: pid,
                ownerName: window[kCGWindowOwnerName as String] as? String,
                windowTitle: window[kCGWindowName as String] as? String,
                bounds: bounds
            )
        }
        return nil
    }

    // MARK: Accessibility query

    /// Reads one element's fields. Blocking: always call it through `runWithDeadline`.
    static func readAXFields(pid: pid_t, at point: CGPoint) -> AXElementFields? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Float(accessibilityTimeout))
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &element) == .success,
              let element else { return nil }
        AXUIElementSetMessagingTimeout(element, Float(accessibilityTimeout))

        var fields = AXElementFields()
        fields.role = string(element, kAXRoleAttribute)
        fields.subrole = string(element, kAXSubroleAttribute)
        fields.title = string(element, kAXTitleAttribute)
        fields.elementDescription = string(element, kAXDescriptionAttribute)
        fields.identifier = string(element, kAXIdentifierAttribute)
        fields.enabled = (attribute(element, kAXEnabledAttribute) as? NSNumber)?.boolValue
        if let origin = axPoint(element, kAXPositionAttribute), let size = axSize(element, kAXSizeAttribute) {
            fields.frame = CGRect(origin: origin, size: size)
        }
        return fields
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    private static func axValue(_ element: AXUIElement, _ name: String) -> AXValue? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXValue.self)
    }

    private static func axPoint(_ element: AXUIElement, _ name: String) -> CGPoint? {
        guard let value = axValue(element, name) else { return nil }
        var result = CGPoint.zero
        return AXValueGetValue(value, .cgPoint, &result) ? result : nil
    }

    private static func axSize(_ element: AXUIElement, _ name: String) -> CGSize? {
        guard let value = axValue(element, name) else { return nil }
        var result = CGSize.zero
        return AXValueGetValue(value, .cgSize, &result) ? result : nil
    }

    // MARK: Deadline

    /// Runs a blocking call on a background queue and returns nil if it has not answered by the deadline.
    /// The caller resumes at the deadline even when the call itself keeps blocking.
    static func runWithDeadline<T: Sendable>(_ seconds: TimeInterval, _ operation: @escaping @Sendable () -> T?) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let gate = ResumeOnce(continuation)
            DispatchQueue.global(qos: .userInitiated).async {
                gate.resume(operation())
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + max(0, seconds)) {
                gate.resume(nil)
            }
        }
    }
}

/// Resumes a continuation exactly once, from whichever side answers first.
private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?

    init(_ continuation: CheckedContinuation<T?, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: T?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
