import XCTest
@testable import GreenScreenMail

@MainActor
final class AutoSaveRecipientsTests: XCTestCase {
    private let tag = UUID().uuidString.prefix(8).lowercased()
    private var book: AddressBookStore!
    override func setUp() { book = AddressBookStore() }
    override func tearDown() {
        for c in book.contacts where c.email.contains(tag) { book.delete(c) }
    }

    func testAddsOnlyNewRecipientsAndKeepsSavedNames() {
        let known = "known-\(tag)@example.com", fresh = "fresh-\(tag)@example.com"
        book.add(name: "My Name For Them", email: known)
        let n = book.addRecipients(["\"Their Own Name\" <\(known)>", "Fresh Person <\(fresh)>", "me-\(tag)@example.com"],
                                   excluding: "ME-\(tag)@example.com")
        XCTAssertEqual(n, 1, "only the new address; never yourself")
        XCTAssertEqual(book.contacts.first { $0.email == known }?.name, "My Name For Them", "saved name untouched")
        XCTAssertEqual(book.contacts.first { $0.email == fresh }?.name, "Fresh Person")
        XCTAssertFalse(book.contacts.contains { $0.email == "me-\(tag)@example.com" })
    }

    func testBadAddressesIgnoredAndDefaultIsOn() {
        XCTAssertEqual(book.addRecipients(["not an address", ""]), 0)
        let d = UserDefaults.standard, k = AddressBookStore.autoSaveSentKey, saved = d.object(forKey: k)
        defer { d.set(saved, forKey: k) }
        d.removeObject(forKey: k); XCTAssertTrue(AddressBookStore.autoSaveSent)
        d.set(false, forKey: k); XCTAssertFalse(AddressBookStore.autoSaveSent)
    }
}
