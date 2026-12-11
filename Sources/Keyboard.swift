import Foundation
import IOKit.hid

struct KeyboardDevice: Equatable {
    let id: UInt64
    let productID: Int
    let name: String

    var isK10HE: Bool { productID == 0x0EA0 || productID == 0x0EA1 }

    init?(_ device: IOHIDDevice) {
        var registryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device), &registryID) == kIOReturnSuccess,
              let productID = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int else { return nil }
        self.id = registryID
        self.productID = productID
        self.name = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String)
            ?? String(format: "Keychron (%04X)", productID)
    }
}

private final class ReportWaiter {
    var expected: [UInt8] = []
    var response: [UInt8]?
}

final class Keyboard {
    private static let matching: [String: Any] = [
        kIOHIDVendorIDKey: 0x3434,
        kIOHIDDeviceUsagePageKey: 0xFF60,
        kIOHIDDeviceUsageKey: 0x61,
        kIOHIDTransportKey: "USB"
    ]

    private let device: IOHIDDevice
    private let runLoop = CFRunLoopGetCurrent()!
    private let mode = "KeychronLightingReports" as CFString
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 32)
    private let waiter = ReportWaiter()

    private init(device: IOHIDDevice) {
        self.device = device
    }

    deinit { buffer.deallocate() }

    static func makeManager() -> IOHIDManager {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        return manager
    }

    static func devices(in manager: IOHIDManager) -> Set<IOHIDDevice> {
        (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
    }

    static func withDevice<T>(_ target: KeyboardDevice, _ operation: (VIALighting) throws -> T) throws -> T {
        let manager = makeManager()
        guard let device = devices(in: manager).first(where: { KeyboardDevice($0)?.id == target.id }) else {
            throw KeyboardError.disconnected
        }
        let keyboard = Keyboard(device: device)
        let result = IOHIDDeviceOpen(device, 0)
        guard result == kIOReturnSuccess else { throw KeyboardError.io(result) }
        IOHIDDeviceRegisterInputReportCallback(device, keyboard.buffer, 32, { context, result, _, type, id, report, count in
            guard let context, result == kIOReturnSuccess, type == kIOHIDReportTypeInput,
                  id == 0, count == 32 else { return }
            let waiter = Unmanaged<ReportWaiter>.fromOpaque(context).takeUnretainedValue()
            let bytes = Array(UnsafeBufferPointer(start: report, count: count))
            if bytes.starts(with: waiter.expected) ||
                (bytes[0] == 0xFF && bytes.dropFirst().starts(with: waiter.expected.dropFirst())) {
                waiter.response = bytes
            }
        }, Unmanaged.passUnretained(keyboard.waiter).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, keyboard.runLoop, keyboard.mode)
        defer {
            IOHIDDeviceUnscheduleFromRunLoop(device, keyboard.runLoop, keyboard.mode)
            IOHIDDeviceClose(device, 0)
        }
        return try operation(VIALighting(exchange: keyboard.exchange))
    }

    private func exchange(_ request: [UInt8], matching prefix: [UInt8]) throws -> [UInt8] {
        let packet = request + Array(repeating: 0, count: 32 - request.count)
        waiter.expected = prefix
        waiter.response = nil
        let result = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, packet, packet.count)
        guard result == kIOReturnSuccess else { throw KeyboardError.io(result) }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.35
        while waiter.response == nil {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { break }
            CFRunLoopRunInMode(CFRunLoopMode(rawValue: mode), remaining, true)
        }
        guard let reply = waiter.response else { throw KeyboardError.noReply }
        guard reply[0] != 0xFF else { throw KeyboardError.unsupported }
        return reply
    }
}

final class KeyboardConnection {
    private let manager = Keyboard.makeManager()
    private let onChange: ([KeyboardDevice]) -> Void

    var devices: [KeyboardDevice] {
        Keyboard.devices(in: manager).compactMap(KeyboardDevice.init).sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    init(onChange: @escaping ([KeyboardDevice]) -> Void) {
        self.onChange = onChange
        let callback: IOHIDDeviceCallback = { context, _, _, _ in
            guard let context else { return }
            let connection = Unmanaged<KeyboardConnection>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { [weak connection] in
                guard let connection else { return }
                connection.onChange(connection.devices)
            }
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, callback, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, callback, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    deinit {
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }
}

enum AmbientLight {
    static func lux() -> Double? {
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        let value = IORegistryEntrySearchCFProperty(root, kIOServicePlane, "CurrentLux" as CFString,
                                                    kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively))
        guard let lux = (value as? NSNumber)?.doubleValue, lux.isFinite, lux >= 0 else { return nil }
        return lux
    }

    static func brightness(for lux: Double) -> UInt8 {
        // Use more backlight in darkness and less as the room gets brighter.
        let fraction = min(1, log1p(lux) / log1p(500))
        return UInt8((255 - 205 * fraction).rounded())
    }
}
