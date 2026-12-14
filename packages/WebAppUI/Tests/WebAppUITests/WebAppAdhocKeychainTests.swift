import Foundation
import Security
import XCTest
@testable import WebAppUI

final class WebAppAdhocKeychainTests: XCTestCase {
    private var directoryURL: URL!

    override func setUpWithError() throws {
        self.directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("webapp-adhoc-keychain-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directoryURL = self.directoryURL {
            try? FileManager.default.removeItem(at: directoryURL)
        }
    }

    func testLocalStoreWriteCreateLookupAccountsAndRemove() throws {
        var legacyValues: [String: Data] = ["legacy-only": Data("legacy".utf8)]
        var legacyAddCalls = 0
        var legacyUpdateCalls = 0
        var legacyDataReads = 0

        let keychain = WebAppKeychain(
            copy: { query in
                let account = query[kSecAttrAccount as String] as? String
                if query[kSecReturnAttributes as String] as? Bool == true {
                    if let account {
                        return legacyValues[account] != nil ? (errSecSuccess, [kSecAttrAccount as String: account]) : (errSecItemNotFound, nil)
                    }
                    let items: [[String: Any]] = legacyValues.keys.map { [kSecAttrAccount as String: $0] }
                    return items.isEmpty ? (errSecItemNotFound, nil) : (errSecSuccess, items)
                }
                if query[kSecReturnData as String] as? Bool == true {
                    legacyDataReads += 1
                    if let account, let data = legacyValues[account] {
                        return (errSecSuccess, data)
                    }
                    return (errSecItemNotFound, nil)
                }
                if let account {
                    return legacyValues[account] != nil ? (errSecSuccess, nil) : (errSecItemNotFound, nil)
                }
                return (errSecItemNotFound, nil)
            },
            add: { _ in
                legacyAddCalls += 1
                return errSecSuccess
            },
            update: { _, _ in
                legacyUpdateCalls += 1
                return errSecSuccess
            },
            delete: { query in
                let account = query[kSecAttrAccount as String] as? String ?? ""
                return legacyValues.removeValue(forKey: account) != nil ? errSecSuccess : errSecItemNotFound
            },
            useAdhocLocalStore: true,
            localStoreDirectory: self.directoryURL.path
        )

        try keychain.write(Data("v1".utf8), service: "TMASecureStorage", account: "local-a")
        XCTAssertEqual(try keychain.read(service: "TMASecureStorage", account: "local-a"), Data("v1".utf8))
        XCTAssertEqual(keychain.lookup(service: "TMASecureStorage", account: "local-a"), true)
        XCTAssertEqual(legacyAddCalls, 0)
        XCTAssertEqual(legacyUpdateCalls, 0)
        XCTAssertEqual(legacyDataReads, 0)

        XCTAssertThrowsError(try keychain.create(Data("dup".utf8), service: "TMASecureStorage", account: "local-a")) { error in
            XCTAssertEqual(error as? WebAppKeychain.Failure, WebAppKeychain.Failure(status: errSecDuplicateItem))
        }
        try keychain.create(Data("v2".utf8), service: "TMASecureStorage", account: "local-a", allowDuplicate: true)
        XCTAssertEqual(try keychain.read(service: "TMASecureStorage", account: "local-a"), Data("v2".utf8))

        let accounts = Set(try keychain.accounts(service: "TMASecureStorage"))
        XCTAssertEqual(accounts, Set(["local-a", "legacy-only"]))

        XCTAssertEqual(try keychain.read(service: "TMASecureStorage", account: "legacy-only"), Data("legacy".utf8))
        XCTAssertEqual(legacyDataReads, 1)
        XCTAssertEqual(try keychain.read(service: "TMASecureStorage", account: "legacy-only"), Data("legacy".utf8))
        XCTAssertEqual(legacyDataReads, 1)

        try keychain.remove(service: "TMASecureStorage", account: "legacy-only")
        XCTAssertNil(try keychain.read(service: "TMASecureStorage", account: "legacy-only"))
        XCTAssertNil(legacyValues["legacy-only"])
    }
}
