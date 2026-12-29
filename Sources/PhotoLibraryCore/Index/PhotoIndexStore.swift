import Foundation
import RawProcessingCore

/// The Mac-local, rebuildable index.
///
/// Spec §8.3: everything here is a cache of what the SSD already knows. Deleting
/// `library.sqlite` must cost the user nothing but a rescan, which is why no
/// column in this schema is authoritative — `library.json` and the sidecars are.
///
/// A lock-guarded class rather than an actor: every method is a short
/// synchronous SQLite call, and making callers `await` each row would push
/// suspension points into the middle of scan batches for no benefit.
public final class PhotoIndexStore: @unchecked Sendable {
    public static let schemaVersion = 9

    private let database: SQLiteDatabase
    /// Recursive because `transaction` re-enters through `upsertPhoto`.
    private let lock = NSRecursiveLock()
    public let databaseURL: URL
    /// Test seam: when set, receives the exact row count the immediate-child
    /// SQL query in `childDirectories` returned — the SQL/Swift boundary
    /// cardinality — so a test can assert it's bounded by the number of
    /// immediate children, not by however many distinct descendant
    /// directories exist under `parent`.
    private let childDirectoriesRawRowCountHook: ((Int) -> Void)?
    /// Test seam: receives every row query `page` runs, so a test can ask
    /// SQLite for its plan instead of relying on wall-clock timing.
    private let pageQueryHook: ((String, [SQLiteValue]) -> Void)?
    enum LibraryMutation {
        case upsert(LibraryID)
        case remove(LibraryID)
    }
    private var libraryMutationHook: (@Sendable (LibraryMutation) throws -> Void)?

    public convenience init(databaseURL: URL) throws {
        try self.init(databaseURL: databaseURL, migrationHook: {})
    }

    /// Test seam: `migrationHook` runs inside the v1->v2 migration transaction,
    /// right before the schema-version record is updated, so a test can force
    /// a mid-migration failure and prove the whole transaction rolls back.
    init(
        databaseURL: URL,
        migrationHook: @escaping () throws -> Void,
        childDirectoriesRawRowCountHook: ((Int) -> Void)? = nil,
        pageQueryHook: ((String, [SQLiteValue]) -> Void)? = nil
    ) throws {
        self.databaseURL = databaseURL
        self.database = try SQLiteDatabase(url: databaseURL)
        self.childDirectoriesRawRowCountHook = childDirectoriesRawRowCountHook
        self.pageQueryHook = pageQueryHook
        try createBaseSchemaIfNeeded()
        try migrateToLatestSchemaIfNeeded(migrationHook: migrationHook)
    }

    private func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    /// Runs several reads against one WAL snapshot without blocking writers.
    /// Call with the lock held and outside any other transaction.
    private func readSnapshot<T>(_ body: () throws -> T) throws -> T {
        try database.execute("BEGIN DEFERRED TRANSACTION;")
        do {
            let result = try body()
            try database.execute("COMMIT;")
            return result
        } catch {
            try? database.execute("ROLLBACK;")
            throw error
        }
    }

    /// Creates the pre-v2 (schema v1) shape if it doesn't exist yet. Safe to
    /// run against an already-migrated v2 database: every statement is
    /// `IF NOT EXISTS`, and `schemaVersion` is seeded only when absent, so an
    /// existing v1 or v2 database is left exactly as it was.
    private func createBaseSchemaIfNeeded() throws {
        try database.execute("""
            CREATE TABLE IF NOT EXISTS schema_info (
                key   TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS library (
                id           TEXT PRIMARY KEY,
                display_name TEXT NOT NULL,
                root_path    TEXT NOT NULL,
                is_online    INTEGER NOT NULL DEFAULT 1,
                is_writable  INTEGER NOT NULL DEFAULT 1,
                last_scan_at REAL
            );

            CREATE TABLE IF NOT EXISTS photo (
                photo_id           TEXT PRIMARY KEY,
                library_id         TEXT NOT NULL,
                relative_path      TEXT NOT NULL,
                file_size          INTEGER NOT NULL,
                edge_digest        TEXT NOT NULL,
                capture_date       REAL,
                camera_make        TEXT,
                camera_model       TEXT,
                lens_model         TEXT,
                pixel_width        INTEGER NOT NULL DEFAULT 0,
                pixel_height       INTEGER NOT NULL DEFAULT 0,
                iso_speed          INTEGER,
                shutter_speed      REAL,
                aperture           REAL,
                orientation        INTEGER,
                status             TEXT NOT NULL,
                failure_reason     TEXT,
                has_edits          INTEGER NOT NULL DEFAULT 0,
                last_seen_at       REAL NOT NULL
                ,format_normalized  TEXT NOT NULL DEFAULT ''
                ,rating             INTEGER NOT NULL DEFAULT 0
                ,flag               TEXT NOT NULL DEFAULT 'none'
            );

            CREATE TABLE IF NOT EXISTS photo_keyword (
                photo_id       TEXT NOT NULL,
                normalized     TEXT NOT NULL,
                display_value  TEXT NOT NULL,
                PRIMARY KEY (photo_id, normalized),
                FOREIGN KEY (photo_id) REFERENCES photo(photo_id) ON DELETE CASCADE
            );

            CREATE INDEX IF NOT EXISTS photo_library_path
                ON photo (library_id, relative_path);
            CREATE INDEX IF NOT EXISTS photo_fingerprint
                ON photo (edge_digest, file_size);
            CREATE INDEX IF NOT EXISTS photo_capture_date
                ON photo (library_id, capture_date);
            CREATE INDEX IF NOT EXISTS photo_keyword_normalized
                ON photo_keyword (normalized, photo_id);
            """)

        try database.run(
            "INSERT OR IGNORE INTO schema_info (key, value) VALUES ('schemaVersion', '1');"
        )
    }

    private func currentSchemaVersion() throws -> Int {
        let rows = try database.query(
            "SELECT value FROM schema_info WHERE key = 'schemaVersion';"
        ) { Int($0.string(0)) ?? 1 }
        return rows.first ?? 1
    }

    /// Spec §8: every step from whatever version this database is currently
    /// at, up to `Self.schemaVersion`, happens inside one transaction.
    /// `ALTER TABLE`, `CREATE INDEX`, backfills and the version bump all run
    /// under the same `BEGIN IMMEDIATE`/`COMMIT` pair, so a thrown error at
    /// any point — including from `migrationHook` — rolls every change back.
    /// Each step is gated on the starting version, while column and index
    /// creation is idempotent so a legacy database whose physical schema is
    /// newer than its stale version marker can repair that marker safely.
    private func migrateToLatestSchemaIfNeeded(migrationHook: () throws -> Void) throws {
        let version = try currentSchemaVersion()
        guard version < Self.schemaVersion else { return }

        try withLock {
            try database.transaction {
                if version < 2 {
                    try addColumnIfNeeded(
                        "source_kind", to: "library",
                        definition: "TEXT NOT NULL DEFAULT 'externalFolder'"
                    )
                    try addColumnIfNeeded(
                        "connection_state", to: "library",
                        definition: "TEXT NOT NULL DEFAULT 'ready'"
                    )
                    try addColumnIfNeeded(
                        "scan_state", to: "library",
                        definition: "TEXT NOT NULL DEFAULT 'idle'"
                    )
                    try addColumnIfNeeded(
                        "filename_normalized", to: "photo",
                        definition: "TEXT NOT NULL DEFAULT ''"
                    )
                    try addColumnIfNeeded(
                        "relative_directory", to: "photo",
                        definition: "TEXT NOT NULL DEFAULT ''"
                    )
                    try addColumnIfNeeded("last_edit_at", to: "photo", definition: "REAL")

                    try backfillFilenameNormalizedAndDirectory()

                    try database.execute("""
                        CREATE INDEX IF NOT EXISTS photo_all_capture_desc
                            ON photo (capture_date DESC, photo_id);
                        CREATE INDEX IF NOT EXISTS photo_library_capture_desc
                            ON photo (library_id, capture_date DESC, photo_id);
                        CREATE INDEX IF NOT EXISTS photo_library_directory_capture_desc
                            ON photo (library_id, relative_directory, capture_date DESC, photo_id);
                        CREATE INDEX IF NOT EXISTS photo_filename_normalized
                            ON photo (filename_normalized, photo_id);
                        CREATE INDEX IF NOT EXISTS photo_last_edit_desc
                            ON photo (last_edit_at DESC, photo_id)
                            WHERE last_edit_at IS NOT NULL;
                        """)
                }

                if version < 3 {
                    // Phase 3 Task 3.5: nullable, no backfill needed -- every
                    // existing row is an original (`variant_of IS NULL`),
                    // which is exactly the value absent columns default to.
                    try addColumnIfNeeded("variant_of", to: "photo", definition: "TEXT")
                    try addColumnIfNeeded("variant_name", to: "photo", definition: "TEXT")
                }

                if version < 4 {
                    try addColumnIfNeeded("format_normalized", to: "photo", definition: "TEXT NOT NULL DEFAULT ''")
                    try addColumnIfNeeded("rating", to: "photo", definition: "INTEGER NOT NULL DEFAULT 0")
                    try addColumnIfNeeded("flag", to: "photo", definition: "TEXT NOT NULL DEFAULT 'none'")
                    try backfillFormatNormalized()
                    try database.execute("""
                        CREATE TABLE IF NOT EXISTS photo_keyword (
                            photo_id       TEXT NOT NULL,
                            normalized     TEXT NOT NULL,
                            display_value  TEXT NOT NULL,
                            PRIMARY KEY (photo_id, normalized),
                            FOREIGN KEY (photo_id) REFERENCES photo(photo_id) ON DELETE CASCADE
                        );
                        CREATE INDEX IF NOT EXISTS photo_rating_flag
                            ON photo (library_id, rating, flag);
                        CREATE INDEX IF NOT EXISTS photo_format
                            ON photo (library_id, format_normalized);
                        CREATE INDEX IF NOT EXISTS photo_keyword_normalized
                            ON photo_keyword (normalized, photo_id);
                        """)
                }

                if version < 5 {
                    // Curation sidecar v3 migration (professional editing
                    // completion spec §6.1): purely observational, never
                    // authoritative -- see `PhotoAsset.curationMigrationPending`.
                    try addColumnIfNeeded(
                        "curation_migration_pending", to: "photo",
                        definition: "INTEGER NOT NULL DEFAULT 0"
                    )
                }

                if version < 6 {
                    try addColumnIfNeeded("color_label", to: "photo", definition: "TEXT")
                }

                if version < 7 {
                    try database.execute("""
                        CREATE INDEX IF NOT EXISTS photo_color_label
                            ON photo (color_label, library_id);
                        """)
                }

                if version < 8 {
                    try database.execute("""
                        CREATE TABLE IF NOT EXISTS in_place_color_label (
                            working_path TEXT NOT NULL,
                            file_size INTEGER NOT NULL,
                            edge_digest TEXT NOT NULL,
                            label TEXT,
                            PRIMARY KEY (working_path, file_size, edge_digest)
                        );
                        """)
                }

                if version < 9 {
                    try addColumnIfNeeded("stacked_photo_count", to: "photo", definition: "INTEGER")
                }

                try migrationHook()

                try database.run(
                    "UPDATE schema_info SET value = ? WHERE key = 'schemaVersion';",
                    [.text(String(Self.schemaVersion))]
                )
            }
        }
    }

    private func addColumnIfNeeded(
        _ column: String,
        to table: String,
        definition: String
    ) throws {
        let columns = try database.query("PRAGMA table_info(\(table));") { $0.string(1) }
        guard !columns.contains(column) else { return }
        try database.execute("ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
    }

    /// `filename_normalized`/`relative_directory` can't be computed in SQL —
    /// NFC composition and locale-independent lowercasing need Foundation —
    /// so existing v1 rows are backfilled here, one `UPDATE` per row, inside
    /// the same migration transaction.
    private func backfillFilenameNormalizedAndDirectory() throws {
        let rows = try database.query(
            "SELECT photo_id, relative_path FROM photo;"
        ) { (id: $0.string(0), relativePath: $0.string(1)) }

        for row in rows {
            try database.run(
                "UPDATE photo SET filename_normalized = ?, relative_directory = ? WHERE photo_id = ?;",
                [
                    .text(Self.normalizeForSearch(Self.filenameComponent(of: row.relativePath))),
                    .text(Self.directoryComponent(of: row.relativePath)),
                    .text(row.id)
                ]
            )
        }
    }

    private func backfillFormatNormalized() throws {
        let rows = try database.query("SELECT photo_id, relative_path FROM photo;") {
            (id: $0.string(0), relativePath: $0.string(1))
        }
        for row in rows {
            try database.run(
                "UPDATE photo SET format_normalized = ? WHERE photo_id = ?;",
                [.text(Self.formatComponent(of: row.relativePath)), .text(row.id)]
            )
        }
    }

    private static let photoColumnList = [
        "photo_id", "library_id", "relative_path", "file_size", "edge_digest",
        "capture_date", "camera_make", "camera_model", "lens_model",
        "pixel_width", "pixel_height", "iso_speed", "shutter_speed", "aperture", "orientation",
        "status", "failure_reason", "has_edits", "last_seen_at", "last_edit_at",
        "variant_of", "variant_name", "format_normalized", "rating", "flag",
        "curation_migration_pending", "color_label", "stacked_photo_count"
    ]
    private static let photoColumns = photoColumnList.joined(separator: ", ")
    private static let qualifiedPhotoColumns = photoColumnList.map { "p.\($0)" }.joined(separator: ", ")

    /// Directory portion of a `/`-separated relative path, or `""` for a file
    /// directly under the library root.
    private static func directoryComponent(of relativePath: String) -> String {
        guard let slashIndex = relativePath.lastIndex(of: "/") else { return "" }
        return String(relativePath[relativePath.startIndex..<slashIndex])
    }

    private static func filenameComponent(of relativePath: String) -> String {
        relativePath.split(separator: "/").last.map(String.init) ?? relativePath
    }

    private static func formatComponent(of relativePath: String) -> String {
        let filename = filenameComponent(of: relativePath)
        guard let dot = filename.lastIndex(of: "."), dot < filename.index(before: filename.endIndex) else {
            return ""
        }
        return normalizeForSearch(String(filename[filename.index(after: dot)...]))
    }

    /// NFC composition plus `String.lowercased()` (Unicode default case
    /// folding, not locale-sensitive) so "Café" matches whichever spelling —
    /// precomposed or combining-mark — the search string uses.
    private static func normalizeForSearch(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// Escapes `\`, `%` and `_` so a user-supplied string can be bound into a
    /// `LIKE ... ESCAPE '\'` pattern and matched as literal text.
    private static func escapeForLike(_ value: String) -> String {
        var result = ""
        result.reserveCapacity(value.count)
        for character in value {
            switch character {
            case "\\", "%", "_":
                result.append("\\")
                result.append(character)
            default:
                result.append(character)
            }
        }
        return result
    }

    // MARK: - Libraries

    public func upsert(library: LibraryFolder) throws {
        // SQLite is a rebuildable cache of what the bookmark store already
        // knows (spec §8.3), so an in-flight `.queued`/`.scanning` value
        // must never land here — only `.idle`/`.partialFailure` survive a
        // reopen (spec §7).
        let persistedScanState = library.scanState.normalizedForRestore
        try withLock {
            try libraryMutationHook?(.upsert(library.id))
            try database.run("""
                INSERT INTO library (
                    id, display_name, root_path, is_online, is_writable, last_scan_at,
                    source_kind, connection_state, scan_state
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    display_name     = excluded.display_name,
                    root_path        = excluded.root_path,
                    is_online        = excluded.is_online,
                    is_writable      = excluded.is_writable,
                    last_scan_at     = excluded.last_scan_at,
                    source_kind      = excluded.source_kind,
                    connection_state = excluded.connection_state,
                    scan_state       = excluded.scan_state;
                """, [
                    .text(library.id.description),
                    .text(library.displayName),
                    .text(library.rootURL.path),
                    .integer(library.isOnline ? 1 : 0),
                    .integer(library.isWritable ? 1 : 0),
                    library.lastScanAt.map { .real($0.timeIntervalSince1970) } ?? .null,
                    .text(library.sourceKind.rawValue),
                    .text(library.connectionState.rawValue),
                    .text(persistedScanState.rawValue)
                ])
        }
    }

    public func libraries() throws -> [LibraryFolder] {
        try withLock {
            try database.query("""
                SELECT l.id, l.display_name, l.root_path, l.is_online, l.is_writable, l.last_scan_at,
                       l.source_kind, l.connection_state, l.scan_state,
                       (SELECT COUNT(*) FROM photo p WHERE p.library_id = l.id)
                FROM library l
                ORDER BY l.display_name COLLATE NOCASE;
                """) { row in
                let scanState = LibraryScanState(rawValue: row.string(8)) ?? .idle
                return LibraryFolder(
                    id: LibraryID(uuidString: row.string(0)) ?? LibraryID(),
                    displayName: row.string(1),
                    rootURL: URL(fileURLWithPath: row.string(2), isDirectory: true),
                    lastKnownPath: row.string(2),
                    sourceKind: LibrarySourceKind(rawValue: row.string(6)) ?? .externalFolder,
                    // `is_online`/`is_writable` predate `connection_state`
                    // (schema v1) and are kept only for readers of the raw
                    // table; a v2+ row's `connection_state` is authoritative.
                    // An unrecognized raw value (a future case, or a
                    // corrupted row) must never default to `.ready` — this
                    // index is a rebuildable cache, not authoritative, so
                    // the safe default is `.offline` until `restoreLibraries()`
                    // re-derives the real state from the bookmark.
                    connectionState: LibraryConnectionState(rawValue: row.string(7)) ?? .offline,
                    scanState: scanState.normalizedForRestore,
                    lastScanAt: row.date(5),
                    photoCount: Int(row.int(9))
                )
            }
        }
    }

    public func library(id: LibraryID) throws -> LibraryFolder? {
        try libraries().first { $0.id == id }
    }

    public func removeLibrary(id: LibraryID) throws {
        try withLock {
            try libraryMutationHook?(.remove(id))
            try database.transaction {
                try database.run(
                    "DELETE FROM photo WHERE library_id = ?;", [.text(id.description)]
                )
                try database.run("DELETE FROM library WHERE id = ?;", [.text(id.description)])
            }
        }
    }

    /// Removes only the rebuildable library metadata row while deliberately
    /// preserving photos. Registry rollback uses this when an existing
    /// remembered source had orphan photo rows but no prior library row.
    func removeLibraryMetadata(id: LibraryID) throws {
        try withLock {
            try libraryMutationHook?(.remove(id))
            try database.run("DELETE FROM library WHERE id = ?;", [.text(id.description)])
        }
    }

    /// Deterministic failure seam for registry transaction tests. Production
    /// never installs a hook.
    func setLibraryMutationHook(
        _ hook: (@Sendable (LibraryMutation) throws -> Void)?
    ) {
        withLock { libraryMutationHook = hook }
    }

    /// Legacy two-bool availability update, predating `LibraryConnectionState`
    /// (spec §7). Kept for callers that only know online/writable; derives and
    /// writes `connection_state` too, so `LibraryFolder.availability` — now
    /// computed purely from `connectionState` — still reflects the change.
    /// This path can only ever produce `.ready`/`.readOnly`/`.offline`, never
    /// `.needsAuthorization`; callers that need to report a revoked
    /// authorization must go through the source lifecycle APIs instead.
    public func setLibraryAvailability(
        id: LibraryID,
        isOnline: Bool,
        isWritable: Bool
    ) throws {
        let connectionState: LibraryConnectionState
        switch (isOnline, isWritable) {
        case (false, _): connectionState = .offline
        case (true, false): connectionState = .readOnly
        case (true, true): connectionState = .ready
        }
        try withLock {
            try database.run(
                "UPDATE library SET is_online = ?, is_writable = ?, connection_state = ? WHERE id = ?;",
                [
                    .integer(isOnline ? 1 : 0),
                    .integer(isWritable ? 1 : 0),
                    .text(connectionState.rawValue),
                    .text(id.description)
                ]
            )
        }
    }

    // MARK: - Photos

    /// Batched insert so an incremental scan commits a page at a time.
    public func upsert(photos: [PhotoAsset]) throws {
        guard !photos.isEmpty else { return }
        try withLock {
            try database.transaction {
                for photo in photos {
                    try upsertPhoto(photo)
                }
            }
        }
    }

    public func upsert(photo: PhotoAsset) throws {
        try withLock { try upsertPhoto(photo) }
    }

    /// Curation columns are intentionally absent
    /// from the `ON CONFLICT` `SET` list below, same as `rating`/`flag`
    /// already were before this column existed: a plain rescan upsert must
    /// never clobber curation state that only `setRating`/`setFlag`/
    /// `setKeywords`/`setCurationMigrationPending` are allowed to change.
    private func upsertPhoto(_ photo: PhotoAsset) throws {
        try database.run("""
            INSERT INTO photo (
                \(Self.photoColumns), filename_normalized, relative_directory
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(photo_id) DO UPDATE SET
                library_id          = excluded.library_id,
                relative_path       = excluded.relative_path,
                file_size           = excluded.file_size,
                edge_digest         = excluded.edge_digest,
                capture_date        = excluded.capture_date,
                camera_make         = excluded.camera_make,
                camera_model        = excluded.camera_model,
                lens_model          = excluded.lens_model,
                pixel_width         = excluded.pixel_width,
                pixel_height        = excluded.pixel_height,
                iso_speed           = excluded.iso_speed,
                shutter_speed       = excluded.shutter_speed,
                aperture            = excluded.aperture,
                orientation         = excluded.orientation,
                stacked_photo_count = excluded.stacked_photo_count,
                status              = excluded.status,
                failure_reason      = excluded.failure_reason,
                has_edits           = excluded.has_edits,
                last_seen_at        = excluded.last_seen_at,
                last_edit_at        = excluded.last_edit_at,
                variant_of          = excluded.variant_of,
                variant_name        = excluded.variant_name,
                format_normalized   = excluded.format_normalized,
                filename_normalized = excluded.filename_normalized,
                relative_directory  = excluded.relative_directory;
            """, [
                .text(photo.id.description),
                .text(photo.libraryID.description),
                .text(photo.relativePath),
                .integer(photo.fingerprint.fileSize),
                .text(photo.fingerprint.edgeDigest),
                photo.metadata.captureDate.map { .real($0.timeIntervalSince1970) } ?? .null,
                photo.metadata.cameraMake.map { .text($0) } ?? .null,
                photo.metadata.cameraModel.map { .text($0) } ?? .null,
                photo.metadata.lensModel.map { .text($0) } ?? .null,
                .integer(Int64(photo.metadata.pixelWidth)),
                .integer(Int64(photo.metadata.pixelHeight)),
                photo.metadata.isoSpeed.map { .integer(Int64($0)) } ?? .null,
                photo.metadata.shutterSpeed.map { .real($0) } ?? .null,
                photo.metadata.aperture.map { .real($0) } ?? .null,
                photo.metadata.orientation.map { .integer(Int64($0)) } ?? .null,
                .text(photo.status.rawValue),
                photo.failureReason.map { .text($0) } ?? .null,
                .integer(photo.hasEdits ? 1 : 0),
                .real(photo.lastSeenAt.timeIntervalSince1970),
                photo.lastEditAt.map { .real($0.timeIntervalSince1970) } ?? .null,
                photo.variantOf.map { .text($0.description) } ?? .null,
                photo.variantName.map { .text($0) } ?? .null,
                .text(Self.formatComponent(of: photo.relativePath)),
                .integer(Int64(photo.rating)),
                .text(photo.flag.rawValue),
                .integer(photo.curationMigrationPending ? 1 : 0),
                photo.colorLabel.map { .text($0.rawValue) } ?? .null,
                photo.metadata.stackedPhotoCount.map { .integer(Int64($0)) } ?? .null,
                .text(Self.normalizeForSearch(Self.filenameComponent(of: photo.relativePath))),
                .text(Self.directoryComponent(of: photo.relativePath))
            ])
    }

    /// Paged so the browser never materialises an entire drive (spec §11).
    public func photos(
        inLibrary libraryID: LibraryID,
        limit: Int? = nil,
        offset: Int = 0
    ) throws -> [PhotoAsset] {
        try withLock {
            var sql = """
                SELECT \(Self.photoColumns)
                FROM photo
                WHERE library_id = ?
                ORDER BY COALESCE(capture_date, last_seen_at), relative_path
                """
            var parameters: [SQLiteValue] = [.text(libraryID.description)]
            if let limit {
                sql += "\nLIMIT ? OFFSET ?"
                parameters.append(.integer(Int64(limit)))
                parameters.append(.integer(Int64(offset)))
            }
            sql += ";"
            return try attachKeywords(to: database.query(sql, parameters, transform: Self.photoAsset(from:)))
        }
    }

    public func photo(id: PhotoID) throws -> PhotoAsset? {
        try withLock {
            try attachKeywords(to: database.query(
                "SELECT \(Self.photoColumns) FROM photo WHERE photo_id = ?;",
                [.text(id.description)],
                transform: Self.photoAsset(from:)
            )).first
        }
    }

    func original(in libraryID: LibraryID, relativePath: String) throws -> PhotoAsset? {
        try withLock {
            try attachKeywords(to: database.query(
                "SELECT \(Self.photoColumns) FROM photo WHERE library_id = ? AND relative_path = ? AND variant_of IS NULL;",
                [.text(libraryID.description), .text(relativePath)],
                transform: Self.photoAsset(from:)
            )).first
        }
    }

    struct OriginalIdentity {
        var photoID: PhotoID
        var relativePath: String
        var fingerprint: FileFingerprint
        var hasEdits: Bool
        var lastSeenAt: Date
    }

    /// Which photo was last seen where, without virtual copies.
    func originalIdentities(inLibrary libraryID: LibraryID) throws -> [OriginalIdentity] {
        try withLock {
            try database.query("""
                SELECT photo_id, relative_path, file_size, edge_digest, has_edits, last_seen_at
                FROM photo WHERE library_id = ? AND variant_of IS NULL;
                """, [.text(libraryID.description)]
            ) { row in
                PhotoID(uuidString: row.string(0)).map {
                    OriginalIdentity(
                        photoID: $0, relativePath: row.string(1),
                        fingerprint: FileFingerprint(fileSize: row.int(2), edgeDigest: row.string(3)),
                        hasEdits: row.bool(4), lastSeenAt: row.date(5) ?? .distantPast
                    )
                }
            }.compactMap { $0 }
        }
    }

    private static func json(_ ids: Set<PhotoID>) -> String {
        "[" + ids.map { "\"\($0)\"" }.joined(separator: ",") + "]"
    }

    /// Which of these photos the library still has.
    public func existingPhotos(among ids: Set<PhotoID>, inLibrary libraryID: LibraryID) throws -> Set<PhotoID> {
        try withLock {
            Set(try database.query(
                "SELECT photo_id FROM photo WHERE library_id = ? AND photo_id IN (SELECT value FROM json_each(?));",
                [.text(libraryID.description), .text(Self.json(ids))]
            ) { PhotoID(uuidString: $0.string(0)) }.compactMap { $0 })
        }
    }

    public func photoCount(inLibrary libraryID: LibraryID) throws -> Int {
        try withLock {
            let rows = try database.query(
                "SELECT COUNT(*) FROM photo WHERE library_id = ?;",
                [.text(libraryID.description)]
            ) { Int($0.int(0)) }
            return rows.first ?? 0
        }
    }

    public func removePhotos(ids: [PhotoID]) throws {
        guard !ids.isEmpty else { return }
        try withLock {
            try database.transaction {
                for id in ids {
                    try database.run(
                        "DELETE FROM photo WHERE photo_id = ?;", [.text(id.description)]
                    )
                }
            }
        }
    }

    /// Virtual copies made from `parent` belong to `newParent` from now on.
    func moveVirtualCopies(of parent: PhotoID, to newParent: PhotoID, in libraryID: LibraryID) throws {
        try withLock {
            try database.run(
                "UPDATE photo SET variant_of = ? WHERE library_id = ? AND variant_of = ?;",
                [.text(newParent.description), .text(libraryID.description), .text(parent.description)]
            )
        }
    }

    /// Drops photos not seen by the latest scan, so deletions on the SSD show up.
    ///
    /// Phase 3 Task 3.5: a virtual copy (`variant_of IS NOT NULL`) is never
    /// independently discovered by a folder scan -- it shares its
    /// original's `relative_path`, so nothing about scanning ever refreshes
    /// its own `last_seen_at`. Excluded here unconditionally, or every
    /// virtual copy would look "not seen since" the very next scan and be
    /// deleted regardless of how recently it was created. A copy's
    /// lifecycle is managed entirely by `createVirtualCopy`/
    /// `deleteVirtualCopy` instead.
    ///
    /// `unreadPaths` are files, or whole folders, that the scan found but could
    /// not read. Their photos count as seen.
    public func removePhotos(
        inLibrary libraryID: LibraryID, notSeenSince cutoff: Date, keeping unreadPaths: [String] = []
    ) throws {
        try withLock {
            try database.transaction {
                let library = SQLiteValue.text(libraryID.description)
                let seen = SQLiteValue.real(cutoff.timeIntervalSince1970)
                for path in unreadPaths {
                    // "0" is the character after "/".
                    try database.run("""
                        UPDATE photo SET last_seen_at = ?
                        WHERE library_id = ? AND last_seen_at < ? AND variant_of IS NULL
                            AND (relative_path = ? OR (relative_path > ? AND relative_path < ?));
                        """, [seen, library, seen, .text(path), .text(path + "/"), .text(path + "0")])
                }
                try database.run(
                    "DELETE FROM photo WHERE library_id = ? AND last_seen_at < ? AND variant_of IS NULL;",
                    [library, seen]
                )
            }
        }
    }

    public func setHasEdits(_ hasEdits: Bool, for photoID: PhotoID) throws {
        try withLock {
            try database.run(
                "UPDATE photo SET has_edits = ? WHERE photo_id = ?;",
                [.integer(hasEdits ? 1 : 0), .text(photoID.description)]
            )
        }
    }

    public func setRating(_ rating: Int, for photoID: PhotoID) throws {
        guard (0...5).contains(rating) else { throw LibraryQueryError.invalidRating(rating) }
        try withLock {
            try database.run(
                "UPDATE photo SET rating = ? WHERE photo_id = ?;",
                [.integer(Int64(rating)), .text(photoID.description)]
            )
        }
    }

    public func setColorLabel(_ label: PhotoColorLabel?, for photoID: PhotoID) throws {
        let value = label.map { SQLiteValue.text($0.rawValue) } ?? .null
        try withLock {
            try database.run(
                "UPDATE photo SET color_label = ? WHERE photo_id = ? AND color_label IS NOT ?;",
                [value, .text(photoID.description), value]
            )
        }
    }

    /// Outer nil means no local override. Inner nil is a deliberate clear.
    func inPlaceColorLabel(for document: PhotoDocument) throws -> PhotoColorLabel?? {
        let key = inPlaceColorLabelKey(document)
        return try withLock {
            try database.query("""
                SELECT label FROM in_place_color_label
                WHERE working_path = ? AND file_size = ? AND edge_digest = ?;
                """, key) { row in
                    row.optionalString(0).flatMap(PhotoColorLabel.init(rawValue:))
                }.first
        }
    }

    /// Whether a photo of another library was last edited in this time.
    func hasEdits(from start: Date, through end: Date, outside libraryID: LibraryID) throws -> Bool {
        try withLock {
            try database.query("""
                SELECT 1 FROM photo
                WHERE last_edit_at >= ? AND last_edit_at <= ? AND library_id != ?
                LIMIT 1;
                """, [
                    .real(start.timeIntervalSince1970), .real(end.timeIntervalSince1970), .text(libraryID.description)
                ]) { _ in true }.first != nil
        }
    }

    /// Returns whether the local override table contains any record. A row
    /// whose label is NULL is still an intentional clear and must count.
    func hasInPlaceColorLabelOverrides() throws -> Bool {
        try withLock {
            try database.query("""
                SELECT 1 FROM in_place_color_label
                LIMIT 1;
                """) { _ in true }.first != nil
        }
    }

    func setInPlaceColorLabel(_ label: PhotoColorLabel?, for document: PhotoDocument) throws {
        let key = inPlaceColorLabelKey(document)
        try withLock {
            try database.run("""
                INSERT INTO in_place_color_label (working_path, file_size, edge_digest, label)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(working_path, file_size, edge_digest) DO UPDATE SET label = excluded.label;
                """, key + [label.map { .text($0.rawValue) } ?? .null])
        }
    }

    func removeInPlaceColorLabel(for document: PhotoDocument) throws {
        let key = inPlaceColorLabelKey(document)
        try withLock {
            try database.run("""
                DELETE FROM in_place_color_label
                WHERE working_path = ? AND file_size = ? AND edge_digest = ?;
                """, key)
        }
    }

    private func inPlaceColorLabelKey(_ document: PhotoDocument) -> [SQLiteValue] {
        // Picking the same RAW from Files again creates a new document UUID.
        [.text(document.workingURL.resolvingSymlinksInPath().standardizedFileURL.path),
         .integer(document.workingFingerprint.fileSize), .text(document.workingFingerprint.edgeDigest)]
    }

    public func setFlag(_ flag: PhotoFlag, for photoID: PhotoID) throws {
        try withLock {
            try database.run(
                "UPDATE photo SET flag = ? WHERE photo_id = ?;",
                [.text(flag.rawValue), .text(photoID.description)]
            )
        }
    }

    /// Replaces the complete keyword set atomically. A blank input is invalid
    /// rather than silently becoming a hidden no-op.
    public func setKeywords(_ inputs: [String], for photoID: PhotoID) throws {
        var keywords: [PhotoKeyword] = []
        var seen = Set<String>()
        for input in inputs {
            guard let keyword = PhotoKeyword.make(from: input) else {
                throw LibraryQueryError.invalidKeyword
            }
            if seen.insert(keyword.normalized).inserted {
                keywords.append(keyword)
            }
        }
        try withLock {
            try database.transaction {
                try database.run(
                    "DELETE FROM photo_keyword WHERE photo_id = ?;",
                    [.text(photoID.description)]
                )
                for keyword in keywords {
                    try database.run(
                        "INSERT INTO photo_keyword (photo_id, normalized, display_value) VALUES (?, ?, ?);",
                        [.text(photoID.description), .text(keyword.normalized), .text(keyword.displayValue)]
                    )
                }
            }
        }
    }

    public func keywords(for photoID: PhotoID) throws -> [PhotoKeyword] {
        try withLock {
            try database.query(
                "SELECT normalized, display_value FROM photo_keyword WHERE photo_id = ? ORDER BY normalized;",
                [.text(photoID.description)]
            ) { PhotoKeyword(normalized: $0.string(0), displayValue: $0.string(1)) }
        }
    }

    /// One bulk read of every photo's current rating/flag/keywords in
    /// `libraryID`, used once per scan (not per file) so
    /// `CurationMigration.decide` has "the current SQLite row" to compare a
    /// sidecar against without a per-file query (spec gap G1/G4).
    public func curationSnapshot(inLibrary libraryID: LibraryID) throws -> [PhotoID: PhotoCuration] {
        try withLock {
            let ratingsAndFlags = try database.query(
                "SELECT photo_id, rating, flag FROM photo WHERE library_id = ?;",
                [.text(libraryID.description)]
            ) { (id: $0.string(0), rating: Int($0.int(1)), flag: PhotoFlag(rawValue: $0.string(2)) ?? .none) }

            let keywordRows = try database.query("""
                SELECT k.photo_id, k.normalized, k.display_value
                FROM photo_keyword k
                JOIN photo p ON p.photo_id = k.photo_id
                WHERE p.library_id = ?;
                """, [.text(libraryID.description)]
            ) { (id: $0.string(0), keyword: PhotoKeyword(normalized: $0.string(1), displayValue: $0.string(2))) }
            var keywordsByID: [String: [PhotoKeyword]] = [:]
            for row in keywordRows { keywordsByID[row.id, default: []].append(row.keyword) }

            var result: [PhotoID: PhotoCuration] = [:]
            for row in ratingsAndFlags {
                guard let id = PhotoID(uuidString: row.id) else { continue }
                result[id] = PhotoCuration(rating: row.rating, flag: row.flag, keywords: keywordsByID[row.id] ?? [])
            }
            return result
        }
    }

    /// Purely observational (spec gap G4): never treated as authoritative,
    /// only reported. Only `PhotoLibraryService`'s migration hydration is
    /// expected to call this; a plain rescan upsert never touches it (see
    /// `upsertPhoto`'s own doc comment).
    public func setCurationMigrationPending(_ pending: Bool, for photoID: PhotoID) throws {
        try withLock {
            try database.run(
                "UPDATE photo SET curation_migration_pending = ? WHERE photo_id = ?;",
                [.integer(pending ? 1 : 0), .text(photoID.description)]
            )
        }
    }

    /// Sets both edit-state columns together. A neutral save passes
    /// `hasEdits: false, lastEditAt: nil` to clear both; a successful
    /// non-neutral save passes `hasEdits: true` with the sidecar's
    /// `modifiedAt` so `.recentlyEdited` has something to sort by.
    ///
    /// The two columns can never disagree: `hasEdits: false` always clears
    /// `last_edit_at`, even if the caller passed a stale non-nil date, and
    /// `hasEdits: true` with no date is rejected outright rather than
    /// written as a row the edit badge and `.recentlyEdited` would read
    /// differently.
    public func setEditState(for photoID: PhotoID, hasEdits: Bool, lastEditAt: Date?) throws {
        if hasEdits, lastEditAt == nil {
            throw LibraryQueryError.missingEditDate
        }
        let normalizedLastEditAt = hasEdits ? lastEditAt : nil
        try withLock {
            try database.run(
                "UPDATE photo SET has_edits = ?, last_edit_at = ? WHERE photo_id = ?;",
                [
                    .integer(hasEdits ? 1 : 0),
                    normalizedLastEditAt.map { .real($0.timeIntervalSince1970) } ?? .null,
                    .text(photoID.description)
                ]
            )
        }
    }

    // MARK: - Paged multi-source queries

    /// production page limit (spec §11): callers may request at most 200
    /// rows so the browser never materialises an entire drive.
    private static let maximumPageLimit = 200

    /// Sort key actually driving `ORDER BY`/the keyset predicate for one
    /// `page(matching:after:limit:)` call. `.recentlyEdited` overrides
    /// whatever `PhotoSort` the query asked for.
    private enum EffectiveSortKey {
        case captureDate(descending: Bool)
        case filename(ascending: Bool)
        case lastEditDate
    }

    /// Stable, cross-source paging over the index. Filtering, ordering and
    /// limiting all happen in SQL — no page ever loads more than
    /// `limit + 1` rows into Swift.
    public func page(
        matching query: LibraryQuery,
        after cursor: PhotoPageCursor?,
        limit: Int
    ) throws -> PhotoPage {
        guard (1...Self.maximumPageLimit).contains(limit) else {
            throw LibraryQueryError.invalidLimit(limit)
        }

        return try withLock {
            var conditions: [String] = []
            var parameters: [SQLiteValue] = []
            var joinsLibrary = false
            let isRecentlyEdited: Bool

            switch query.scope {
            case .all:
                isRecentlyEdited = false
            case .source(let libraryID):
                isRecentlyEdited = false
                conditions.append("p.library_id = ?")
                parameters.append(.text(libraryID.description))
            case .folder(let libraryID, let relativePath):
                isRecentlyEdited = false
                conditions.append("p.library_id = ?")
                parameters.append(.text(libraryID.description))
                if !relativePath.isEmpty {
                    // Exact, case-sensitive prefix equality — not LIKE — so
                    // e.g. "Trip" never matches "trip/..." (SQLite's default
                    // LIKE is ASCII case-insensitive) or "Trip2/..." (no
                    // wildcard is involved at all). `length()`/`substr()`
                    // count Unicode characters, matching `childDirectories`.
                    let prefix = relativePath + "/"
                    conditions.append(
                        "(p.relative_directory = ? OR substr(p.relative_directory, 1, length(?)) = ?)"
                    )
                    parameters.append(.text(relativePath))
                    parameters.append(.text(prefix))
                    parameters.append(.text(prefix))
                }
            case .appStorage:
                isRecentlyEdited = false
                joinsLibrary = true
                conditions.append("l.source_kind = 'appStorage'")
            case .recentlyEdited:
                isRecentlyEdited = true
                conditions.append("p.last_edit_at IS NOT NULL")
            }

            if let search = query.filenameSearch, !search.isEmpty {
                let escapedSearch = Self.escapeForLike(Self.normalizeForSearch(search))
                conditions.append("p.filename_normalized LIKE ? ESCAPE '\\'")
                parameters.append(.text("%" + escapedSearch + "%"))
            }

            if let rating = query.rating {
                switch rating {
                case .unrated:
                    conditions.append("p.rating = 0")
                case .exact(let value), .atLeast(let value):
                    guard (0...5).contains(value) else {
                        throw LibraryQueryError.invalidRating(value)
                    }
                    conditions.append(rating == .exact(value) ? "p.rating = ?" : "p.rating >= ?")
                    parameters.append(.integer(Int64(value)))
                }
            }
            if let colorLabel = query.colorLabel {
                switch colorLabel {
                case .unlabeled:
                    conditions.append("p.color_label IS NULL")
                case .color(let color):
                    conditions.append("p.color_label = ?")
                    parameters.append(.text(color.rawValue))
                }
            }
            if let flag = query.flag {
                conditions.append("p.flag = ?")
                parameters.append(.text(flag.rawValue))
            }
            if let hasEdits = query.hasEdits {
                conditions.append("p.has_edits = ?")
                parameters.append(.integer(hasEdits ? 1 : 0))
            }
            if let format = query.format, !format.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                conditions.append("p.format_normalized = ?")
                parameters.append(.text(Self.normalizeForSearch(format).trimmingCharacters(in: CharacterSet(charactersIn: "."))))
            }
            if let camera = query.camera, !camera.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                conditions.append("lower(COALESCE(p.camera_model, '')) = ?")
                parameters.append(.text(Self.normalizeForSearch(camera)))
            }
            if let lens = query.lens, !lens.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                conditions.append("lower(COALESCE(p.lens_model, '')) = ?")
                parameters.append(.text(Self.normalizeForSearch(lens)))
            }
            if let captureDate = query.captureDate {
                if let start = captureDate.start {
                    conditions.append("p.capture_date >= ?")
                    parameters.append(.real(start.timeIntervalSince1970))
                }
                if let end = captureDate.end {
                    conditions.append("p.capture_date <= ?")
                    parameters.append(.real(end.timeIntervalSince1970))
                }
            }
            if let keyword = query.keyword {
                guard let normalized = PhotoKeyword.make(from: keyword)?.normalized else {
                    throw LibraryQueryError.invalidKeyword
                }
                conditions.append("EXISTS (SELECT 1 FROM photo_keyword k WHERE k.photo_id = p.photo_id AND k.normalized = ?)")
                parameters.append(.text(normalized))
            }
            if let ids = query.photoIDs {
                conditions.append("p.photo_id IN (SELECT value FROM json_each(?))")
                parameters.append(.text(Self.json(ids)))
            }

            let sortKey: EffectiveSortKey
            if isRecentlyEdited {
                sortKey = .lastEditDate
            } else {
                switch query.sort {
                case .captureDateDescending: sortKey = .captureDate(descending: true)
                case .captureDateAscending: sortKey = .captureDate(descending: false)
                case .filenameAscending: sortKey = .filename(ascending: true)
                case .filenameDescending: sortKey = .filename(ascending: false)
                }
            }

            let orderClause: String
            switch sortKey {
            case .captureDate(descending: true):
                // SQLite already sorts NULL last in a DESC order. Spelling that
                // out as an extra term would stop the capture-date indexes from
                // supplying the order and re-sort the whole scope on every page.
                orderClause = "p.capture_date DESC, p.photo_id ASC"
            case .captureDate(descending: false):
                // NULL sorts first in an ASC order, so this order covers dated
                // rows only and the undated tail is always a second query.
                orderClause = cursor != nil && cursor?.dateKey == nil
                    ? "p.photo_id ASC" : "p.capture_date ASC, p.photo_id ASC"
            case .filename(let ascending):
                orderClause = "p.filename_normalized \(ascending ? "ASC" : "DESC"), p.photo_id ASC"
            case .lastEditDate:
                orderClause = "p.last_edit_at DESC, p.photo_id ASC"
            }

            // A dated cursor, and oldest-first paging from the start, cover dated
            // rows only, so the undated tail is a second query sharing the same
            // filters. A capture-date range never matches an undated photo.
            var undatedTail: (conditions: [String], parameters: [SQLiteValue])?
            if case .captureDate(let descending) = sortKey,
               cursor.map({ $0.dateKey != nil }) ?? !descending {
                if query.captureDate?.start == nil, query.captureDate?.end == nil {
                    undatedTail = (conditions + ["p.capture_date IS NULL"], parameters)
                }
                if !descending { conditions.append("p.capture_date IS NOT NULL") }
            }
            if case .filename = sortKey, case .source(let libraryID) = query.scope,
               query == LibraryQuery(scope: query.scope, sort: query.sort),
               try readsFilenamesInIndexOrder(libraryID, limit: limit) {
                // The `+` keeps SQLite off the library indexes, which cannot
                // supply the filename order. The first page also needs a bound,
                // true for every row, or descending order still sorts the
                // source. Later pages seek to the cursor instead.
                conditions = ["+p.library_id = ?"] + (cursor == nil ? ["p.filename_normalized >= ''"] : [])
            }
            if let cursor {
                let (predicate, cursorParameters) = try Self.keysetPredicate(
                    for: sortKey, cursor: cursor
                )
                // The predicate can contain a top-level OR (a tie-break, or
                // NULL dates sorting last), so it must be parenthesized before joining
                // with the scope/search conditions via " AND " — otherwise
                // AND's tighter precedence would let the OR branch escape
                // the scope filter entirely.
                conditions.append("(" + predicate + ")")
                parameters.append(contentsOf: cursorParameters)
            }

            func fetchRows(
                where conditions: [String], parameters: [SQLiteValue], orderBy order: String, limit: Int
            ) throws -> [(asset: PhotoAsset, filenameNormalized: String)] {
                var sql = "SELECT \(Self.qualifiedPhotoColumns), p.filename_normalized FROM photo p"
                if joinsLibrary {
                    sql += " JOIN library l ON p.library_id = l.id"
                }
                if !conditions.isEmpty {
                    sql += " WHERE " + conditions.joined(separator: " AND ")
                }
                sql += " ORDER BY \(order) LIMIT ?;"
                let bound = parameters + [.integer(Int64(limit))]
                pageQueryHook?(sql, bound)
                return try database.query(sql, bound) { row in
                    (Self.photoAsset(from: row), row.string(Int32(Self.photoColumnList.count)))
                }
            }

            // One extra row tells whether another page follows.
            func fetchPageRows() throws -> [(asset: PhotoAsset, filenameNormalized: String)] {
                var rows = try fetchRows(
                    where: conditions, parameters: parameters, orderBy: orderClause, limit: limit + 1
                )
                if let undatedTail, rows.count <= limit {
                    rows += try fetchRows(
                        where: undatedTail.conditions, parameters: undatedTail.parameters,
                        orderBy: "p.photo_id ASC", limit: limit + 1 - rows.count
                    )
                }
                return rows
            }
            // Both reads must see one snapshot; otherwise a write from another
            // connection could repeat or drop a photo within this page.
            let rows = undatedTail == nil ? try fetchPageRows() : try readSnapshot(fetchPageRows)

            let hasMore = rows.count > limit
            let pageRows = Array(rows.prefix(limit))
            var nextCursor: PhotoPageCursor?
            if hasMore, let last = pageRows.last {
                switch sortKey {
                case .captureDate:
                    nextCursor = PhotoPageCursor(
                        dateKey: last.asset.metadata.captureDate, photoID: last.asset.id
                    )
                case .filename:
                    nextCursor = PhotoPageCursor(
                        filenameKey: last.filenameNormalized, photoID: last.asset.id
                    )
                case .lastEditDate:
                    nextCursor = PhotoPageCursor(
                        dateKey: last.asset.lastEditAt, photoID: last.asset.id
                    )
                }
            }

            return PhotoPage(
                photos: try attachKeywords(to: pageRows.map(\.asset)),
                nextCursor: nextCursor
            )
        }
    }

    /// The name that a filename sort compares.
    fileprivate static func filenameSortKey(of photo: PhotoAsset) -> String {
        normalizeForSearch(filenameComponent(of: photo.relativePath))
    }

    /// Whether one library's filename pages should walk the filename index,
    /// which spans all libraries, instead of sorting the library on every page.
    ///
    /// For a page of `k` rows from a library of `m` photos in an index of `n`,
    /// the walk reads about `n * k / m` rows and the sort reads `m`, so the
    /// walk is cheaper above `sqrt(n * k)`. The highest row ID stands in for
    /// `n`; both reads only touch indexes. The rows returned are the same.
    private func readsFilenamesInIndexOrder(_ libraryID: LibraryID, limit: Int) throws -> Bool {
        let highestRowID = try database.query("SELECT COALESCE(MAX(rowid), 0) FROM photo;") { $0.int(0) }
        let breakEven = (Double(highestRowID.first ?? 0) * Double(limit + 1)).squareRoot()
        return try !database.query(
            "SELECT 1 FROM photo WHERE library_id = ? LIMIT 1 OFFSET ?;",
            [.text(libraryID.description), .integer(Int64(breakEven))]
        ) { _ in true }.isEmpty
    }

    /// Builds the keyset ("seek") predicate that selects exactly the rows
    /// strictly after `cursor` in the ordering `sortKey` implies. NULL dates
    /// always sort last (in both directions). A cursor on a dated row selects
    /// the later dated rows, and `page` adds the NULL-dated tail; a cursor on
    /// a NULL-dated row only admits later NULL-dated rows by `photo_id`.
    ///
    /// Every branch validates the cursor's key *shape* against `sortKey`
    /// before touching its values: a capture-date cursor's `dateKey == nil`
    /// is a legitimate "NULL-capture" position, so the capture branch can't
    /// just pattern-match on `dateKey` the way the other two do — it must
    /// also reject a non-nil `filenameKey`, or a filename cursor replayed
    /// against a capture-date sort would be silently misread as a
    /// NULL-capture cursor and skip every dated row instead of failing.
    private static func keysetPredicate(
        for sortKey: EffectiveSortKey,
        cursor: PhotoPageCursor
    ) throws -> (sql: String, parameters: [SQLiteValue]) {
        switch sortKey {
        case .captureDate(let descending):
            guard cursor.filenameKey == nil else { throw LibraryQueryError.invalidCursor }
            if let dateKey = cursor.dateKey {
                let value = dateKey.timeIntervalSince1970
                // The leading bound lets the index seek straight to the
                // cursor; `page` fetches the undated tail separately.
                let comparison = descending ? "<" : ">"
                return (
                    "p.capture_date \(comparison)= ? AND (p.capture_date \(comparison) ? OR p.photo_id > ?)",
                    [.real(value), .real(value), .text(cursor.photoID.description)]
                )
            } else {
                return (
                    "p.capture_date IS NULL AND p.photo_id > ?",
                    [.text(cursor.photoID.description)]
                )
            }
        case .filename(let ascending):
            guard let filenameKey = cursor.filenameKey, cursor.dateKey == nil else {
                throw LibraryQueryError.invalidCursor
            }
            let comparisonOperator = ascending ? ">" : "<"
            let sql = """
                p.filename_normalized \(comparisonOperator)= ? \
                AND (p.filename_normalized \(comparisonOperator) ? OR p.photo_id > ?)
                """
            return (sql, [.text(filenameKey), .text(filenameKey), .text(cursor.photoID.description)])
        case .lastEditDate:
            guard let dateKey = cursor.dateKey, cursor.filenameKey == nil else {
                throw LibraryQueryError.invalidCursor
            }
            let value = dateKey.timeIntervalSince1970
            let sql = "p.last_edit_at < ? OR (p.last_edit_at = ? AND p.photo_id > ?)"
            return (sql, [.real(value), .real(value), .text(cursor.photoID.description)])
        }
    }

    /// Immediate child directories of `parent` that contain at least one
    /// indexed photo (directly or in a deeper descendant), for lazily
    /// expanding the folder sidebar one level at a time. `childCount` sums
    /// photos across the whole subtree under each child.
    ///
    /// The immediate-child segment is extracted and grouped entirely in
    /// SQL — via `length`/`substr`/`instr` on `relative_directory`, bound
    /// against the same `prefix` parameter used to compute their
    /// lengths — so a deep, wide subtree never returns one row per
    /// descendant directory to Swift, only one row per immediate child.
    /// `prefix` and `relative_directory` are both plain `String`s (never
    /// byte-sliced), and SQLite's `length`/`substr` count Unicode
    /// characters, not bytes, so multi-byte names split correctly.
    public func childDirectories(
        libraryID: LibraryID,
        parent: String
    ) throws -> [LibraryDirectoryNode] {
        try withLock {
            let prefix = parent.isEmpty ? "" : parent + "/"

            let rows = try database.query(
                """
                WITH bounds AS (
                    SELECT ? AS lib, ? AS excl_dir, ? AS prefix
                ),
                scored AS (
                    SELECT
                        CASE
                            WHEN instr(substr(photo.relative_directory, length(bounds.prefix) + 1), '/') > 0
                                THEN substr(
                                    photo.relative_directory, 1,
                                    length(bounds.prefix)
                                        + instr(substr(photo.relative_directory, length(bounds.prefix) + 1), '/')
                                        - 1
                                )
                            ELSE photo.relative_directory
                        END AS child_path,
                        bounds.prefix AS prefix
                    FROM photo, bounds
                    WHERE photo.library_id = bounds.lib
                      AND photo.relative_directory <> bounds.excl_dir
                      AND (
                        bounds.prefix = ''
                        OR substr(photo.relative_directory, 1, length(bounds.prefix)) = bounds.prefix
                      )
                )
                SELECT child_path, substr(child_path, length(prefix) + 1), COUNT(*)
                FROM scored
                GROUP BY child_path
                ORDER BY child_path;
                """,
                [
                    .text(libraryID.description),
                    .text(parent),
                    .text(prefix)
                ]
            ) { (path: $0.string(0), displayName: $0.string(1), count: Int($0.int(2))) }
            childDirectoriesRawRowCountHook?(rows.count)

            return rows.map { row in
                LibraryDirectoryNode(
                    libraryID: libraryID,
                    relativePath: row.path,
                    displayName: row.displayName,
                    childCount: row.count
                )
            }
        }
    }

    /// Wipes indexed content but keeps the file. Used by the rebuild path.
    public func removeAllPhotos(inLibrary libraryID: LibraryID) throws {
        try withLock {
            try database.run(
                "DELETE FROM photo WHERE library_id = ?;", [.text(libraryID.description)]
            )
        }
    }

    public func close() {
        withLock { database.close() }
    }

    private func attachKeywords(to assets: [PhotoAsset]) throws -> [PhotoAsset] {
        guard !assets.isEmpty else { return assets }
        let ids = assets.map { $0.id.description }
        let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ", ")
        let rows = try database.query(
            """
            SELECT photo_id, normalized, display_value
            FROM photo_keyword
            WHERE photo_id IN (\(placeholders))
            ORDER BY photo_id, normalized;
            """,
            ids.map(SQLiteValue.text)
        ) { (id: $0.string(0), keyword: PhotoKeyword(normalized: $0.string(1), displayValue: $0.string(2))) }

        var keywordsByID: [String: [PhotoKeyword]] = [:]
        for row in rows { keywordsByID[row.id, default: []].append(row.keyword) }
        return assets.map { asset in
            var copy = asset
            copy.keywords = keywordsByID[asset.id.description] ?? []
            return copy
        }
    }

    private static func photoAsset(from row: SQLiteRow) -> PhotoAsset {
        PhotoAsset(
            id: PhotoID(uuidString: row.string(0)) ?? PhotoID(),
            libraryID: LibraryID(uuidString: row.string(1)) ?? LibraryID(),
            relativePath: row.string(2),
            fingerprint: FileFingerprint(fileSize: row.int(3), edgeDigest: row.string(4)),
            metadata: RawMetadata(
                pixelWidth: Int(row.int(9)),
                pixelHeight: Int(row.int(10)),
                captureDate: row.date(5),
                cameraMake: row.optionalString(6),
                cameraModel: row.optionalString(7),
                lensModel: row.optionalString(8),
                isoSpeed: row.optionalInt(11).map(Int.init),
                shutterSpeed: row.optionalDouble(12),
                aperture: row.optionalDouble(13),
                orientation: row.optionalInt(14).map(Int.init),
                stackedPhotoCount: row.optionalInt(27).map(Int.init)
            ),
            status: PhotoStatus(rawValue: row.string(15)) ?? .pending,
            failureReason: row.optionalString(16),
            lastSeenAt: row.date(18) ?? Date(),
            hasEdits: row.bool(17),
            lastEditAt: row.date(19),
            variantOf: row.optionalString(20).flatMap(PhotoID.init(uuidString:)),
            variantName: row.optionalString(21),
            rating: Int(row.int(23)),
            colorLabel: row.optionalString(26).flatMap(PhotoColorLabel.init(rawValue:)),
            flag: PhotoFlag(rawValue: row.string(24)) ?? .none,
            curationMigrationPending: row.bool(25)
        )
    }
}

extension PhotoSort {
    /// Whether `PhotoIndexStore.page(matching:after:limit:)` lists `lhs` before
    /// `rhs`. Only for finding the place of one photo among rows already read;
    /// the index does the sorting.
    public func places(_ lhs: PhotoAsset, before rhs: PhotoAsset) -> Bool {
        switch self {
        case .captureDateDescending, .captureDateAscending:
            switch (lhs.metadata.captureDate, rhs.metadata.captureDate) {
            case (let left?, let right?) where left != right:
                return self == .captureDateAscending ? left < right : left > right
            case (.some, nil): return true
            case (nil, .some): return false
            default: break
            }
        case .filenameAscending, .filenameDescending:
            // The index compares the bytes of the names.
            let left = PhotoIndexStore.filenameSortKey(of: lhs).utf8, right = PhotoIndexStore.filenameSortKey(of: rhs).utf8
            if !left.elementsEqual(right) {
                return self == .filenameAscending
                    ? left.lexicographicallyPrecedes(right) : right.lexicographicallyPrecedes(left)
            }
        }
        return lhs.id.description < rhs.id.description
    }
}
