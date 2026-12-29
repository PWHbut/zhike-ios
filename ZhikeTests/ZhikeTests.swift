import XCTest
@testable import Zhike

final class ZhikeTests: XCTestCase {
    func testMockDataLoads() async throws {
        let service = MockAcademicService()
        let courses = try await service.fetchCourses()
        XCTAssertFalse(courses.isEmpty)
        XCTAssertTrue(courses.allSatisfy { (1...7).contains($0.weekday) })
    }

    func testKeychainRoundTrip() {
        KeychainStore.save(username: "test-user", password: "test-pass")
        XCTAssertEqual(KeychainStore.load()?.username, "test-user")
        KeychainStore.clear()
        XCTAssertNil(KeychainStore.load())
    }
}
