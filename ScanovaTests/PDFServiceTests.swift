import XCTest
import PDFKit
@testable import Scanova

final class PDFServiceTests: XCTestCase {

    /// Builds a valid PDF with the given number of blank pages using PDFKit.
    private func makePDF(pageCount: Int) -> Data {
        let document = PDFDocument()
        for index in 0..<pageCount {
            document.insert(PDFPage(), at: index)
        }
        return document.dataRepresentation() ?? Data()
    }

    // MARK: - pageCount

    func testPageCountOfSinglePagePDF() {
        let pdf = makePDF(pageCount: 1)
        XCTAssertFalse(pdf.isEmpty)
        XCTAssertEqual(PDFService.pageCount(of: pdf), 1)
    }

    func testPageCountOfMultiPagePDF() {
        let pdf = makePDF(pageCount: 3)
        XCTAssertFalse(pdf.isEmpty)
        XCTAssertEqual(PDFService.pageCount(of: pdf), 3)
    }

    func testPageCountOfInvalidDataIsZero() {
        XCTAssertEqual(PDFService.pageCount(of: Data()), 0)
        XCTAssertEqual(PDFService.pageCount(of: Data("not a pdf".utf8)), 0)
    }

    // MARK: - merge

    func testMergeCombinesPageCounts() {
        let first = makePDF(pageCount: 2)
        let second = makePDF(pageCount: 3)

        let merged = PDFService.merge(pdfs: [first, second])

        XCTAssertNotNil(merged)
        XCTAssertEqual(PDFService.pageCount(of: merged ?? Data()), 5)
    }

    func testMergeSinglePDFKeepsPageCount() {
        let pdf = makePDF(pageCount: 2)

        let merged = PDFService.merge(pdfs: [pdf])

        XCTAssertNotNil(merged)
        XCTAssertEqual(PDFService.pageCount(of: merged ?? Data()), 2)
    }

    func testMergeEmptyListProducesNoPages() {
        // Either nil or an empty result is acceptable for no input.
        if let merged = PDFService.merge(pdfs: []) {
            XCTAssertEqual(PDFService.pageCount(of: merged), 0)
        }
    }

    // MARK: - split

    func testSplitReturnsOnePDFPerPage() {
        let pdf = makePDF(pageCount: 3)

        let parts = PDFService.split(pdf: pdf)

        XCTAssertEqual(parts.count, 3)
        for part in parts {
            XCTAssertFalse(part.isEmpty)
            XCTAssertEqual(PDFService.pageCount(of: part), 1)
        }
    }

    func testSplitSinglePagePDF() {
        let pdf = makePDF(pageCount: 1)

        let parts = PDFService.split(pdf: pdf)

        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(PDFService.pageCount(of: parts.first ?? Data()), 1)
    }

    func testSplitInvalidDataReturnsEmpty() {
        XCTAssertTrue(PDFService.split(pdf: Data()).isEmpty)
        XCTAssertTrue(PDFService.split(pdf: Data("not a pdf".utf8)).isEmpty)
    }

    // MARK: - round trip

    func testMergeThenSplitRoundTrip() {
        let first = makePDF(pageCount: 2)
        let second = makePDF(pageCount: 2)

        let merged = PDFService.merge(pdfs: [first, second])
        let parts = PDFService.split(pdf: merged ?? Data())

        XCTAssertEqual(parts.count, 4)
    }
}
