import Testing
@testable import WalkingPadKit

/// Vectors overlapping with walkingpad-controller's `FTMSController._on_treadmill_data` were run
/// through it (speed-only 2.50 km/h; 3.00 km/h / 150 m / 120 s / 12 kcal; steps 1000).
@Suite("FTMS Treadmill Data")
struct FTMSTreadmillDataTests {

    @Test("Speed only")
    func speedOnly() throws {
        let data = try FTMSTreadmillData.parse([0x00, 0x00, 0xFA, 0x00]).get()
        #expect(data.speedHundredthsKmh == 250)
        #expect(data.speedKmh == 2.5)
        // Absent means nil, never 0 (WalkingPadSDK reports 0: SECURITY_AUDIT.md A-11).
        #expect(data.totalDistanceMeters == nil)
        #expect(data.totalEnergyKcal == nil)
        #expect(data.elapsedSeconds == nil)
        #expect(data.steps == nil)
    }

    @Test("Distance + energy + time, plus KingSmith steps (bit 13)")
    func fullRecordWithSteps() throws {
        let bytes: [UInt8] = [0x84, 0x24, 0x2C, 0x01, 0x96, 0x00, 0x00, 0x0C, 0x00, 0x00, 0x00, 0x00, 0x78, 0x00,
                              0xE8, 0x03, 0x00]
        let data = try FTMSTreadmillData.parse(bytes).get()
        #expect(data.speedKmh == 3.0)
        #expect(data.totalDistanceMeters == 150)
        #expect(data.totalEnergyKcal == 12)
        #expect(data.elapsedSeconds == 120)
        #expect(data.steps == 1000)
        #expect(data.vendorExtensionTruncated == false)
    }

    @Test("WalkingPadSDK's 0x2484 test frame: bit 13 set but no step bytes is tolerated and flagged")
    func sdkFrameMissingVendorBytes() throws {
        let bytes: [UInt8] = [0x84, 0x24, 0x2C, 0x01, 0x96, 0x00, 0x00, 0x0C, 0x00, 0x00, 0x00, 0x00, 0x78, 0x00]
        let data = try FTMSTreadmillData.parse(bytes).get()
        #expect(data.speedKmh == 3.0)
        #expect(data.elapsedSeconds == 120)
        #expect(data.steps == nil)
        #expect(data.vendorExtensionTruncated)
    }

    @Test("More Data (bit 0) means Instantaneous Speed is ABSENT, and later fields stay aligned")
    func moreDataFlag() throws {
        let data = try FTMSTreadmillData.parse([0x05, 0x00, 0x96, 0x00, 0x00]).get()
        #expect(data.speedHundredthsKmh == nil)
        #expect(data.totalDistanceMeters == 150)
    }

    @Test("A truncated standard field rejects the whole record")
    func truncatedStandardField() {
        let result = FTMSTreadmillData.parse([0x04, 0x00, 0x64, 0x00, 0x01])
        #expect(result == .failure(.truncated(field: "totalDistance", flags: 0x0004, length: 5)))
        #expect(FTMSTreadmillData.parse([0x00]) == .failure(.tooShort))
        #expect(FTMSTreadmillData.parse([0x00, 0x00, 0x01]) == .failure(.truncated(field: "instantaneousSpeed", flags: 0, length: 3)))
    }

    @Test("Energy 0xFFFF is 'data not available', not 65535 kcal")
    func energyNotAvailable() throws {
        let data = try FTMSTreadmillData.parse([0x80, 0x00, 0x2C, 0x01, 0xFF, 0xFF, 0x00, 0x00, 0x00]).get()
        #expect(data.totalEnergyKcal == nil)
    }
}

@Suite("FTMS Machine Status")
struct FTMSMachineStatusTests {

    @Test func stopAndPause() {
        #expect(FTMSMachineStatus.parse([0x02, 0x01]) == .stoppedByUser)
        #expect(FTMSMachineStatus.parse([0x02, 0x02]) == .pausedByUser)
        #expect(FTMSMachineStatus.parse([0x02, 0x01]).reportsStop)
        #expect(!FTMSMachineStatus.parse([0x02, 0x02]).reportsStop)
    }

    @Test("Safety key (0x03) is decoded; WalkingPadSDK drops it")
    func safetyKey() {
        #expect(FTMSMachineStatus.parse([0x03]) == .stoppedBySafetyKey)
        #expect(FTMSMachineStatus.parse([0x03]).reportsStop)
    }

    @Test("0x08 is Target Power Changed; 0xFF is Control Permission Lost (SECURITY_AUDIT.md A-05)")
    func opcodeTable() {
        #expect(FTMSMachineStatus.parse([0x08]) == .targetPowerChanged)
        #expect(FTMSMachineStatus.parse([0xFF]) == .controlPermissionLost)
        #expect(FTMSMachineStatus.parse([0x04]) == .startedOrResumedByUser)
        #expect(FTMSMachineStatus.parse([0x05, 0x2C, 0x01]) == .targetSpeedChanged(hundredthsKmh: 300))
        #expect(FTMSMachineStatus.parse([0x0B]) == .otherTargetChanged(opcode: 0x0B))
    }

    @Test func malformedAndUnknown() {
        #expect(FTMSMachineStatus.parse([]) == .malformed([]))
        #expect(FTMSMachineStatus.parse([0x02]) == .malformed([0x02]))
        #expect(FTMSMachineStatus.parse([0x05, 0x2C]) == .malformed([0x05, 0x2C]))
        #expect(FTMSMachineStatus.parse([0x40, 0x01]) == .unknown(opcode: 0x40, payload: [0x01]))
    }
}

@Suite("FTMS ranges and features")
struct FTMSRangeTests {

    @Test func speedRange() throws {
        let range = try #require(FTMSSpeedRange.parse([0x64, 0x00, 0x58, 0x02, 0x0A, 0x00]))
        #expect(range.minimumHundredthsKmh == 100)
        #expect(range.maximumHundredthsKmh == 600)
        #expect(range.incrementHundredthsKmh == 10)
        #expect(FTMSSpeedRange.parse([0x58, 0x02, 0x64, 0x00, 0x0A, 0x00]) == nil) // min > max
        #expect(FTMSSpeedRange.parse([0x64, 0x00]) == nil)
    }

    @Test func feature() throws {
        let feature = try #require(FTMSFeature.parse([0x44, 0x02, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00]))
        #expect(feature.supportsSpeedTarget)
        #expect(feature.reportsStepCount)
        #expect(feature.reportsExpendedEnergy)
    }
}
