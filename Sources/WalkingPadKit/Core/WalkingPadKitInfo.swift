import Foundation

public enum WalkingPadKitInfo {
    public static let version = "0.3.0"
    /// Phase 2 ships no motor-control code at all. Phase 3 is gated on HARDWARE_COMPATIBILITY.md.
    public static let containsMotorControl = false
}
