import XCTest
@testable import PhotoLibraryCore

/// `ScanManifest` must decide and order exactly like the linear search it
/// replaced. `Reference` is a frozen copy of that search.
final class ScanManifestTests: XCTestCase {
    private struct Reference {
        var photos: [PhotoRecord]

        func resolve(relativePath: String, fingerprint: FileFingerprint) -> RelinkDecision {
            let originals = photos.filter { $0.variantOf == nil }
            if let atPath = originals.first(where: { $0.relativePath == relativePath }) {
                return atPath.fingerprint == fingerprint ? .unchanged(atPath.photoID) : .contentChanged(atPath.photoID)
            }
            let matches = originals.filter { $0.fingerprint == fingerprint }
            switch matches.count {
            case 0: return .new
            case 1: return .moved(matches[0].photoID, previousRelativePath: matches[0].relativePath)
            default: return .ambiguous(matches.map(\.photoID).sorted { $0.description < $1.description })
            }
        }

        mutating func upsert(_ record: PhotoRecord) {
            if let index = photos.firstIndex(where: { $0.photoID == record.photoID }) {
                photos[index] = record
            } else {
                photos.append(record)
            }
            photos.sort { $0.relativePath < $1.relativePath }
        }
    }

    /// Runs one file through both, the way the scan loop does.
    @discardableResult
    private func scan(
        _ path: String, _ fingerprint: FileFingerprint, newID: PhotoID = PhotoID(),
        _ manifest: ScanManifest, _ reference: inout Reference, _ label: String
    ) -> RelinkDecision {
        let expected = reference.resolve(relativePath: path, fingerprint: fingerprint)
        let decision = manifest.resolve(relativePath: path, fingerprint: fingerprint)
        XCTAssertEqual(decision, expected, label)
        let id: PhotoID
        switch expected {
        case .unchanged(let known), .contentChanged(let known), .moved(let known, _): id = known
        case .ambiguous, .new: id = newID
        }
        upsert(.stub(photoID: id, relativePath: path, fingerprint: fingerprint), manifest, &reference, label)
        return expected
    }

    private func upsert(
        _ record: PhotoRecord, _ manifest: ScanManifest, _ reference: inout Reference, _ label: String
    ) {
        XCTAssertEqual(
            manifest.record(for: record.photoID),
            reference.photos.first { $0.photoID == record.photoID }, label
        )
        reference.upsert(record)
        manifest.upsert(record)
        let photos = manifest.manifest.photos
        XCTAssertEqual(photos, reference.photos, label)
        // `==` accepts another Unicode form of a path; the written file must not differ.
        XCTAssertTrue(
            photos.map { Array($0.relativePath.utf8) } == reference.photos.map { Array($0.relativePath.utf8) }, label
        )
    }

    func testRandomScansMatchTheLinearSearch() {
        // Case differs, and the same name in composed and decomposed form.
        let paths = (0..<24).map { "set\($0 % 3)/IMG-\($0).ARW" }
            + ["set0/img-0.arw", "SET0/IMG-0.ARW", "caf\u{E9}/a.arw", "cafe\u{301}/a.arw", "cafe/a.arw",
               "z\u{323}\u{307}.arw", "z\u{307}\u{323}.arw", "", "照片/一.arw", "📷.arw"]
        let fingerprints = (0..<14).map { FileFingerprint.stub("f\($0)") }
            + [.stub("F0"), .stub("f0", size: 1), .stub("f0", size: 2)]
        var kinds: [String: Int] = [:]
        for seed in 0..<600 {
            var random = SeededGenerator(state: UInt64(seed))
            var records: [PhotoRecord] = []
            for _ in 0..<Int.random(in: 0...30, using: &random) {
                // Some loaded manifests are damaged: repeated IDs and repeated paths.
                let repeatsID = seed % 4 == 0 && Int.random(in: 0..<6, using: &random) == 0
                let isCopy = Int.random(in: 0..<4, using: &random) == 0
                let source = records.randomElement(using: &random)
                records.append(.stub(
                    photoID: repeatsID ? source?.photoID ?? random.photoID() : random.photoID(),
                    relativePath: isCopy ? source?.relativePath ?? "" : paths.randomElement(using: &random)!,
                    fingerprint: isCopy ? source?.fingerprint ?? .stub("f0") : fingerprints.randomElement(using: &random)!,
                    variantOf: isCopy ? source?.photoID : nil
                ))
            }
            if seed % 3 == 0 { records.sort { $0.relativePath < $1.relativePath } }
            var reference = Reference(photos: records)
            let manifest = ScanManifest(LibraryManifest(photos: records))
            for step in 0..<60 {
                let path = paths.randomElement(using: &random)!
                let fingerprint = fingerprints.randomElement(using: &random)!
                let label = "seed \(seed) step \(step)"
                if step % 10 == 9 {
                    // Not something a scan does, but `upsert` accepts any record.
                    let known = reference.photos.randomElement(using: &random)
                    upsert(.stub(
                        photoID: known?.photoID ?? random.photoID(), relativePath: path, fingerprint: fingerprint,
                        variantOf: Bool.random(using: &random) ? random.photoID() : nil
                    ), manifest, &reference, label)
                } else {
                    let decision = scan(path, fingerprint, newID: random.photoID(), manifest, &reference, label)
                    kinds[String("\(decision)".prefix { $0 != "(" }), default: 0] += 1
                }
                if (testRun?.failureCount ?? 0) > 0 { return }
            }
        }
        for kind in ["unchanged", "contentChanged", "moved", "ambiguous", "new"] {
            XCTAssertGreaterThan(kinds[kind] ?? 0, 300, kind)
        }
    }

    func testCopiedFileTakesOverTheIdentityUntilItsOriginalIsSeenAgain() {
        // Current behavior, kept on purpose: the copy is scanned first and gets
        // the known identity, so the file at the old path becomes the new one.
        let id = PhotoID()
        let records = [PhotoRecord.stub(photoID: id, relativePath: "b.arw", fingerprint: .stub("same"))]
        var reference = Reference(photos: records)
        let manifest = ScanManifest(LibraryManifest(photos: records))
        XCTAssertEqual(
            scan("a.arw", .stub("same"), manifest, &reference, "copy"), .moved(id, previousRelativePath: "b.arw")
        )
        XCTAssertEqual(
            scan("b.arw", .stub("same"), manifest, &reference, "original"), .moved(id, previousRelativePath: "a.arw")
        )
        XCTAssertEqual(manifest.manifest.photos.map(\.relativePath), ["b.arw"])
    }

    func testRecordsChangedDuringTheScanAreMatchedByTheirNewState() {
        let first = PhotoID(), second = PhotoID(), copy = PhotoID()
        let records: [PhotoRecord] = [
            .stub(photoID: second, relativePath: "b.arw", fingerprint: .stub("two")),
            .stub(photoID: copy, relativePath: "a.arw", fingerprint: .stub("one"), variantOf: first),
            .stub(photoID: first, relativePath: "a.arw", fingerprint: .stub("one"))
        ]
        var reference = Reference(photos: records)
        let manifest = ScanManifest(LibraryManifest(photos: records))
        // The virtual copy sits first at the path but never supplies the identity.
        XCTAssertEqual(scan("a.arw", .stub("new bytes"), manifest, &reference, "edited"), .contentChanged(first))
        // Only the virtual copy still has the old content.
        XCTAssertEqual(scan("c.arw", .stub("one"), manifest, &reference, "old bytes"), .new)
        XCTAssertEqual(
            scan("d.arw", .stub("new bytes"), manifest, &reference, "moved"), .moved(first, previousRelativePath: "a.arw")
        )
        XCTAssertEqual(scan("a.arw", .stub("two"), manifest, &reference, "path freed"),
                       .moved(second, previousRelativePath: "b.arw"))
        // A path compares equal in either Unicode form, but not in another case.
        XCTAssertEqual(scan("\u{E9}.arw", .stub("accent"), manifest, &reference, "composed"), .new)
        guard case .unchanged = scan("e\u{301}.arw", .stub("accent"), manifest, &reference, "decomposed") else {
            return XCTFail("the same path in another Unicode form is the same photo")
        }
        guard case .moved = scan("E\u{301}.arw", .stub("accent"), manifest, &reference, "case") else {
            return XCTFail("another case is another path")
        }
    }

    func testManifestStaysAsLoadedUntilAFileIsRecorded() {
        let records: [PhotoRecord] = ["b", "a", "c"].map { .stub(relativePath: $0, fingerprint: .stub($0)) }
        let manifest = ScanManifest(LibraryManifest(photos: records))
        XCTAssertEqual(manifest.resolve(relativePath: "a", fingerprint: .stub("a")), .unchanged(records[1].photoID))
        XCTAssertEqual(manifest.manifest.photos, records)
    }

    // MARK: - Photos that only the index knows

    func testRecoveredPhotosAreMatchedByContentAndNeverBeforeTheManifest() {
        let known = PhotoID(), first = PhotoID(), second = PhotoID(), third = PhotoID()
        let manifest = ScanManifest(
            LibraryManifest(photos: [.stub(photoID: known, relativePath: "known", fingerprint: .stub("k"))]),
            recovered: [
                .stub(photoID: first, relativePath: "first", fingerprint: .stub("k")),
                .stub(photoID: second, relativePath: "second", fingerprint: .stub("s")),
                .stub(photoID: third, relativePath: "third", fingerprint: .stub("s"))
            ]
        )
        for _ in 0..<2 {
            XCTAssertEqual(manifest.resolve(relativePath: "known", fingerprint: .stub("s")), .contentChanged(known))
            XCTAssertEqual(manifest.resolve(relativePath: "first", fingerprint: .stub("k")), .unchanged(first))
            XCTAssertEqual(
                manifest.resolve(relativePath: "elsewhere", fingerprint: .stub("k")), ambiguous(known, first)
            )
            XCTAssertEqual(manifest.resolve(relativePath: "second", fingerprint: .stub("other")), .new)
            XCTAssertEqual(
                manifest.resolve(relativePath: "copy", fingerprint: .stub("s")),
                ambiguous(second, third)
            )
            manifest.upsert(.stub(photoID: known, relativePath: "known", fingerprint: .stub("k")))
        }

        // One of two files with the same content is found. The other one is
        // still itself at its own path, and nobody's anywhere else.
        manifest.upsert(.stub(photoID: second, relativePath: "second", fingerprint: .stub("s")))
        XCTAssertEqual(manifest.resolve(relativePath: "third", fingerprint: .stub("s")), .unchanged(third))
        XCTAssertEqual(manifest.resolve(relativePath: "renamed", fingerprint: .stub("s")), ambiguous(second, third))
    }

    private func ambiguous(_ ids: PhotoID...) -> RelinkDecision {
        .ambiguous(ids.sorted { $0.description < $1.description })
    }

    func testAnUnclearCopyDoesNotLendItsIDToTheNextOne() {
        let first = PhotoID(), second = PhotoID(), copy = PhotoID()
        let records: [PhotoRecord] = [
            .stub(photoID: first, relativePath: "x", fingerprint: .stub("s")),
            .stub(photoID: second, relativePath: "y", fingerprint: .stub("s"))
        ]
        // The same outcome as when the manifest knows both photos.
        for manifest in [
            ScanManifest(LibraryManifest(), recovered: records), ScanManifest(LibraryManifest(photos: records))
        ] {
            XCTAssertEqual(manifest.resolve(relativePath: "a", fingerprint: .stub("s")), ambiguous(first, second))
            manifest.upsert(.stub(photoID: copy, relativePath: "a", fingerprint: .stub("s")))
            XCTAssertEqual(
                manifest.resolve(relativePath: "a2", fingerprint: .stub("s")), ambiguous(first, second, copy)
            )
        }
    }

    func testOnlyACompleteScanRecordsRecoveredPhotosItDidNotFind() {
        let missing = PhotoRecord.stub(relativePath: "a", fingerprint: .stub("a"))
        let replaced = PhotoRecord.stub(relativePath: "b", fingerprint: .stub("b"))
        let found = PhotoRecord.stub(relativePath: "b", fingerprint: .stub("new"))
        let manifest = ScanManifest(LibraryManifest(), recovered: [replaced, missing])
        manifest.upsert(found)
        XCTAssertEqual(manifest.manifest.photos, [found])
        XCTAssertEqual(manifest.manifestAfterCompleteScan.photos, [missing, found])
    }
}
