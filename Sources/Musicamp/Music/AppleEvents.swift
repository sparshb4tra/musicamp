import Carbon
import Foundation

func fourCC(_ s: String) -> OSType {
    s.utf8.prefix(4).reduce(OSType(0)) { $0 << 8 | OSType($1) }
}

enum AppleEventError: Error, Equatable {
    case notRunning
    case notPermitted
    case noSuchObject
    case failed(Int)

    init(status: Int) {
        switch status {
        case -600, -609: self = .notRunning
        case -1743, -1744: self = .notPermitted
        case -1728, -1719: self = .noSuchObject
        default: self = .failed(status)
        }
    }
}

/// Raw Apple Events to one scriptable app. Thread-safe (no AppleScript compiler involved), so it can run off the main thread.
struct AppleEventClient {
    let bundleID: String

    // MARK: Object specifiers

    static let app = NSAppleEventDescriptor.null()

    static func property(_ code: String, of container: NSAppleEventDescriptor = app) -> NSAppleEventDescriptor {
        specifier(want: fourCC("prop"), form: fourCC("prop"), data: NSAppleEventDescriptor(typeCode: fourCC(code)), container: container)
    }

    static func every(_ cls: String, of container: NSAppleEventDescriptor = app) -> NSAppleEventDescriptor {
        var all = fourCC("all ")
        let data = NSAppleEventDescriptor(descriptorType: fourCC("abso"), bytes: &all, length: 4)!
        return specifier(want: fourCC(cls), form: fourCC("indx"), data: data, container: container)
    }

    static func element(_ cls: String, index: Int, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        specifier(want: fourCC(cls), form: fourCC("indx"), data: NSAppleEventDescriptor(int32: Int32(index)), container: container)
    }

    static func element(_ cls: String, named name: String, of container: NSAppleEventDescriptor = app) -> NSAppleEventDescriptor {
        specifier(want: fourCC(cls), form: fourCC("name"), data: NSAppleEventDescriptor(string: name), container: container)
    }

    static func element(_ cls: String, id: Int, of container: NSAppleEventDescriptor = app) -> NSAppleEventDescriptor {
        specifier(want: fourCC(cls), form: fourCC("ID  "), data: NSAppleEventDescriptor(int32: Int32(truncatingIfNeeded: id)), container: container)
    }

    private static func specifier(want: OSType, form: OSType, data: NSAppleEventDescriptor, container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let spec = NSAppleEventDescriptor.record().coerce(toDescriptorType: fourCC("obj "))!
        spec.setDescriptor(NSAppleEventDescriptor(typeCode: want), forKeyword: fourCC("want"))
        spec.setDescriptor(NSAppleEventDescriptor(enumCode: form), forKeyword: fourCC("form"))
        spec.setDescriptor(data, forKeyword: fourCC("seld"))
        spec.setDescriptor(container, forKeyword: fourCC("from"))
        return spec
    }

    // MARK: Sending

    @discardableResult
    func send(_ eventClass: String, _ eventID: String, direct: NSAppleEventDescriptor? = nil,
              params: [String: NSAppleEventDescriptor] = [:], timeout: TimeInterval = 4) throws -> NSAppleEventDescriptor? {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        let event = NSAppleEventDescriptor.appleEvent(withEventClass: fourCC(eventClass), eventID: fourCC(eventID),
                                                      targetDescriptor: target, returnID: -1, transactionID: 0)
        if let direct { event.setParam(direct, forKeyword: fourCC("----")) }
        for (k, v) in params { event.setParam(v, forKeyword: fourCC(k)) }
        let reply: NSAppleEventDescriptor
        do {
            reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: timeout)
        } catch let error as NSError {
            throw AppleEventError(status: error.code)
        }
        if let err = reply.paramDescriptor(forKeyword: fourCC("errn")), err.int32Value != 0 {
            throw AppleEventError(status: Int(err.int32Value))
        }
        return reply.paramDescriptor(forKeyword: fourCC("----"))
    }

    func get(_ spec: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor? {
        try send("core", "getd", direct: spec)
    }

    func set(_ spec: NSAppleEventDescriptor, to value: NSAppleEventDescriptor) throws {
        try send("core", "setd", direct: spec, params: ["data": value])
    }

    /// Asks macOS for permission to control the app, showing the consent prompt if needed. Blocks; call off the main thread.
    func requestPermission() -> AppleEventError? {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return .failed(-1) }
        let status = AEDeterminePermissionToAutomateTarget(desc, fourCC("****"), fourCC("****"), true)
        return status == noErr ? nil : AppleEventError(status: Int(status))
    }
}

extension NSAppleEventDescriptor {
    /// Items of a list descriptor (or the descriptor itself when it's a single value).
    var items: [NSAppleEventDescriptor] {
        guard descriptorType == fourCC("list") else { return [self] }
        guard numberOfItems > 0 else { return [] }
        return (1...numberOfItems).compactMap { atIndex($0) }
    }

    subscript(key: String) -> NSAppleEventDescriptor? { forKeyword(fourCC(key)) }

    var double: Double? {
        switch descriptorType {
        case fourCC("doub"), fourCC("sing"), fourCC("long"), fourCC("shor"), fourCC("comp"), fourCC("magn"): return doubleValue
        default: return coerce(toDescriptorType: fourCC("doub"))?.doubleValue
        }
    }

    var int: Int? { double.map { Int($0) } }
    var string: String? { descriptorType == fourCC("msng") ? nil : stringValue }
}
