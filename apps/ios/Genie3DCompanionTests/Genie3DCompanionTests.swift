import XCTest
@testable import Genie3DCompanion

final class Genie3DCompanionTests: XCTestCase {
    func testCaptureModeRawValues() {
        XCTAssertEqual(CaptureMode.manual.rawValue, "manual")
        XCTAssertEqual(CaptureMode.orbitScan.rawValue, "orbit_scan")
        XCTAssertEqual(CaptureMode.turntable.rawValue, "turntable")
    }

    func testCameraIntrinsicsInit() {
        let intrinsics = CameraIntrinsics(fx: 1000.0, fy: 1000.0, cx: 500.0, cy: 500.0)
        XCTAssertEqual(intrinsics.focalLengthX, 1000.0)
        XCTAssertEqual(intrinsics.focalLengthY, 1000.0)
        XCTAssertEqual(intrinsics.principalPointX, 500.0)
        XCTAssertEqual(intrinsics.principalPointY, 500.0)
    }
}
