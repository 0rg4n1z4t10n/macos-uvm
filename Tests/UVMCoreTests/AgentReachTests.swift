import Foundation
@testable import UVMCore
import XCTest

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// The VMM's sockets owned by another user (NET=1 runs the VMM as root) fail at once, not after the 600 s wait.
final class AgentReachTests: XCTestCase {
    func testARefusedSocketStopsTheWait() {
        let denied = String(cString: strerror(EACCES))
        XCTAssertTrue(ExternalHandle.agentOutOfReach(UVMError("guest vsock not reachable: cannot connect to /tmp/x/connect: \(denied)")))
        XCTAssertFalse(ExternalHandle.agentOutOfReach(UVMError("guest vsock not reachable: cannot connect to /tmp/x/connect: \(String(cString: strerror(ENOENT)))")))
        XCTAssertFalse(ExternalHandle.agentOutOfReach(UVMError("guest shell not ready yet")))
    }
}
