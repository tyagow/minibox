import Carbon.HIToolbox
import Foundation

@MainActor
public final class HotkeyManager {
    public static let shared = HotkeyManager()

    private struct Entry {
        let id: String
        let hotkey: HotkeyDescriptor
        let hotKeyID: UInt32
        var ref: EventHotKeyRef?
        let handler: @MainActor () -> Void
    }

    private var entriesByAppID: [String: Entry] = [:]
    private var appIDByNumericID: [UInt32: String] = [:]
    private var nextNumericID: UInt32 = 1
    private var eventHandlerRef: EventHandlerRef?
    private var suspensionDepth: Int = 0
    var isSuspended: Bool { suspensionDepth > 0 }

    private static let signature: OSType = 0x4D424F58 // 'MBOX'

    private init() {
        installEventHandler()
    }

    private func installEventHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == HotkeyManager.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let pressedID = hotKeyID.id
            Task { @MainActor in
                HotkeyManager.shared.dispatch(numericID: pressedID)
            }
            return noErr
        }

        InstallEventHandler(
            GetEventDispatcherTarget(),
            callback,
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )
    }

    /// Temporarily suspends all global Carbon hotkeys (e.g. while `ShortcutRecorderView` is capturing a new combo)
    /// so pressing an existing MiniBox shortcut records it cleanly instead of firing the old action.
    public func setSuspended(_ suspended: Bool) {
        if suspended {
            suspensionDepth += 1
            guard suspensionDepth == 1 else { return }
            for (id, var entry) in entriesByAppID {
                if let ref = entry.ref {
                    UnregisterEventHotKey(ref)
                    entry.ref = nil
                    entriesByAppID[id] = entry
                }
            }
        } else {
            guard suspensionDepth > 0 else { return }
            suspensionDepth -= 1
            guard suspensionDepth == 0 else { return }
            for (id, var entry) in entriesByAppID {
                guard entry.ref == nil else { continue }
                let eventHotKeyID = EventHotKeyID(signature: Self.signature, id: entry.hotKeyID)
                var hotKeyRef: EventHotKeyRef?
                let status = RegisterEventHotKey(
                    entry.hotkey.keyCode,
                    entry.hotkey.carbonModifiers,
                    eventHotKeyID,
                    GetEventDispatcherTarget(),
                    0,
                    &hotKeyRef
                )
                if status == noErr, let ref = hotKeyRef {
                    entry.ref = ref
                    entriesByAppID[id] = entry
                }
            }
        }
    }

    @discardableResult
    public func register(
        id: String,
        hotkey: HotkeyDescriptor,
        handler: @escaping @MainActor () -> Void
    ) -> Bool {
        unregister(id: id)

        // Prevent silent intra-process collisions where RegisterEventHotKey fails with eventHotKeyExistsErr.
        if entriesByAppID.values.contains(where: { $0.id != id && $0.hotkey == hotkey }) {
            return false
        }

        let numericID = nextNumericID
        nextNumericID &+= 1

        if suspensionDepth > 0 {
            // While suspended for shortcut recording, validate registration temporarily on Carbon, then release until resume.
            let probeID = EventHotKeyID(signature: Self.signature, id: numericID)
            var probeRef: EventHotKeyRef?
            let status = RegisterEventHotKey(
                hotkey.keyCode,
                hotkey.carbonModifiers,
                probeID,
                GetEventDispatcherTarget(),
                0,
                &probeRef
            )
            if let probeRef {
                UnregisterEventHotKey(probeRef)
            }
            guard status == noErr else { return false }
            entriesByAppID[id] = Entry(id: id, hotkey: hotkey, hotKeyID: numericID, ref: nil, handler: handler)
            appIDByNumericID[numericID] = id
            return true
        }

        let eventHotKeyID = EventHotKeyID(signature: Self.signature, id: numericID)
        var hotKeyRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            hotkey.keyCode,
            hotkey.carbonModifiers,
            eventHotKeyID,
            GetEventDispatcherTarget(),
            0,
            &hotKeyRef
        )

        guard status == noErr, let ref = hotKeyRef else {
            return false
        }

        entriesByAppID[id] = Entry(id: id, hotkey: hotkey, hotKeyID: numericID, ref: ref, handler: handler)
        appIDByNumericID[numericID] = id
        return true
    }

    public func unregister(id: String) {
        guard let existing = entriesByAppID.removeValue(forKey: id) else { return }
        appIDByNumericID.removeValue(forKey: existing.hotKeyID)
        if let ref = existing.ref {
            UnregisterEventHotKey(ref)
        }
    }

    public func unregisterAll() {
        for (_, entry) in entriesByAppID {
            if let ref = entry.ref {
                UnregisterEventHotKey(ref)
            }
        }
        entriesByAppID.removeAll()
        appIDByNumericID.removeAll()
    }

    private func dispatch(numericID: UInt32) {
        guard suspensionDepth == 0,
              let id = appIDByNumericID[numericID],
              let entry = entriesByAppID[id] else {
            return
        }
        entry.handler()
    }
}
