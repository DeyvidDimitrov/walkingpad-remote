import Foundation

public enum DetectedProtocol: String, Sendable, Codable {
    case ftms
    case wilinkFE00
    case wilinkEarlyA1FEE7
}

/// The Phase 2 Go/No-Go input. It is *structural plus observed* evidence only. A `GO` is
/// conditional: it means "a writable control interface of a protocol with public evidence of
/// motor control on other units exists, and telemetry flows". It never means "control verified".
public struct ControlAssessment: Sendable, Hashable, Codable {

    public enum Decision: String, Sendable, Codable {
        /// Proceed to Phase 3 design, but first motor command only under the controlled
        /// procedure in IMPLEMENTATION_PLAN.md (T-1..T-4).
        case goPendingControlledTest
        /// Writable channel exists but no evidence that motor control works on this layout.
        /// Treated as NO-GO until the owner explicitly authorises one documented test.
        case undetermined
        /// Status is readable but there is no writable control path. NO-GO for control.
        case telemetryOnly
        /// No known WalkingPad protocol found. NO-GO.
        case noGo
    }

    public let decision: Decision
    public let protocolInUse: DetectedProtocol?
    public let rationale: [String]
    public let warnings: [String]

    public var allowsMotorControlWork: Bool { decision == .goPendingControlledTest }
}

/// Evidence gathered while listening, fed back into the assessment.
public struct TelemetryObservation: Sendable, Hashable, Codable {
    public var validStatusFrames: Int
    public var rejectedStatusFrames: Int
    public var statusQueriesSent: Int

    public init(validStatusFrames: Int = 0, rejectedStatusFrames: Int = 0, statusQueriesSent: Int = 0) {
        self.validStatusFrames = validStatusFrames
        self.rejectedStatusFrames = rejectedStatusFrames
        self.statusQueriesSent = statusQueriesSent
    }
}

public enum WalkingPadProtocolDetector {

    /// Decision table (documented in HARDWARE_COMPATIBILITY.md §1):
    ///
    /// | Layout                                         | Decision                 |
    /// |------------------------------------------------|--------------------------|
    /// | FTMS 2ACD + Control Point (write+indicate)     | GO pending controlled test |
    /// | WiLink FE00, FE01 subscribable, FE02 writable  | GO pending controlled test |
    /// | WiLink FEE7, FE01 subscribable, FE02 writable  | UNDETERMINED (default NO-GO) |
    /// | Status channel only                            | TELEMETRY-ONLY (NO-GO)   |
    /// | Nothing recognised                             | NO-GO                    |
    ///
    /// Any GO is downgraded to UNDETERMINED when no valid telemetry was observed, because a
    /// STOP that can never be confirmed must never be offered (ARCHITECTURE.md §5).
    public static func assess(_ layout: GATTLayout, observation: TelemetryObservation?) -> ControlAssessment {
        var warnings: [String] = []
        if layout.hasOTA {
            warnings.append("Firmware-update (OTA) characteristics present. This project never writes to them.")
        }
        if layout.hasKingSmithSupplement || layout.hasVendorPreamble {
            warnings.append("KingSmith vendor services present. Not used: undocumented and outside the audited scope.")
        }
        if !layout.unknownWritableCharacteristics.isEmpty {
            warnings.append("Unrecognised writable characteristics: \(layout.unknownWritableCharacteristics.joined(separator: ", ")). Never written.")
        }
        if layout.wilinkStandard != nil && layout.wilinkEarlyA1 != nil {
            warnings.append("Both FE00 and FEE7 WiLink services present. Unusual; FE00 is assessed first.")
        }

        let structural = structuralAssessment(layout)
        guard structural.decision == .goPendingControlledTest else {
            return ControlAssessment(decision: structural.decision, protocolInUse: structural.protocolInUse,
                                     rationale: structural.rationale, warnings: warnings)
        }
        guard let observation, observation.validStatusFrames > 0 else {
            let why = observation == nil
                ? "Telemetry has not been observed yet. Run the probe with a listen window."
                : "No valid status frame was received during the listen window. STOP could never be confirmed, so control stays blocked."
            return ControlAssessment(decision: .undetermined, protocolInUse: structural.protocolInUse,
                                     rationale: structural.rationale + [why], warnings: warnings)
        }
        return ControlAssessment(
            decision: .goPendingControlledTest, protocolInUse: structural.protocolInUse,
            rationale: structural.rationale + ["\(observation.validStatusFrames) valid status frame(s) observed."],
            warnings: warnings
        )
    }

    private static func structuralAssessment(_ layout: GATTLayout) -> ControlAssessment {
        // FTMS first: its Control Point acknowledges every command with a result code, so writes
        // are confirmable. WiLink writes are fire-and-forget.
        if let ftms = layout.ftms, ftms.treadmillData?.properties.canSubscribe == true, ftms.controlPointIsUsable {
            return ControlAssessment(
                decision: .goPendingControlledTest, protocolInUse: .ftms,
                rationale: [
                    "FTMS Treadmill Data (2ACD) is subscribable and the Control Point (2AD9) supports write + indicate.",
                    "FTMS motor control on KingSmith units is documented by walkingpad-controller (KS-HD-* family), not on WPA1F.",
                ],
                warnings: []
            )
        }
        if let fe00 = layout.wilinkStandard, fe00.statusIsSubscribable, fe00.commandIsWritable {
            return ControlAssessment(
                decision: .goPendingControlledTest, protocolInUse: .wilinkFE00,
                rationale: [
                    "WiLink FE00 layout: FE01 is subscribable and FE02 is writable.",
                    "Motor control over this layout is documented on A1/R1/C2 units by ph4-walkingpad. Not yet verified on this unit.",
                ],
                warnings: []
            )
        }
        if let fee7 = layout.wilinkEarlyA1, fee7.statusIsSubscribable, fee7.commandIsWritable {
            return ControlAssessment(
                decision: .undetermined, protocolInUse: .wilinkEarlyA1FEE7,
                rationale: [
                    "Early A1 layout (FEE7): FE02 is writable, but only the status query has ever been exercised on it (one 2019 unit, hass-walkingpad PR #27).",
                    "walkingpad-controller deliberately treats this layout as telemetry-only. No public evidence that START/STOP/speed frames work here.",
                    "Default NO-GO. Motor control requires your explicit authorisation of the single-command procedure in IMPLEMENTATION_PLAN.md (T-2). Never a brute force.",
                ],
                warnings: []
            )
        }
        if let channel = layout.wilinkChannels.first(where: { $0.statusIsSubscribable }) {
            return ControlAssessment(
                decision: .telemetryOnly,
                protocolInUse: channel.variant == .standardFE00 ? .wilinkFE00 : .wilinkEarlyA1FEE7,
                rationale: ["WiLink status channel present but FE02 is missing or not writable."],
                warnings: []
            )
        }
        if let ftms = layout.ftms, ftms.treadmillData?.properties.canSubscribe == true {
            return ControlAssessment(
                decision: .telemetryOnly, protocolInUse: .ftms,
                rationale: ["FTMS Treadmill Data present but no usable Control Point (2AD9 needs write + indicate)."],
                warnings: []
            )
        }
        return ControlAssessment(
            decision: .noGo, protocolInUse: nil,
            rationale: ["No FTMS, WiLink FE00 or early-A1 FEE7 layout found. This is not a supported WalkingPad interface."],
            warnings: []
        )
    }
}
