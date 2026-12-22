import XCTest
@testable import RoadRiskAtlas

/// The About the Model screen is written for first-time users, so its copy must stay plain.
final class AboutModelTests: XCTestCase {
    private static let jargon = [
        "ROC", "AUC", "F1", "Precision", "Recall", "ResNet", "CatBoost", "KABCO", "CASENUM",
        "log-loss", "Log-loss", "baseline", "RS_198", "SP.POP", "GeoJSON", "embedding", "permutation",
    ]

    private var aboutKeys: [String] {
        Strings.table.keys.filter { $0.hasPrefix("about.") }.sorted()
    }

    func testAboutCopyIsPlainLanguageInBothLanguages() {
        XCTAssertGreaterThanOrEqual(aboutKeys.count, 20)
        for key in aboutKeys {
            guard let (ar, en) = Strings.table[key] else { return XCTFail("missing \(key)") }
            XCTAssertFalse(ar.isEmpty, key)
            XCTAssertFalse(en.isEmpty, key)
            for term in Self.jargon {
                XCTAssertFalse(ar.contains(term), "\(key) (ar) uses “\(term)”")
                XCTAssertFalse(en.contains(term), "\(key) (en) uses “\(term)”")
            }
        }
    }

    func testArabicAndEnglishTakeTheSameValues() throws {
        let placeholder = try NSRegularExpression(pattern: "%(\\d\\$)?(@|ld)")
        func count(_ s: String) -> Int {
            placeholder.numberOfMatches(in: s, range: NSRange(s.startIndex..., in: s))
        }
        for key in aboutKeys {
            let (ar, en) = Strings.table[key]!
            XCTAssertEqual(count(ar), count(en), key)
        }
    }

    func testPeopleCountsReadAsRoundThousands() {
        XCTAssertEqual(ModelScreen.people(513_431), "513,000")
        XCTAssertEqual(ModelScreen.people(121_431), "121,000")
        XCTAssertEqual(ModelScreen.people(60_700), "61,000")
    }

    func testOldTechnicalSectionsAreGone() {
        for key in ["model.target", "model.network.detail", "model.split.stop", "model.gates.passed",
                    "metrics.fatalAUC", "model.feat.note"] {
            XCTAssertNil(Strings.table[key], key)
        }
    }
}
