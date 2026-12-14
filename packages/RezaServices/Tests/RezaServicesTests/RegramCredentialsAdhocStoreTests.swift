import Foundation
import Security
import PasscodeCore
import XCTest
@testable import RezaServices

final class RegramCredentialsAdhocStoreTests: XCTestCase {
    private var directoryURL: URL!

    override func setUpWithError() throws {
        self.directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("reza-credentials-adhoc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directoryURL = self.directoryURL {
            try? FileManager.default.removeItem(at: directoryURL)
        }
    }

    func testWriteAndReadUseLocalStoreWithoutLegacyReads() throws {
        let localStore = AdhocLocalKeychainStore(directory: self.directoryURL.path)
        var legacyReadCalls = 0
        var legacyDeleteCalls = 0

        let first = RegramCredentials(
            service: "app.reza.macos.test.Reza.Services",
            localStore: localStore,
            legacyCopy: { _ in
                legacyReadCalls += 1
                return (errSecItemNotFound, nil)
            },
            legacyExists: { _ in errSecItemNotFound },
            legacyDelete: { _ in
                legacyDeleteCalls += 1
                return errSecItemNotFound
            }
        )

        try first.write("  sk-test-123  ", purpose: .translation)
        XCTAssertEqual(try first.read(purpose: .translation), "sk-test-123")
        XCTAssertEqual(legacyReadCalls, 0)
        XCTAssertEqual(legacyDeleteCalls, 0)

        let second = RegramCredentials(
            service: "app.reza.macos.test.Reza.Services",
            localStore: localStore,
            legacyCopy: { _ in
                legacyReadCalls += 1
                return (errSecItemNotFound, nil)
            },
            legacyExists: { _ in errSecItemNotFound }
        )
        XCTAssertEqual(try second.read(purpose: .translation), "sk-test-123")
        XCTAssertEqual(legacyReadCalls, 0)
    }

    func testMigratesLegacyCredentialOnceThenReadsLocallyAcrossInstances() throws {
        let localStore = AdhocLocalKeychainStore(directory: self.directoryURL.path)
        var legacyItems: [String: Data] = [
            "shared.summary": Data("sk-legacy-summary".utf8)
        ]
        var legacyReadCalls = 0
        var legacyExistsCalls = 0
        var legacyDeleteCalls = 0

        let first = RegramCredentials(
            service: "app.reza.macos.test.Reza.Services",
            localStore: localStore,
            legacyCopy: { query in
                legacyReadCalls += 1
                let account = query[kSecAttrAccount as String] as? String ?? ""
                if let value = legacyItems[account] {
                    return (errSecSuccess, value)
                }
                return (errSecItemNotFound, nil)
            },
            legacyExists: { query in
                legacyExistsCalls += 1
                let account = query[kSecAttrAccount as String] as? String ?? ""
                return legacyItems[account] != nil ? errSecSuccess : errSecItemNotFound
            },
            legacyDelete: { query in
                legacyDeleteCalls += 1
                let account = query[kSecAttrAccount as String] as? String ?? ""
                return legacyItems.removeValue(forKey: account) != nil ? errSecSuccess : errSecItemNotFound
            }
        )

        XCTAssertEqual(try first.read(purpose: .summary), "sk-legacy-summary")
        XCTAssertEqual(legacyExistsCalls, 1)
        XCTAssertEqual(legacyReadCalls, 1)

        let second = RegramCredentials(
            service: "app.reza.macos.test.Reza.Services",
            localStore: localStore,
            legacyCopy: { _ in
                legacyReadCalls += 1
                return (errSecItemNotFound, nil)
            },
            legacyExists: { _ in
                legacyExistsCalls += 1
                return errSecItemNotFound
            }
        )
        XCTAssertEqual(try second.read(purpose: .summary), "sk-legacy-summary")
        XCTAssertEqual(legacyExistsCalls, 1)
        XCTAssertEqual(legacyReadCalls, 1)

        try first.write("sk-updated-summary", purpose: .summary)
        XCTAssertEqual(legacyDeleteCalls, 1)
        XCTAssertNil(legacyItems["shared.summary"])
    }

    func testRemoveLegacyAccountDeletesLocalAndLegacyItems() throws {
        let localStore = AdhocLocalKeychainStore(directory: self.directoryURL.path)
        let service = "app.reza.macos.test.Reza.Services"
        XCTAssertTrue(localStore.write(Data("sk-old".utf8), service: service, account: "42.translation"))
        var legacyItems: [String: Data] = [
            "42.translation": Data("sk-old".utf8),
            "42.summary": Data("sk-old-summary".utf8)
        ]
        let credentials = RegramCredentials(
            service: service,
            localStore: localStore,
            legacyExists: { query in
                let account = query[kSecAttrAccount as String] as? String ?? ""
                return legacyItems[account] != nil ? errSecSuccess : errSecItemNotFound
            },
            legacyDelete: { query in
                let account = query[kSecAttrAccount as String] as? String ?? ""
                return legacyItems.removeValue(forKey: account) != nil ? errSecSuccess : errSecItemNotFound
            }
        )

        try credentials.removeLegacyAccount(42)
        XCTAssertEqual(localStore.read(service: service, account: "42.translation"), .notFound)
        XCTAssertTrue(legacyItems.isEmpty)
    }
}
