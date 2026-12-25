import CryptoKit
import Foundation
import GRDB

/// How one photo-library state is stored: a small manifest that names shared parts.
///
/// `photo_album_catalog` keeps one row per library event (id, digest, clock). What that event showed is a
/// manifest of part ids in `photo_album_catalog_manifest`; a part is a run of photos, a list of runs, or one
/// album. Parts are keyed by the SHA-256 of their bytes, so a photo run or album that did not change is the
/// same part in every event and is written once. Runs end where a photo's own identifier says so, never at a
/// position, so inserting a photo in the middle of 80,000 rewrites one run and not everything after it.
/// Parts are only ever added.
///
/// Rows written before this form hold the whole library as JSON in `payload`. They stay readable, and are
/// converted one at a time (LocalStore.convertNextAlbumCatalog).
enum AlbumCatalogParts {
    /// Where an event's content is read from.
    enum Form: Int {
        case payloadUntilVerified = 0   // parts written; `payload` is still the record
        case parts = 1                  // `payload` is empty
        case payloadKept = 2            // parts did not reproduce it: `payload` stays the record
    }

    struct Manifest: Codable {
        let accessScope: String
        let observedAt: Date
        let photos: Int64?
        let albums: [Int64]
    }

    fileprivate struct AlbumPart: Codable {
        let id: String
        let name: String?
        let folderPath: [String]
        let sourceKind: String
        let runs: [Int64]
    }

    /// The parts of one event, as stored: decoded after the database accesses.
    struct Bodies {
        fileprivate let manifest: Manifest
        fileprivate let photoRuns: [String]?
        fileprivate let albums: [(part: AlbumPart, runs: [String])]
    }

    static func createTables(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE photo_album_catalog_part (
                id INTEGER PRIMARY KEY, digest BLOB NOT NULL UNIQUE, body TEXT NOT NULL);
            CREATE TABLE photo_album_catalog_manifest (
                catalogRowId INTEGER PRIMARY KEY, body TEXT NOT NULL, form INTEGER NOT NULL);
            """)
    }

    // MARK: Write

    /// A state with its photo runs already encoded and hashed. Building it is the slow part and needs no
    /// database, so nothing else waits for it.
    struct Prepared {
        fileprivate typealias Part = (digest: Data, body: String)
        fileprivate let catalog: LocalAlbumCatalog
        fileprivate let photos: [Part]?
        fileprivate let albums: [[Part]]
    }

    static func prepare(_ catalog: LocalAlbumCatalog) throws -> Prepared {
        let encoder = sortedEncoder()
        func runs(_ photos: [LocalAlbumPhoto]) throws -> [Prepared.Part] {
            var parts: [Prepared.Part] = [], start = 0
            for index in photos.indices where endsRun(photos[index]) || index - start == 511 || index == photos.count - 1 {
                parts.append(try part(Array(photos[start...index]), encoder))
                start = index + 1
            }
            return parts
        }
        return Prepared(catalog: catalog, photos: try catalog.photos.map(runs), albums: try catalog.albums.map { try runs($0.photos) })
    }

    /// Adds the parts not stored yet, and the manifest, in the caller's transaction.
    static func store(_ prepared: Prepared, rowId: Int64, form: Form, in db: Database) throws {
        let encoder = sortedEncoder(), catalog = prepared.catalog
        func add(_ part: Prepared.Part) throws -> Int64 {
            if let id = try Int64.fetchOne(db.cachedStatement(sql: "SELECT id FROM photo_album_catalog_part WHERE digest=?"),
                                          arguments: [part.digest]) { return id }
            try db.cachedStatement(sql: "INSERT INTO photo_album_catalog_part(digest,body) VALUES (?,?)")
                .execute(arguments: [part.digest, part.body])
            return db.lastInsertedRowID
        }
        let manifest = Manifest(accessScope: catalog.accessScope, observedAt: catalog.observedAt,
            photos: try prepared.photos.map { try add(part($0.map(add), encoder)) },
            albums: try zip(catalog.albums, prepared.albums).map { album, runs in
                try add(part(AlbumPart(id: album.id, name: album.name, folderPath: album.folderPath, sourceKind: album.sourceKind,
                                       runs: runs.map(add)), encoder))
            })
        try db.execute(sql: "INSERT OR REPLACE INTO photo_album_catalog_manifest(catalogRowId,body,form) VALUES (?,?,?)",
            arguments: [rowId, String(decoding: try encoder.encode(manifest), as: UTF8.self), form.rawValue])
    }

    private static func sortedEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static func part<T: Encodable>(_ value: T, _ encoder: JSONEncoder) throws -> Prepared.Part {
        let body = try encoder.encode(value)
        return (Data(SHA256.hash(data: body)), String(decoding: body, as: UTF8.self))
    }

    /// About one photo in 64 ends a run. FNV-1a, because Swift's own hash changes at every launch.
    private static func endsRun(_ photo: LocalAlbumPhoto) -> Bool {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in photo.localIdentifier.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return (hash >> 32) & 63 == 0
    }

    // MARK: Read

    static func form(_ rowId: Int64, in db: Database) throws -> Form? {
        try Int.fetchOne(db, sql: "SELECT form FROM photo_album_catalog_manifest WHERE catalogRowId=?", arguments: [rowId]).flatMap(Form.init)
    }

    private static func manifest(_ rowId: Int64, in db: Database) throws -> Manifest {
        guard let body = try String.fetchOne(db, sql: "SELECT body FROM photo_album_catalog_manifest WHERE catalogRowId=?", arguments: [rowId])
        else { throw CocoaError(.coderValueNotFound) }
        return try JSONDecoder().decode(Manifest.self, from: Data(body.utf8))
    }

    /// Read a few parts at a time, so nothing else waits for a whole library. Safe between accesses because an
    /// event's manifest does not change and parts are only ever added.
    /// `library: false` leaves out the list of every photo, which the album sync does not need.
    static func bodies(_ rowId: Int64, library: Bool = true, from queue: DatabaseQueue) throws -> Bodies {
        func bodies(_ ids: [Int64]) throws -> [String] {
            try stride(from: 0, to: ids.count, by: 128).flatMap { start in
                try queue.read { db in try ids[start..<min(start + 128, ids.count)].map { try body($0, in: db) } }
            }
        }
        func decoded<T: Decodable>(_ type: T.Type, _ body: String) throws -> T { try JSONDecoder().decode(type, from: Data(body.utf8)) }
        let manifest = try queue.read { try manifest(rowId, in: $0) }
        let photoRuns = try (library ? manifest.photos : nil).map { id in
            try bodies(bodies([id]).flatMap { try decoded([Int64].self, $0) })
        }
        let albums = try bodies(manifest.albums).map { try decoded(AlbumPart.self, $0) }
        var runs = try bodies(albums.flatMap(\.runs))[...]
        return Bodies(manifest: manifest, photoRuns: photoRuns, albums: albums.map { album in
            defer { runs = runs.dropFirst(album.runs.count) }
            return (album, Array(runs.prefix(album.runs.count)))
        })
    }

    static func decode(_ bodies: Bodies) throws -> LocalAlbumCatalog {
        LocalAlbumCatalog(accessScope: bodies.manifest.accessScope, observedAt: bodies.manifest.observedAt,
                          albums: try bodies.albums.map(decode), photos: try bodies.photoRuns.map(decode))
    }

    private static func body(_ id: Int64, in db: Database) throws -> String {
        guard let body = try String.fetchOne(db.cachedStatement(sql: "SELECT body FROM photo_album_catalog_part WHERE id=?"), arguments: [id])
        else { throw CocoaError(.coderValueNotFound) }
        return body
    }

    private static func decode(_ album: (part: AlbumPart, runs: [String])) throws -> LocalPhotoAlbum {
        LocalPhotoAlbum(id: album.part.id, name: album.part.name, folderPath: album.part.folderPath,
                        sourceKind: album.part.sourceKind, photos: try decode(album.runs))
    }

    /// Runs are JSON arrays; joined into one array they decode in a single pass.
    private static func decode(_ runs: [String]) throws -> [LocalAlbumPhoto] {
        var joined = Data(capacity: runs.reduce(2) { $0 + $1.utf8.count })
        joined.append(UInt8(ascii: "["))
        for (index, run) in runs.enumerated() {
            if index > 0 { joined.append(UInt8(ascii: ",")) }
            joined.append(contentsOf: run.utf8.dropFirst().dropLast())
        }
        joined.append(UInt8(ascii: "]"))
        return try JSONDecoder().decode([LocalAlbumPhoto].self, from: joined)
    }
}
