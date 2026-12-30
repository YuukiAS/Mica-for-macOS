import Foundation
import XCTest
@testable import MicaBackend

final class ZipArchiveEditorTests: XCTestCase {
    // Raw DEFLATE of 8 KiB or 64 KiB of zeros, level 9, Z_FULL_FLUSH.
    // Repeat independent blocks without ever allocating the oversized output.
    private let small = "7MEBDQAAAMKg909tDjegAAAAAAAAAIB3AwAA//8="
    private let large = "7MEBAQAAAICQ/q/uCAoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABqAAAA//8="

    private func archive(
        name: String = "part.xml", block: String, copies: Int, size: Int, crc: UInt32, padding: Int = 0
    ) throws -> URL {
        let bytes = try XCTUnwrap(Data(base64Encoded: block))
        var payload = Data()
        for _ in 0..<copies { payload.append(bytes) }
        payload.append(contentsOf: [3, 0]) // Final empty DEFLATE block.
        payload.append(Data(count: padding))

        var zip = Data()
        func word<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { zip.append(contentsOf: $0) }
        }
        func header() {
            word(UInt16(20)) // Version needed
            word(UInt16(0)) // Flags
            word(UInt16(8)) // DEFLATE
            word(UInt32(0x0021_0000)) // DOS date and time
            word(crc)
            word(UInt32(payload.count))
            word(UInt32(size))
            word(UInt16(name.utf8.count))
            word(UInt16(0)) // No extra fields
        }
        word(UInt32(0x0403_4b50))
        header()
        zip.append(contentsOf: name.utf8)
        zip.append(payload)
        let offset = zip.count
        word(UInt32(0x0201_4b50))
        word(UInt16(20))
        header()
        zip.append(Data(count: 14)) // No comment, attributes or offset
        zip.append(contentsOf: name.utf8)
        let length = zip.count - offset
        word(UInt32(0x0605_4b50))
        word(UInt32(0))
        word(UInt16(1))
        word(UInt16(1))
        word(UInt32(length))
        word(UInt32(offset))
        word(UInt16(0))

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        try zip.write(to: url, options: .withoutOverwriting)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testDeflatedPartsRoundTripAtSmallEntryAllowance() throws {
        for name in ["word/document.xml", "ppt/slides/slide1.xml", "xl/sharedStrings.xml", "config.txt"] {
            let url = try archive(name: name, block: large, copies: 16, size: 1 << 20, crc: 0xa738ea1c)
            let opened = try ZipArchiveEditor.open(url)
            XCTAssertEqual(try ZipArchiveEditor.readEntry(named: name, from: opened), Data(count: 1 << 20))
            let edit = Data("<part/>".utf8)
            try ZipArchiveEditor.replaceEntry(named: name, with: edit, in: opened, createBackup: false)
            XCTAssertEqual(try ZipArchiveEditor.readEntry(named: name, from: ZipArchiveEditor.open(url)), edit)
        }
    }

    func testEntryAbove32MiBIsRejectedEvenAtModerateRatio() throws {
        let url = try archive(block: small, copies: 4097, size: 4097 * 8192, crc: 0xda5ac022)
        let opened = try ZipArchiveEditor.open(url)
        XCTAssertThrowsError(try ZipArchiveEditor.readEntry(named: "part.xml", from: opened)) { error in
            guard case ZipArchiveEditor.Error.entryTooLarge = error else { return XCTFail("\(error)") }
        }
    }

    func testExcessiveExpansionIsRejectedBeforeInflation() throws {
        let url = try archive(block: large, copies: 17, size: 17 * 65536, crc: 0xe41f7b70)
        let opened = try ZipArchiveEditor.open(url)
        XCTAssertThrowsError(try ZipArchiveEditor.readEntry(named: "part.xml", from: opened)) { error in
            guard case ZipArchiveEditor.Error.excessiveExpansion = error else { return XCTFail("\(error)") }
        }
    }

    func testPaddingCannotBypassStreamingRatioCheck() throws {
        let url = try archive(block: large, copies: 17, size: 17 * 65536, crc: 0xe41f7b70, padding: 4096)
        let opened = try ZipArchiveEditor.open(url)
        XCTAssertThrowsError(try ZipArchiveEditor.readEntry(named: "part.xml", from: opened)) { error in
            guard case ZipArchiveEditor.Error.excessiveExpansion = error else { return XCTFail("\(error)") }
        }
    }

    func testFalseSizesFailEvenWithMatchingCRC() throws {
        for size in [0, 65536, 131073] {
            let url = try archive(block: large, copies: 2, size: size, crc: 0x7ee8cdcd)
            let opened = try ZipArchiveEditor.open(url)
            XCTAssertThrowsError(try ZipArchiveEditor.readEntry(named: "part.xml", from: opened)) { error in
                guard case ZipArchiveEditor.Error.corruptEntry = error else { return XCTFail("\(error)") }
            }
        }
    }
}
