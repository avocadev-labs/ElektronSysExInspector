import Foundation

/// How sure the inspector is about a statement. Every finding shown to the user carries one.
public enum Certainty: String, Sendable, Codable {
    /// Read from bytes whose meaning is documented (libanalogrytm, rytm-rs, Elektron manual) in a message that passed its checksum.
    case confirmed
    /// Follows from confirmed data plus a documented rule that was not itself verified on hardware.
    case inferred
    /// The file does not carry the information.
    case unknown

    public var label: String {
        switch self {
        case .confirmed: "CONFIRMED"
        case .inferred: "INFERRED"
        case .unknown: "UNKNOWN"
        }
    }
}

/// One statement about a backup, with its certainty and the reason it holds.
public struct Finding: Sendable, Hashable {
    public let title: String
    public let value: String
    public let certainty: Certainty
    /// Why the statement holds (or cannot be made), in one or two sentences.
    public let basis: String

    /// - Parameters:
    ///   - title: what is being stated, e.g. "Device".
    ///   - value: the answer, e.g. "Analog Rytm".
    ///   - certainty: how sure the answer is.
    ///   - basis: the evidence or the reason it is missing.
    public init(_ title: String, _ value: String, _ certainty: Certainty, basis: String) {
        self.title = title
        self.value = value
        self.certainty = certainty
        self.basis = basis
    }
}
