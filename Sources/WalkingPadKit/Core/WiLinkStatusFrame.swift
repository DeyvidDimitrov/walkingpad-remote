import Foundation

/// Belt state as reported by the WiLink status frame (byte 2).
///
/// Only 0 and 1 are decoded. The references disagree on every other code:
/// WalkingPadSDK says 4 = paused, 5 = starting; walkingpad-controller says 2 = paused,
/// 5 = standby, 9 = starting; ph4's README shows 5 together with mode 2 (standby).
/// Guessing would put a wrong word on a safety-relevant indicator, so those stay raw.
public enum WiLinkBeltCode: Sendable, Hashable {
    case idle
    case running
    case unverified(UInt8)

    init(raw: UInt8) {
        switch raw {
        case 0: self = .idle
        case 1: self = .running
        default: self = .unverified(raw)
        }
    }
}

/// Mode byte (4). 0/1/2 agree across ph4, WalkingPadSDK and walkingpad-controller.
public enum WalkingPadMode: Sendable, Hashable {
    case auto
    case manual
    case standby
    case unverified(UInt8)

    init(raw: UInt8) {
        switch raw {
        case 0: self = .auto
        case 1: self = .manual
        case 2: self = .standby
        default: self = .unverified(raw)
        }
    }
}

/// One 20-byte WiLink status frame:
///
/// ```
/// idx  0  1   2     3      4     5..7     8..10    11..13   14     15  16      17  18   19
///     F8 A2 belt speed  mode  time BE24 dist BE24 steps BE24 app?  ?  button  ?   sum  FD
/// ```
/// `sum = (bytes[1] + … + bytes[17]) & 0xFF`. Real capture from ph4's README:
/// `f8a2013c0100022a00004f0003d1b4000000e3fd` → running, 6.0 km/h, manual, 554 s, 790 m, 977 steps.
///
/// Unlike ph4 (which parses any byte string, see SECURITY_AUDIT.md C-02), nothing is read
/// before length, header, terminator and checksum have all been verified.
public struct WiLinkStatusFrame: Sendable, Hashable {

    public static let length = 20
    public static let header: (UInt8, UInt8) = (0xF8, 0xA2)
    public static let terminator: UInt8 = 0xFD

    public enum ParseError: Error, Sendable, Hashable {
        case wrongLength(Int)
        case wrongHeader
        case wrongTerminator
        case checksumMismatch(expected: UInt8, actual: UInt8)
    }

    public let rawBelt: UInt8
    /// Tenths of km/h, exactly as reported. 60 → 6.0 km/h.
    public let speedTenthsKmh: UInt8
    public let rawMode: UInt8
    public let elapsedSeconds: UInt32
    /// Units of 10 m, exactly as reported. 79 → 790 m.
    public let distanceTensOfMeters: UInt32
    public let steps: UInt32
    /// Byte 14. Meaning unverified (ph4 calls it `app_speed`; observed 180 at 6.0 km/h).
    public let rawByte14: UInt8
    /// Byte 16. ph4 calls it `controller_button`. Meaning unverified.
    public let rawByte16: UInt8
    public let bytes: [UInt8]

    public var belt: WiLinkBeltCode { WiLinkBeltCode(raw: rawBelt) }
    public var mode: WalkingPadMode { WalkingPadMode(raw: rawMode) }
    public var speedKmh: Double { Double(speedTenthsKmh) / 10 }
    public var distanceMeters: UInt32 { distanceTensOfMeters * 10 }

    public static func checksum(of frame: [UInt8]) -> UInt8 {
        // Sum of bytes 1...count-3 (header byte 0 and the checksum + terminator excluded).
        // Same rule as the command frames, e.g. status query F7 A2 00 00 [A2] FD.
        UInt8(truncatingIfNeeded: frame.dropFirst().dropLast(2).reduce(0) { $0 + Int($1) })
    }

    public static func parse(_ frame: [UInt8]) throws -> WiLinkStatusFrame {
        try validate(frame).get()
    }

    /// `Result` instead of typed `throws`: Swift 6.0 only infers a typed error inside
    /// `do/catch` behind the `FullTypedThrows` upcoming feature, so callers would get `any Error`.
    public static func validate(_ frame: [UInt8]) -> Result<WiLinkStatusFrame, ParseError> {
        guard frame.count == length else { return .failure(.wrongLength(frame.count)) }
        guard frame[0] == header.0, frame[1] == header.1 else { return .failure(.wrongHeader) }
        guard frame[19] == terminator else { return .failure(.wrongTerminator) }
        let expected = checksum(of: frame)
        guard frame[18] == expected else { return .failure(.checksumMismatch(expected: expected, actual: frame[18])) }

        return .success(WiLinkStatusFrame(
            rawBelt: frame[2],
            speedTenthsKmh: frame[3],
            rawMode: frame[4],
            elapsedSeconds: uint24BE(frame, at: 5),
            distanceTensOfMeters: uint24BE(frame, at: 8),
            steps: uint24BE(frame, at: 11),
            rawByte14: frame[14],
            rawByte16: frame[16],
            bytes: frame
        ))
    }
}

/// Re-assembles status frames from notification/indication chunks.
///
/// Why it exists: the early WPA1F splits one 20-byte frame across indications (observed
/// 1 + 19 and 16 + 4 in hass-walkingpad PR #27). FE00 units usually send whole frames,
/// and the same code handles both.
///
/// Guarantees:
/// - the buffer never exceeds `maxBufferedBytes` (a hostile peripheral cannot grow memory);
/// - bytes before a header are discarded and counted, so resynchronisation is observable;
/// - a corrupt frame costs one byte of resync, never a crash or a half-parsed value.
public struct WiLinkFrameAssembler: Sendable {

    public static let maxBufferedBytes = 64

    private var buffer: [UInt8] = []
    public private(set) var discardedBytes = 0
    public private(set) var rejectedFrames = 0
    public private(set) var lastRejection: WiLinkStatusFrame.ParseError?

    public init() {}

    public mutating func feed(_ chunk: [UInt8]) -> [WiLinkStatusFrame] {
        buffer.append(contentsOf: chunk)
        var frames: [WiLinkStatusFrame] = []

        while true {
            dropUntilHeaderCandidate()
            guard buffer.count >= WiLinkStatusFrame.length else { break }
            let candidate = Array(buffer.prefix(WiLinkStatusFrame.length))
            switch WiLinkStatusFrame.validate(candidate) {
            case .success(let frame):
                frames.append(frame)
                buffer.removeFirst(WiLinkStatusFrame.length)
            case .failure(let error):
                rejectedFrames += 1
                lastRejection = error
                buffer.removeFirst()
                discardedBytes += 1
            }
        }

        if buffer.count > Self.maxBufferedBytes {
            let excess = buffer.count - Self.maxBufferedBytes
            buffer.removeFirst(excess)
            discardedBytes += excess
        }
        return frames
    }

    /// Called on disconnect: a partial frame from the old link must never be completed by
    /// bytes from the next one.
    public mutating func reset() {
        buffer.removeAll(keepingCapacity: true)
    }

    private mutating func dropUntilHeaderCandidate() {
        var drop = 0
        while drop < buffer.count {
            if buffer[drop] == WiLinkStatusFrame.header.0 {
                let isLastByte = drop == buffer.count - 1
                if isLastByte || buffer[drop + 1] == WiLinkStatusFrame.header.1 { break }
            }
            drop += 1
        }
        if drop > 0 {
            buffer.removeFirst(drop)
            discardedBytes += drop
        }
    }
}
