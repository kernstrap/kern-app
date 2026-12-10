import Foundation
import CryptoKit

// LOCAL PATCH 161. Every health figure the sync sends is sealed on the phone; hex and the proxy in front of it
// keep only what they need to sort and replace records (dates, metric names and units) beside ciphertext. The
// dashboard asks for a passphrase once and opens the records in the browser.
//
//   key     = PBKDF2-HMAC-SHA256(passphrase, "kern-dashboard-v1", 600 000 rounds), 32 bytes; built into the app
//             as `KernDashKey`
//   box     = base64(AES-256-GCM sealed box: 12-byte nonce | ciphertext | 16-byte tag) of the record's JSON,
//             with the record's kind and place as additional data ("day|2026-12-01", "points|2026-12-01",
//             "night|<id>", "workout|<id>", "watch|<id>"), so the server cannot swap one record for another
//   id      = hex HMAC-SHA256(SHA256("kern-ids" | key), kind | start time): a stable record name that does not
//             give the time away
//
enum KernSyncCrypt {
    static var key: SymmetricKey? {
        guard let text = Bundle.main.infoDictionary?["KernDashKey"] as? String, !text.hasPrefix("$("),
              let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), raw.count == 32
        else { return nil }
        return SymmetricKey(data: raw)
    }

    static func idKey(_ key: SymmetricKey) -> SymmetricKey {
        var data = Data("kern-ids".utf8)
        key.withUnsafeBytes { data.append(contentsOf: $0) }
        return SymmetricKey(data: Data(SHA256.hash(data: data)))
    }

    static func id(_ text: String, idKey: SymmetricKey) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: idKey).map { String(format: "%02x", $0) }.joined()
    }

    static func seal(_ object: Any, place: String, key: SymmetricKey) throws -> String {
        let json = try JSONSerialization.data(withJSONObject: object)
        return try AES.GCM.seal(json, using: key, authenticating: Data(place.utf8)).combined!.base64EncodedString()
    }

    /// The plaintext sync body (series, days, nights, workouts, watch nights) as the sealed v2 body.
    static func sealed(_ body: [String: Any], key: SymmetricKey) throws -> [String: Any] {
        let ids = idKey(key)
        var out: [String: Any] = ["v": 2, "device": body["device"] ?? "", "sentAt": body["sentAt"] ?? 0]

        // Metric names stay readable (the dashboard's list and the server's counts); the values go into one
        // box per day holding every metric's value for that day.
        var metrics: [[String: Any]] = [], perDay: [String: [String: Double]] = [:], full = false
        for series in body["series"] as? [[String: Any]] ?? [] {
            guard let mid = series["id"] as? String else { continue }
            var meta = series
            meta.removeValue(forKey: "points"); meta.removeValue(forKey: "full")
            metrics.append(meta)
            if series["full"] as? Bool == true { full = true }
            for point in series["points"] as? [[Any]] ?? [] {
                guard point.count == 2, let day = point[0] as? String, let value = (point[1] as? NSNumber)?.doubleValue
                else { continue }
                perDay[day, default: [:]][mid] = value
            }
        }
        out["metrics"] = metrics
        out["pointsFull"] = full
        out["points"] = try perDay.keys.sorted().map { day in
            ["day": day, "box": try seal(perDay[day]!, place: "points|" + day, key: key)]
        }

        out["days"] = try (body["days"] as? [[String: Any]] ?? []).compactMap { day -> [String: Any]? in
            guard let key2 = day["day"] as? String else { return nil }
            return ["day": key2, "box": try seal(day, place: "day|" + key2, key: key)]
        }

        // Nights: the server replaces every night waking from `nightsFrom` on with the ones sent.
        let nights = body["nights"] as? [[String: Any]] ?? []
        out["nights"] = try nights.compactMap { night -> [String: Any]? in
            guard let start = night["startTs"] as? Int, let wake = night["wakeDay"] as? String else { return nil }
            let rid = id("night|\(start)", idKey: ids)
            return ["id": rid, "wakeDay": wake, "box": try seal(night, place: "night|" + rid, key: key)]
        }
        if let from = body["nightsFrom"] as? String { out["nightsFrom"] = from }

        if let workouts = body["workouts"] as? [[String: Any]], let from = body["workoutsFromDay"] as? String {
            out["workoutsFrom"] = from
            out["workouts"] = try workouts.compactMap { workout -> [String: Any]? in
                guard let start = workout["startTs"] as? Int, let day = workout["day"] as? String else { return nil }
                let rid = id("workout|\(start)|\(workout["sport"] ?? "")|\(workout["source"] ?? "")", idKey: ids)
                return ["id": rid, "day": day, "box": try seal(workout, place: "workout|" + rid, key: key)]
            }
        }

        if let watch = body["watchNights"] as? [[String: Any]] {
            out["watchNights"] = try watch.compactMap { night -> [String: Any]? in
                guard let start = night["startTs"] as? Int else { return nil }
                let rid = id("watch|\(start)", idKey: ids)
                return ["id": rid, "box": try seal(night, place: "watch|" + rid, key: key)]
            }
        }
        return out
    }
}
