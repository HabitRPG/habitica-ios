//
//  UIColorExtensionsTests.swift
//  HabiticaTests
//

import XCTest
import SwiftUI
@testable import Habitica

final class UIColorExtensionsTests: XCTestCase {
    private let accuracy: CGFloat = 0.0001

    private func rgba(_ color: UIColor, file: StaticString = #filePath, line: UInt = #line) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        XCTAssertTrue(color.getRed(&red, green: &green, blue: &blue, alpha: &alpha), "color not RGB convertible", file: file, line: line)
        return (red, green, blue, alpha)
    }

    private func assertColor(_ color: UIColor, _ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1,
                             file: StaticString = #filePath, line: UInt = #line) {
        let comps = rgba(color, file: file, line: line)
        XCTAssertEqual(comps.0, red, accuracy: accuracy, "red", file: file, line: line)
        XCTAssertEqual(comps.1, green, accuracy: accuracy, "green", file: file, line: line)
        XCTAssertEqual(comps.2, blue, accuracy: accuracy, "blue", file: file, line: line)
        XCTAssertEqual(comps.3, alpha, accuracy: accuracy, "alpha", file: file, line: line)
    }

    private func assertThrows(_ string: String, _ expected: UIColorInputError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try UIColor(rgba_throws: string), string, file: file, line: line) { error in
            XCTAssertEqual(error as? UIColorInputError, expected, string, file: file, line: line)
        }
    }

    // MARK: - Integer initializers

    func testHex3ExpandsEachNibble() {
        assertColor(UIColor(hex3: 0xF80), 1, 8.0 / 15, 0)
        assertColor(UIColor(hex3: 0x000), 0, 0, 0)
        assertColor(UIColor(hex3: 0xFFF, alpha: 0.5), 1, 1, 1, 0.5)
    }

    func testHex3IgnoresBitsAboveThreeNibbles() {
        assertColor(UIColor(hex3: 0xF123), 1.0 / 15, 2.0 / 15, 3.0 / 15)
    }

    func testHex4ReadsAlphaFromLastNibble() {
        assertColor(UIColor(hex4: 0x1230), 1.0 / 15, 2.0 / 15, 3.0 / 15, 0)
        assertColor(UIColor(hex4: 0xFFFF), 1, 1, 1, 1)
    }

    func testHex6() {
        assertColor(UIColor(hex6: 0xFF8000), 1, 128.0 / 255, 0)
        assertColor(UIColor(hex6: 0x0000FF, alpha: 0.25), 0, 0, 1, 0.25)
        assertColor(UIColor(hex6: 0xAB123456), 0x12 / 255.0, 0x34 / 255.0, 0x56 / 255.0)
    }

    func testHex8() {
        assertColor(UIColor(hex8: 0x11223344), 0x11 / 255.0, 0x22 / 255.0, 0x33 / 255.0, 0x44 / 255.0)
        assertColor(UIColor(hex8: 0xFFFFFF00), 1, 1, 1, 0)
    }

    // MARK: - String parsing

    func testParsesAllSupportedLengths() throws {
        assertColor(try UIColor(rgba_throws: "#F00"), 1, 0, 0)
        assertColor(try UIColor(rgba_throws: "#F008"), 1, 0, 0, 8.0 / 15)
        assertColor(try UIColor(rgba_throws: "#00FF00"), 0, 1, 0)
        assertColor(try UIColor(rgba_throws: "#0000FF80"), 0, 0, 1, 128.0 / 255)
    }

    func testParsingIsCaseInsensitive() throws {
        let lower = rgba(try UIColor(rgba_throws: "#abcdef"))
        let upper = rgba(try UIColor(rgba_throws: "#ABCDEF"))
        let mixed = rgba(try UIColor(rgba_throws: "#aBcDeF"))
        XCTAssertEqual(lower.0, 0xAB / 255.0, accuracy: accuracy)
        XCTAssertEqual(lower.2, 0xEF / 255.0, accuracy: accuracy)
        for other in [upper, mixed] {
            XCTAssertEqual(lower.0, other.0, accuracy: accuracy)
            XCTAssertEqual(lower.1, other.1, accuracy: accuracy)
            XCTAssertEqual(lower.2, other.2, accuracy: accuracy)
        }
    }

    func testLeadingZerosArePreserved() throws {
        assertColor(try UIColor(rgba_throws: "#000001"), 0, 0, 1.0 / 255)
        assertColor(try UIColor(rgba_throws: "#00000000"), 0, 0, 0, 0)
    }

    func testMissingHashThrows() {
        assertThrows("", .missingHashMarkAsPrefix)
        assertThrows("FF0000", .missingHashMarkAsPrefix)
        assertThrows(" #FF0000", .missingHashMarkAsPrefix)
    }

    func testUnscannableHexThrows() {
        assertThrows("#", .unableToScanHexValue)
        assertThrows("#GGG", .unableToScanHexValue)
        assertThrows("#zzzzzz", .unableToScanHexValue)
    }

    func testWrongLengthThrows() {
        for string in ["#1", "#12", "#12345", "#1234567", "#123456789", "#FFFFFFFFFFFFFFFFFFFF"] {
            assertThrows(string, .mismatchedHexStringLength)
        }
    }

    func testTrailingInvalidCharactersAreRejected() {
        assertThrows("#12G", .unableToScanHexValue)
        assertThrows("#FF00ZZ", .unableToScanHexValue)
        assertThrows("#0x1234", .unableToScanHexValue)
    }

    func testNonThrowingInitFallsBackToDefault() {
        assertColor(UIColor("#FF0000"), 1, 0, 0)
        assertColor(UIColor("not a color"), 0, 0, 0, 0)
        assertColor(UIColor("", defaultColor: .white), 1, 1, 1)
        assertColor(UIColor("#12345", defaultColor: UIColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.8)), 0.2, 0.4, 0.6, 0.8)
    }

    // MARK: - Formatting

    func testHexStringFormatsUppercaseWithOptionalAlpha() {
        let color = UIColor(red: 1, green: 0, blue: 0, alpha: 0.5)
        XCTAssertEqual(color.hexString(), "#FF00007F")
        XCTAssertEqual(color.hexString(false), "#FF0000")
        XCTAssertEqual(UIColor.white.hexString(), "#FFFFFFFF")
        XCTAssertEqual(UIColor(white: 0, alpha: 1).hexString(false), "#000000")
        XCTAssertEqual(UIColor.clear.hexString(), "#00000000")
    }

    func testHexStringRoundTripsEveryByteValue() throws {
        for value in UInt32(0)...255 {
            let expected = String(format: "#%02X%02X%02X%02X", value, 255 - value, value, value)
            let color = try UIColor(rgba_throws: expected)
            XCTAssertEqual(color.hexString(), expected)
        }
    }

    func testShortFormsExpandWhenFormatted() throws {
        XCTAssertEqual(try UIColor(rgba_throws: "#abc").hexString(), "#AABBCCFF")
        XCTAssertEqual(try UIColor(rgba_throws: "#abc8").hexString(), "#AABBCC88")
    }

    // MARK: - Task value colors

    private let taskValueCases: [(value: Float, bucket: Int)] = [
        (-Float.infinity, 0), (-Float.greatestFiniteMagnitude, 0), (-1000, 0), (Float(-20).nextDown, 0),
        (-20, 1), (-15, 1), (Float(-10).nextDown, 1),
        (-10, 2), (-5, 2), (Float(-1).nextDown, 2),
        (-1, 3), (0, 3), (-0.0, 3), (Float(1).nextDown, 3),
        (1, 4), (4.99, 4),
        (5, 5), (Float(10).nextDown, 5),
        (10, 6), (1000, 6), (Float.greatestFiniteMagnitude, 6), (Float.infinity, 6)
    ]

    private func assertBuckets(_ function: (Float) -> UIColor, _ expected: [UIColor], file: StaticString = #filePath, line: UInt = #line) {
        for testCase in taskValueCases {
            XCTAssertTrue(function(testCase.value) === expected[testCase.bucket],
                          "value \(testCase.value) should map to bucket \(testCase.bucket)", file: file, line: line)
        }
    }

    func testForTaskValue() {
        assertBuckets(UIColor.forTaskValue, [.maroon50, .red50, .orange50, .yellow50, .green50, .teal50, .blue50])
    }

    func testForTaskValueDark() {
        assertBuckets(UIColor.forTaskValueDark, [.maroon10, .red10, .orange10, .yellow10, .green10, .teal10, .blue10])
    }

    func testForTaskValueLight() {
        assertBuckets(UIColor.forTaskValueLight, [.maroon100, .red100, .orange100, .yellow100, .green100, .teal100, .blue100])
    }

    func testForTaskValueExtraLight() {
        assertBuckets(UIColor.forTaskValueExtraLight, [.maroon500, .red500, .orange500, .yellow500, .green500, .teal500, .blue500])
    }

    func testForTaskValueDarkestUsesRedForBothLowestBuckets() {
        // There is no maroon1, so the two lowest buckets share red1.
        assertBuckets(UIColor.forTaskValueDarkest, [.red1, .red1, .orange1, .yellow1, .green1, .teal1, .blue1])
    }

    func testNaNTaskValueFallsThroughToBlue() {
        XCTAssertTrue(UIColor.forTaskValue(.nan) === UIColor.blue50)
        XCTAssertTrue(UIColor.forTaskValueDark(.nan) === UIColor.blue10)
        XCTAssertTrue(UIColor.forTaskValueLight(.nan) === UIColor.blue100)
        XCTAssertTrue(UIColor.forTaskValueExtraLight(.nan) === UIColor.blue500)
        XCTAssertTrue(UIColor.forTaskValueDarkest(.nan) === UIColor.blue1)
    }

    // MARK: - Lighter / darker

    func testLighterAddsPercentageAndClampsAtOne() {
        let base = UIColor(red: 0.1, green: 0.5, blue: 0.9, alpha: 0.7)
        assertColor(base.lighter(), 0.4, 0.8, 1, 0.7)
        assertColor(base.lighter(by: 10), 0.2, 0.6, 1, 0.7)
        assertColor(base.lighter(by: -10), 0.2, 0.6, 1, 0.7)
        assertColor(base.lighter(by: 0), 0.1, 0.5, 0.9, 0.7)
    }

    func testDarkerSubtractsPercentage() {
        let base = UIColor(red: 0.5, green: 0.6, blue: 0.9, alpha: 0.7)
        assertColor(base.darker(), 0.2, 0.3, 0.6, 0.7)
        assertColor(base.darker(by: -10), 0.4, 0.5, 0.8, 0.7)
    }

    func testAdjustWorksOnGrayscaleColors() {
        assertColor(UIColor(white: 0.5, alpha: 1).lighter(by: 20), 0.7, 0.7, 0.7)
    }

    func testDarkerClampsAtZero() {
        assertColor(UIColor(red: 0.1, green: 0.2, blue: 0, alpha: 1).darker(), 0, 0, 0)
    }

    func testAdjustReturnsSelfForNonRGBColors() {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
        let pattern = UIColor(patternImage: image)
        XCTAssertTrue(pattern.lighter() === pattern)
        XCTAssertTrue(pattern.blend(with: .red, alpha: 0.5) === pattern)
        XCTAssertTrue(UIColor.red.blend(with: pattern, alpha: 0.5) === UIColor.red)
    }

    // MARK: - Brightness / contrast

    func testBrightnessUsesW3CWeights() {
        XCTAssertEqual(UIColor(red: 1, green: 0, blue: 0, alpha: 1).brightness, 0.299, accuracy: accuracy)
        XCTAssertEqual(UIColor(red: 0, green: 1, blue: 0, alpha: 1).brightness, 0.587, accuracy: accuracy)
        XCTAssertEqual(UIColor(red: 0, green: 0, blue: 1, alpha: 1).brightness, 0.114, accuracy: accuracy)
        XCTAssertEqual(UIColor(red: 1, green: 1, blue: 1, alpha: 1).brightness, 1, accuracy: accuracy)
    }

    func testBrightnessOfGrayscaleColorIsWhiteComponent() {
        XCTAssertEqual(UIColor(white: 0.3, alpha: 1).brightness, 0.3, accuracy: accuracy)
        XCTAssertEqual(UIColor(white: 0, alpha: 1).brightness, 0, accuracy: accuracy)
    }

    func testIsLightThreshold() {
        XCTAssertTrue(UIColor(white: 0.55, alpha: 1).isLight())
        XCTAssertFalse(UIColor(white: 0.549, alpha: 1).isLight())
        XCTAssertTrue(UIColor.white.isLight())
        XCTAssertFalse(UIColor(white: 0, alpha: 1).isLight())
        XCTAssertTrue(UIColor.yellow.isLight())
        XCTAssertFalse(UIColor.blue.isLight())
    }

    func testDifferenceSumsChannelDistances() {
        let red = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        let blue = UIColor(red: 0, green: 0, blue: 1, alpha: 1)
        XCTAssertEqual(red.difference(between: blue), 2, accuracy: accuracy)
        XCTAssertEqual(blue.difference(between: red), 2, accuracy: accuracy)
        XCTAssertEqual(red.difference(between: red), 0, accuracy: accuracy)
        XCTAssertEqual(UIColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)
            .difference(between: UIColor(red: 0.3, green: 0.3, blue: 0.3, alpha: 0)), 0.9, accuracy: accuracy)
    }

    func testDifferenceMixesGrayscaleAndRGB() {
        let rgbBlack = UIColor(red: 0, green: 0, blue: 0, alpha: 1)
        XCTAssertEqual(UIColor.white.difference(between: rgbBlack), 3, accuracy: accuracy)
        XCTAssertEqual(rgbBlack.difference(between: UIColor(white: 0.5, alpha: 1)), 1.5, accuracy: accuracy)
        XCTAssertEqual(UIColor(white: 1, alpha: 1).difference(between: UIColor(red: 1, green: 1, blue: 1, alpha: 1)), 0, accuracy: accuracy)
    }

    // MARK: - Blend

    func testBlendInterpolatesAllChannels() {
        let first = UIColor(red: 1, green: 0, blue: 0.2, alpha: 1)
        let second = UIColor(red: 0, green: 1, blue: 0.6, alpha: 0)
        assertColor(first.blend(with: second, alpha: 0), 1, 0, 0.2, 1)
        assertColor(first.blend(with: second, alpha: 1), 0, 1, 0.6, 0)
        assertColor(first.blend(with: second, alpha: 0.25), 0.75, 0.25, 0.3, 0.75)
    }

    func testBlendClampsAlpha() {
        let first = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        let second = UIColor(red: 0, green: 0, blue: 1, alpha: 1)
        assertColor(first.blend(with: second, alpha: -5), 1, 0, 0)
        assertColor(first.blend(with: second, alpha: 5), 0, 0, 1)
    }

    func testBlendWithGrayscale() {
        assertColor(UIColor(white: 0, alpha: 1).blend(with: .white, alpha: 0.5), 0.5, 0.5, 0.5)
    }

    // MARK: - Equality

    func testEqualityComparesRGBAcrossColorSpaces() {
        XCTAssertTrue(UIColor(white: 1, alpha: 1) == UIColor(red: 1, green: 1, blue: 1, alpha: 1))
        XCTAssertFalse(UIColor(red: 1, green: 0, blue: 0, alpha: 1) == UIColor(red: 1, green: 0, blue: 0, alpha: 0.5))
        XCTAssertTrue(try UIColor(rgba_throws: "#FF0000") == UIColor(red: 1, green: 0, blue: 0, alpha: 1))
    }

    func testOptionalEqualityTreatsNilAsClear() {
        let none: UIColor? = nil
        let clear: UIColor? = .clear
        let red: UIColor? = .red
        XCTAssertTrue(none == clear)
        XCTAssertTrue(none == none)
        XCTAssertFalse(none == red)
    }

    // MARK: - SwiftUI

    func testColorToUIColor() {
        assertColor(Color(red: 1, green: 0.5, blue: 0, opacity: 0.25).uiColor(), 1, 0.5, 0, 0.25)
    }
}
