// StartCar.swift: the writes behind "add your car". start_my_vehicle(p_text) starts one private car from one line;
// file_my_photos(p_vehicle_id, p_image_ids) puts the photos the person picked on it. The server decides both.
// record_garage_owner_correction keeps "This is my car" about a car Nuke already holds, as that person's own statement.

import Foundation
import Supabase

struct StartCarReply: Decodable, Equatable {
    let status: String
    let vehicle_id: String?

    /// The car to carry on with, when there is one that is theirs.
    var mine: String? { ["started", "yours"].contains(status) ? vehicle_id : nil }

    /// What to say when there is not.
    var message: String? {
        switch status {
        case "started", "yours": return nil
        case "on_record": return "That car is already on Nuke."
        case "vin_not_found": return "We don't have that VIN. Type the year, make and model instead."
        case "needs_year": return "Add the year, like 1995 Land Rover Defender 90."
        case "needs_make": return "We don't know that make. Check the spelling."
        case "needs_model": return "Add the model, like Defender 90."
        case "too_many": return "That's five cars this hour. Try again later."
        default: return "We couldn't read that. Type the year, make and model."
        }
    }
}

struct FiledPhotos: Decodable, Equatable {
    struct Photo: Decodable, Equatable { let image_id: String; let status: String }
    let photos: [Photo]
    var onCar: Set<String> { Set(photos.filter { $0.status == "filed" || $0.status == "already" }.map { $0.image_id.lowercased() }) }
}

enum StartCar {
    /// What the person typed before signing in, kept for the page after it.
    static let pendingTextKey = "startCar.pendingText"
    /// The part of it the start page can use: a link or a VIN can't add a car, so neither is carried over.
    static func carried(_ text: String) -> String { UniversalSearch.isLinkOrVIN(text) ? "" : text }
    static func seenKey(_ userId: String) -> String { "startCar.seen.\(userId)" }

    static func start(_ text: String) async throws -> StartCarReply {
        try await SupabaseService.client.rpc("start_my_vehicle", params: ["p_text": text]).execute().value
    }

    /// Send one picked photo and return its row id. The same photo sent again lands on the same row.
    static func send(_ photo: PickedPhoto.Ready, userId: String, using client: SupabaseClient = SupabaseService.client,
                     currentUser: () -> String? = { SupabaseService.currentUserId }) async throws -> String {
        let hash = SupabaseService.sha256Hex(photo.data)
        let meta = PhotoMeta(assetIdentifier: "picked:\(hash)", filename: photo.filename, creationDate: nil,
                             exifCaptureDate: photo.takenAt, latitude: nil, longitude: nil,
                             cameraMake: photo.cameraMake, cameraModel: photo.cameraModel, sourceType: "picked")
        let row = try SupabaseService.buildImageRow(meta: meta, userId: userId, byteCount: photo.data.count,
                                                    sha256: hash, appleMLLabels: [], using: client)
        guard let id = row.id else { throw PickedPhoto.Failure.unreadable }
        _ = try await SupabaseService.uploadPhoto(data: photo.data, meta: meta, userId: userId,
                                                  uploadPixels: true, appleMLLabels: [], using: client, currentUser: currentUser)
        return id.uuidString.lowercased()
    }

    static func file(_ imageIds: [String], on vehicleId: String, using client: SupabaseClient = SupabaseService.client) async throws -> FiledPhotos {
        struct Params: Encodable { let p_vehicle_id: String; let p_image_ids: [String] }
        return try await client
            .rpc("file_my_photos", params: Params(p_vehicle_id: vehicleId, p_image_ids: imageIds)).execute().value
    }

    /// One private statement, in the shape the server takes it: every key present, unknown dates as null.
    struct OwnerClaim: Encodable {
        let p_user_id: String
        let p_vehicle_id: String
        let p_request_id: String
        /// Their earlier statement on this car, which this one replaces.
        let p_supersedes: String?
        let p_source_excerpt = "This is my car"
        let p_correction: [String: AnyJSON] = ["relationship": .object([
            "roles": .array([.string("owner_current")]), "ownership_denied": .bool(false), "title_status": .string("unknown"),
            "disputed": .bool(false), "start_date": .null, "end_date": .null,
        ])]
    }

    /// "This is my car", said about a car Nuke already holds. It puts the car in that person's garage; the car's owner,
    /// its page and who can see it stay as they are. Said twice, it is still one statement.
    static func claim(_ vehicleId: String, userId: String, using client: SupabaseClient = SupabaseService.client) async throws {
        let said: [GarageOwnerCorrection] = try await client
            .rpc(GarageReaders.correctionsName, params: ["p_user_id": userId])
            .eq("vehicle_id", value: vehicleId)
            .execute().value
        let earlier = said.first { $0.correction.relationship != nil }
        if earlier?.correction.relationship?.saysMine == true { return }
        try await client.rpc("record_garage_owner_correction",
            params: OwnerClaim(p_user_id: userId, p_vehicle_id: vehicleId, p_request_id: UUID().uuidString, p_supersedes: earlier?.id)).execute()
    }
}
