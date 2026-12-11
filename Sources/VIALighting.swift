import Foundation
import IOKit

struct Lighting: Equatable {
    var mode: UInt8? = nil
    var color: Color? = nil
    var brightness: UInt8
    var speed: UInt8? = nil

    struct Color: Equatable {
        var hue: UInt8
        var saturation: UInt8
    }
}

enum LightingChannel {
    case rgbMatrix, rgbLight, ledMatrix, backlight, legacyRGB, legacyBacklight

    var supportsColor: Bool { self == .rgbMatrix || self == .rgbLight || self == .legacyRGB }
    var hasSteppedBrightness: Bool { self == .backlight || self == .legacyBacklight }

    func header(_ command: UInt8, _ setting: UInt8) -> [UInt8] {
        switch self {
        case .rgbMatrix: [command, 3, setting]
        case .rgbLight: [command, 2, setting]
        case .ledMatrix: [command, 5, setting]
        case .backlight: [command, 1, setting]
        case .legacyRGB: [command, 0x7F + setting]
        case .legacyBacklight: [command, 0x08 + setting]
        }
    }
}

enum KeyboardError: LocalizedError {
    case disconnected, io(IOReturn), noReply, unsupported, readback, restoreFailed

    var errorDescription: String? {
        switch self {
        case .disconnected: "Connect a Keychron keyboard in Cable mode."
        case .io(let code): "USB access failed (\(String(UInt32(bitPattern: code), radix: 16)))."
        case .noReply: "The keyboard did not answer. Close VIA or Keychron Launcher and retry."
        case .unsupported: "This firmware does not expose a supported lighting channel."
        case .readback: "The keyboard returned different lighting settings."
        case .restoreFailed: "The preset failed and the previous lighting could not be restored."
        }
    }
}

struct VIALighting {
    let exchange: (_ request: [UInt8], _ expectedPrefix: [UInt8]) throws -> [UInt8]

    func detectChannel() throws -> LightingChannel {
        let version = try exchange([1], [1])
        guard version[1] == 0, (10...13).contains(version[2]) else { throw KeyboardError.unsupported }
        let channels: [LightingChannel] = version[2] == 10
            ? [.legacyRGB, .legacyBacklight]
            : [.rgbMatrix, .rgbLight, .ledMatrix, .backlight]
        for channel in channels {
            do {
                _ = try read(channel)
                return channel
            } catch KeyboardError.unsupported {
                continue
            } catch KeyboardError.noReply {
                continue
            }
        }
        throw KeyboardError.unsupported
    }

    private func get(_ channel: LightingChannel, _ setting: UInt8, count: Int = 1) throws -> [UInt8] {
        let prefix = channel.header(8, setting)
        let payload = prefix.count..<(prefix.count + count)
        // Some firmware echoes unknown requests; a valid getter must replace the payload.
        let marker = Array(repeating: UInt8(0xA5), count: count)
        let first = Array(try exchange(prefix + marker, prefix)[payload])
        guard first == marker else { return first }
        let alternate = Array(repeating: UInt8(0x5A), count: count)
        let second = Array(try exchange(prefix + alternate, prefix)[payload])
        guard second != alternate else { throw KeyboardError.unsupported }
        return second
    }

    func read(_ channel: LightingChannel) throws -> Lighting {
        let brightness = try get(channel, 1)[0]
        if channel.hasSteppedBrightness { return Lighting(brightness: brightness) }
        let mode = try get(channel, 2)[0]
        if channel == .ledMatrix { return Lighting(mode: mode, brightness: brightness) }
        let color = try get(channel, 4, count: 2)
        let speed = try get(channel, 3)[0]
        return Lighting(mode: mode, color: .init(hue: color[0], saturation: color[1]),
                        brightness: brightness, speed: speed)
    }

    private func set(_ channel: LightingChannel, _ setting: UInt8, _ values: [UInt8]) throws {
        let request = channel.header(7, setting) + values
        _ = try exchange(request, request)
    }

    private func write(_ lighting: Lighting, on channel: LightingChannel) throws {
        if let mode = lighting.mode {
            try set(channel, 2, [mode])
            // Some firmware loads the selected effect's defaults before accepting its settings.
            Thread.sleep(forTimeInterval: 0.15)
        }
        if let color = lighting.color { try set(channel, 4, [color.hue, color.saturation]) }
        try set(channel, 1, [lighting.brightness])
        if let speed = lighting.speed { try set(channel, 3, [speed]) }
        Thread.sleep(forTimeInterval: 0.12)
    }

    private func matches(_ actual: Lighting, _ expected: Lighting, on channel: LightingChannel) -> Bool {
        let brightnessDelta = Int(expected.brightness) - Int(actual.brightness)
        let brightnessMatches: Bool
        if channel.hasSteppedBrightness {
            // VIA's basic backlight channel rounds down to a firmware-defined number of steps.
            brightnessMatches = expected.brightness == .max ? brightnessDelta == 0 : (0...85).contains(brightnessDelta)
        } else {
            brightnessMatches = abs(brightnessDelta) <= 3
        }
        return brightnessMatches
            && (expected.mode == nil || actual.mode == expected.mode)
            && (expected.color == nil || actual.color == expected.color)
            && (expected.speed == nil || actual.speed == expected.speed)
    }

    func apply(_ lighting: Lighting, on channel: LightingChannel) throws {
        let original = try read(channel)
        var desired = lighting
        if channel == .ledMatrix, original.mode == 0, desired.brightness > 0 {
            desired.mode = 1
        }
        do {
            try write(desired, on: channel)
            guard try matches(read(channel), desired, on: channel) else { throw KeyboardError.readback }
        } catch {
            do {
                try restore(original, on: channel)
            } catch {
                throw KeyboardError.restoreFailed
            }
            throw error
        }
    }

    func restore(_ original: Lighting, on channel: LightingChannel) throws {
        try write(original, on: channel)
        var actual = try read(channel)
        if actual.brightness < original.brightness, original.brightness < .max {
            // A reported level can round down during both the read and the write.
            try set(channel, 1, [original.brightness + 1])
            actual = try read(channel)
        }
        guard actual == original else { throw KeyboardError.restoreFailed }
    }
}
