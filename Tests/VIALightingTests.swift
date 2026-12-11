import Foundation

private struct TestFailure: Error {
    let message: String
}

private func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw TestFailure(message: message) }
}

private final class Firmware {
    let version: UInt8
    let address: [UInt8: [UInt8]]
    var values: [UInt8: [UInt8]] = [1: [218], 2: [3], 3: [70], 4: [119, 235]]
    var writes: [[UInt8]] = []
    var rejectedColor: [UInt8]?
    var lowerBrightnessByOne = false
    var echoesUnknownRequests = true

    init(version: UInt8 = 12, address: [UInt8: [UInt8]]) {
        self.version = version
        self.address = address
    }

    func exchange(_ request: [UInt8], matching prefix: [UInt8]) throws -> [UInt8] {
        try expect(request.starts(with: prefix), "Request and reply prefix should agree")
        if request[0] == 1 { return report([1, 0, version]) }

        guard let (setting, wireAddress) = address.first(where: { request.dropFirst().starts(with: $0.value) }),
              let value = values[setting] else {
            if echoesUnknownRequests { return report(request) }
            throw KeyboardError.unsupported
        }

        let header = [request[0]] + wireAddress
        if request[0] == 8 { return report(header + value) }
        try expect(request[0] == 7, "Only temporary lighting writes are allowed")
        writes.append(request)
        let newValue = Array(request.dropFirst(header.count))
        if setting == 1, lowerBrightnessByOne {
            values[setting] = [newValue[0] > 0 ? newValue[0] - 1 : 0]
        } else if setting != 4 || newValue != rejectedColor {
            values[setting] = newValue
        }
        return report(request)
    }

    private func report(_ bytes: [UInt8]) -> [UInt8] {
        bytes + Array(repeating: 0, count: 32 - bytes.count)
    }
}

@main
enum VIALightingTests {
    static func main() throws {
        let cases: [(UInt8, [UInt8: [UInt8]], LightingChannel)] = [
            (11, [1: [3, 1], 2: [3, 2], 3: [3, 3], 4: [3, 4]], .rgbMatrix),
            (12, [1: [2, 1], 2: [2, 2], 3: [2, 3], 4: [2, 4]], .rgbLight),
            (13, [1: [5, 1], 2: [5, 2]], .ledMatrix),
            (12, [1: [1, 1]], .backlight),
            (10, [1: [0x80], 2: [0x81], 3: [0x82], 4: [0x83]], .legacyRGB),
            (10, [1: [0x09]], .legacyBacklight)
        ]
        for (version, address, expectedChannel) in cases {
            let firmware = Firmware(version: version, address: address)
            firmware.values[1] = [0xA5]
            firmware.values[2] = [0]
            let device = VIALighting(exchange: firmware.exchange)
            let channel = try device.detectChannel()
            try expect(channel == expectedChannel, "Incorrect lighting channel for \(address)")
            try expect(firmware.writes.isEmpty, "Detection must only read")
            var preset = Lighting(brightness: 170)
            if channel.supportsColor {
                preset.mode = 1
                preset.color = .init(hue: 150, saturation: 240)
            }
            try device.apply(preset, on: channel)
            try expect(firmware.values[1] == [170], "Preset did not set brightness")
            if channel == .ledMatrix {
                try expect(firmware.values[2] == [1], "An off LED matrix must be enabled")
            }
            if channel.supportsColor {
                try expect(firmware.values[4] == [150, 240], "Preset did not set color")
            }
        }

        for (version, echoes) in [(UInt8(9), true), (12, true), (12, false), (14, true)] {
            let firmware = Firmware(version: version, address: [:])
            firmware.echoesUnknownRequests = echoes
            let device = VIALighting(exchange: firmware.exchange)
            do {
                _ = try device.detectChannel()
                throw TestFailure(message: "Unsupported firmware was accepted")
            } catch KeyboardError.unsupported {
                try expect(firmware.writes.isEmpty, "Unsupported firmware should receive no writes")
            }
        }

        let firmware = Firmware(address: cases[0].1)
        firmware.rejectedColor = [150, 240]
        firmware.lowerBrightnessByOne = true
        let device = VIALighting(exchange: firmware.exchange)
        let original = try device.read(.rgbMatrix)
        let preset = Lighting(mode: 2, color: .init(hue: 150, saturation: 240), brightness: 185, speed: 45)
        do {
            try device.apply(preset, on: .rgbMatrix)
            throw TestFailure(message: "Wrong color readback should fail")
        } catch KeyboardError.readback {
            try expect(try device.read(.rgbMatrix) == original, "Rollback should restore the original settings exactly")
        }
        print("VIA lighting protocol tests passed")
    }
}
