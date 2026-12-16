import XCTest
@testable import BucksCore

final class LinksTests: XCTestCase {
    private func urls(_ s: String) -> [String] { Links.find(s).map { $0.url.absoluteString } }
    private func spans(_ s: String) -> [String] { Links.find(s).map { String(s[$0.range]) } }

    func testFindsWebLinks() {
        XCTAssertEqual(urls("look https://bucks.app/p/42 now"), ["https://bucks.app/p/42"])
        XCTAssertEqual(urls("http://a.com and www.b.in/x?y=1&z=2"), ["http://a.com", "https://www.b.in/x?y=1&z=2"])
    }

    func testLeavesPunctuationOut() {
        XCTAssertEqual(spans("(see www.a.com/x)."), ["www.a.com/x"])
        XCTAssertEqual(spans("read https://en.wikipedia.org/wiki/Foo_(bar), ok?"), ["https://en.wikipedia.org/wiki/Foo_(bar)"])
        XCTAssertEqual(spans("is it https://a.com?"), ["https://a.com"])
    }

    func testIgnoresPlainText() {
        XCTAssertEqual(urls("meet at 5.30, bucks.app is down, mail a@b.com"), [])
        XCTAssertEqual(urls("www. and https:// alone"), [])
        XCTAssertEqual(urls("javascript:alert(1)"), [])
    }

    func testAttributedMarksOnlyTheLink() {
        let a = Links.attributed("go www.a.com now", color: .blue)
        let linked = a.runs.filter { $0.link != nil }.map { String(a[$0.range].characters) }
        XCTAssertEqual(linked, ["www.a.com"])
    }
}
