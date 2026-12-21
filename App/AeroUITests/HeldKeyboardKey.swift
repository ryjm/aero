import ObjectiveC
import XCTest

/// `typeKey` sends a down/up pair with no hold. Use the XCTest runner's device
/// event API for one sustained HID press; never synthesize a series of taps.
@MainActor
func holdSpace(for duration: TimeInterval) throws {
    let device = XCUIDevice.shared
    let factory: AnyClass = try XCTUnwrap(NSClassFromString("XCDeviceEvent"))
    let makeEvent = NSSelectorFromString("deviceEventWithPage:usage:duration:")
    let sendEvent = NSSelectorFromString("performDeviceEvent:error:")
    let make = try XCTUnwrap(class_getClassMethod(factory, makeEvent))
    let send = try XCTUnwrap(class_getInstanceMethod(type(of: device), sendEvent))
    typealias Make = @convention(c) (AnyClass, Selector, UInt32, UInt32, Double) -> Unmanaged<AnyObject>
    typealias Send = @convention(c) (XCUIDevice, Selector, AnyObject, AutoreleasingUnsafeMutablePointer<NSError?>) -> Bool
    let space = unsafeBitCast(method_getImplementation(make), to: Make.self)(factory, makeEvent, 0x07, 0x2c, duration).takeUnretainedValue()
    var error: NSError?
    let delivered = unsafeBitCast(method_getImplementation(send), to: Send.self)(device, sendEvent, space, &error)
    if let error { throw error }
    XCTAssertTrue(delivered, "XCTest did not deliver the held space key")
}
