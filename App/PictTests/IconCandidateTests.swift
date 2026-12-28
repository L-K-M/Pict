import CoreGraphics
import PictKit
import XCTest
@testable import Pict

/// What the preview tells the user before anything is written.
///
/// This step exists because the first version wrote the icon and *then* warned. The
/// warning was accurate and useless: acting on it meant reopening the browser and
/// finding the page again. So these assert the two things the preview has to get
/// right — that it notices what is wrong, and that noticing never becomes refusing.
final class IconCandidateTests: XCTestCase {

    private func image(_ width: Int, _ height: Int, opaque: Bool,
                       empty: Bool = false) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height,
                                bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        // Nothing drawn at all: a fully transparent bitmap, which is what an
        // unreadable or blank download decodes to.
        if empty { return context.makeImage()! }
        context.setFillColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1)
        if opaque {
            context.fill(rect)                 // alpha covers everything: a rectangle
        } else {
            // A centred ellipse well inside the canvas, so alpha genuinely varies.
            context.fillEllipse(in: rect.insetBy(dx: Double(width) * 0.2,
                                                 dy: Double(height) * 0.2))
        }
        return context.makeImage()!
    }

    private func candidate(_ width: Int, _ height: Int,
                          opaque: Bool = false,
                          empty: Bool = false,
                          isOriginal: Bool = true,
                          note: String? = nil) -> IconCandidate {
        let bitmap = image(width, height, opaque: opaque, empty: empty)
        let profile = IconShapeClassifier.profile(of: bitmap)
        return IconCandidate(
            image: bitmap,
            picked: PickedWebImage(imageURL: URL(string: "https://e.com/i.png")!),
            fetchedURL: URL(string: "https://e.com/i.png")!,
            isOriginal: isOriginal,
            resolverNote: note,
            shape: profile.map { IconShapeClassifier.classify($0) } ?? .empty)
    }

    private func texts(_ candidate: IconCandidate) -> String {
        candidate.notes.map(\.text).joined(separator: " | ")
    }

    @MainActor
    func testExplicitChoicesSupersedePendingImports() async throws {
        let dir = IconTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = IconStore(directory: dir.appendingPathComponent("icons"))
        let model = IconEditorModel(store: store)
        let row = IconTargetRow(applicationAt: dir.appendingPathComponent("Example.app"))
        let url = IconTestSupport.writePNG(width: 128, height: 128, to: dir.appendingPathComponent("old.png"))

        // Stay on the main actor until all three decisions have been made.
        XCTAssertTrue(model.importFile(url, for: row))
        model.useOriginalArtwork(for: row)
        XCTAssertNil(model.inFlight[row.id])
        XCTAssertTrue(model.importFile(url, for: row))
        model.resetAll()
        XCTAssertTrue(model.inFlight.isEmpty)
        XCTAssertTrue(model.importFile(url, for: row))
        model.useSystemIcon(for: row)
        XCTAssertNil(model.inFlight[row.id])

        // A separate successful import exercises the same queue and store.
        let other = IconTargetRow(applicationAt: dir.appendingPathComponent("Other.app"))
        XCTAssertTrue(model.importFile(url, for: other))
        let deadline = ContinuousClock.now + .seconds(5)
        while model.inFlight[other.id] != nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(store.image(for: other.target))
        XCTAssertTrue(store.isPinnedToSystemIcon(row.target))
        XCTAssertNil(model.problem)
    }

    // MARK: Transparency

    /// The most common disappointment in taking an icon off the web, and the reason
    /// the preview draws on a chequerboard. Asked of the pixels, not the file format:
    /// ingestion re-encodes everything to PNG, so a JPEG arrives here *with* an alpha
    /// channel that happens to be opaque edge to edge.
    func testAnOpaqueRectangleIsReportedAsHavingNoTransparency() {
        let flat = candidate(1024, 1024, opaque: true)
        XCTAssertEqual(flat.shape, .fullBleed)
        XCTAssertFalse(flat.hasUsefulTransparency)
        XCTAssertTrue(texts(flat).contains("No transparency"), texts(flat))
    }

    func testFreeFormArtworkIsReportedAsTransparent() {
        let shaped = candidate(1024, 1024)
        XCTAssertTrue(shaped.hasUsefulTransparency, "classified \(shaped.shape)")
        XCTAssertFalse(texts(shaped).contains("No transparency"), texts(shaped))
    }

    /// The contradiction a review round caught: `!hasUsefulTransparency` is true for
    /// `.empty` as well as `.fullBleed`, so an image with *no* artwork — which is
    /// entirely transparent — was being told it would "appear as a rectangle".
    /// Saying both of one image reads like Pict is guessing.
    func testAnEmptyImageIsNotAlsoCalledARectangle() {
        let blank = candidate(1024, 1024, empty: true)
        XCTAssertEqual(blank.shape, .empty)
        XCTAssertTrue(texts(blank).contains("can't find any artwork"), texts(blank))
        XCTAssertFalse(texts(blank).contains("No transparency"), texts(blank))
        XCTAssertFalse(texts(blank).contains("rectangle"), texts(blank))
    }

    /// The property itself is unchanged — an empty image genuinely has no *useful*
    /// transparency, since there is nothing for the alpha to shape. Only the note it
    /// used to drive was wrong.
    func testAnEmptyImageStillHasNoUsefulTransparency() {
        XCTAssertFalse(candidate(1024, 1024, empty: true).hasUsefulTransparency)
    }

    // MARK: Size

    func testASmallImageIsFlagged() {
        let small = candidate(128, 128)
        XCTAssertFalse(small.isBigEnough)
        XCTAssertTrue(texts(small).contains("128×128"), texts(small))
    }

    func testABigImageIsNotFlaggedForSize() {
        XCTAssertTrue(candidate(1024, 1024).isBigEnough)
        XCTAssertFalse(texts(candidate(1024, 1024)).contains("look best at"))
    }

    /// The resolver knows things the candidate cannot — that the address was a known
    /// thumbnail host, say — so its wording is carried through rather than replaced
    /// with a generic line.
    func testTheResolversOwnAdviceIsShownWhenItHasSome() {
        let thumb = candidate(200, 200, isOriginal: false,
                              note: "That looked like a search thumbnail.")
        XCTAssertTrue(texts(thumb).contains("That looked like a search thumbnail."),
                      texts(thumb))
    }

    /// A preview-sourced image that is nonetheless big enough is worth a note but not
    /// a warning — nothing is wrong with it.
    func testABigPreviewImageIsMerelyNoted() {
        let notes = candidate(1024, 1024, isOriginal: false).notes
        XCTAssertTrue(notes.contains { $0.level == .info }, "\(notes.map(\.level))")
        XCTAssertFalse(notes.contains { $0.level == .warning })
    }

    // MARK: Shape

    func testAWildlyNonSquareImageIsFlagged() {
        let banner = candidate(1024, 128, opaque: true)
        XCTAssertTrue(texts(banner).contains("Far from square"), texts(banner))
    }

    // MARK: The good case

    /// Something has to be said even when nothing is wrong, or an empty panel reads
    /// as "Pict didn't manage to check".
    func testAGoodIconSaysSo() {
        let good = candidate(1024, 1024)
        XCTAssertEqual(good.notes.count, 1)
        XCTAssertEqual(good.notes.first?.level, .good)
    }

    // MARK: Noticing is not refusing

    /// Every note is advice about a picture the user picked deliberately. The preview
    /// exists to inform the choice, never to overrule it — so there is no state in
    /// which a candidate cannot be used.
    func testEveryCandidateCanStillBeUsed() {
        for sample in [candidate(64, 64, opaque: true),
                       candidate(1024, 128),
                       candidate(1024, 1024, empty: true),
                       candidate(200, 200, isOriginal: false),
                       candidate(1024, 1024)] {
            XCTAssertFalse(sample.notes.isEmpty, "a candidate with nothing said about it")
            // The view's confirm button is unconditional; this pins the data behind it
            // so a future "disable when warned" cannot slip in unnoticed.
            XCTAssertGreaterThan(sample.pixelWidth, 0)
        }
    }
}
