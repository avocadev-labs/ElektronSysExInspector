import CoreMIDI
import Foundation

/// One MIDI source or destination as CoreMIDI lists it.
public struct MIDIEndpointInfo: Sendable, Hashable, Identifiable {
    public var id: Int32 { uniqueID }
    public let uniqueID: Int32
    public let name: String
    public let offline: Bool

    /// The endpoint looks like an Analog Rytm port (USB name, or a renamed DIN interface port).
    public var looksLikeRytm: Bool { name.lowercased().contains("rytm") }
}

public enum MIDIError: Error, CustomStringConvertible {
    case status(OSStatus, String)
    case endpointMissing(String)
    case eventListFull

    public var description: String {
        switch self {
        case .status(let status, let call): "\(call) failed (OSStatus \(status))"
        case .endpointMissing(let name): "MIDI port \"\(name)\" is no longer available"
        case .eventListFull: "MIDI event list overflow"
        }
    }
}

func check(_ status: OSStatus, _ call: String) throws {
    guard status == noErr else { throw MIDIError.status(status, call) }
}

/// The app's single CoreMIDI client: lists endpoints and reports setup changes (devices plugged in or out).
/// Immutable after init; CoreMIDI refs are plain integers, so sharing it across threads is safe.
public final class MIDIClientHub: @unchecked Sendable {
    public let client: MIDIClientRef

    /// - Parameter onChange: called on the main queue whenever the MIDI setup changes.
    public init(onChange: @escaping @Sendable () -> Void) throws {
        var client = MIDIClientRef()
        try check(
            MIDIClientCreateWithBlock("Elektron SysEx Inspector" as CFString, &client) { notification in
                guard notification.pointee.messageID == .msgSetupChanged else { return }
                DispatchQueue.main.async { onChange() }
            }, "MIDIClientCreate")
        self.client = client
    }

    deinit { MIDIClientDispose(client) }

    public var sources: [MIDIEndpointInfo] { (0..<MIDIGetNumberOfSources()).map { Self.info(MIDIGetSource($0)) } }
    public var destinations: [MIDIEndpointInfo] { (0..<MIDIGetNumberOfDestinations()).map { Self.info(MIDIGetDestination($0)) } }

    static func info(_ endpoint: MIDIEndpointRef) -> MIDIEndpointInfo {
        var uniqueID: Int32 = 0
        var offline: Int32 = 0
        MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyUniqueID, &uniqueID)
        MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyOffline, &offline)
        return MIDIEndpointInfo(uniqueID: uniqueID, name: displayName(endpoint), offline: offline != 0)
    }

    static func displayName(_ endpoint: MIDIEndpointRef) -> String {
        var name: Unmanaged<CFString>?
        guard MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &name) == noErr, let value = name?.takeRetainedValue() else {
            return "(unnamed)"
        }
        return value as String
    }

    /// The current endpoint for a unique id, if it is still present.
    static func endpoint(_ uniqueID: Int32) -> MIDIEndpointRef? {
        var object = MIDIObjectRef()
        var type = MIDIObjectType.other
        guard MIDIObjectFindByUniqueID(uniqueID, &object, &type) == noErr, object != 0 else { return nil }
        return MIDIEndpointRef(object)
    }
}
