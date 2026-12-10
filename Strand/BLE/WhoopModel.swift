import CoreBluetooth
import WhoopProtocol
import WhoopStore   // LOCAL PATCH 231: `PairedDevice.withoutBrand`

/// Which strap the user is pairing. The user pick remains the preferred scan target so we look for
/// exactly one device family instead of guessing (a WHOOP 4.0 scan finds a WHOOP 4 fast) but a scan
/// that finds nothing rotates to the other family (`fallbackScanModel`) in case the persisted
/// preference went stale after an update or restore.
public enum WhoopModel: String, CaseIterable, Identifiable, Hashable {
    case whoop4   = "WHOOP 4.0"
    case whoop5mg = "WHOOP 5.0 / MG"

    public var id: String { rawValue }
    /// LOCAL PATCH 231: what a person sees ("Gen 4", "Gen 5"); the raw value stays the stored key and is never shown.
    public var displayName: String {
        switch self {
        case .whoop4: return String(localized: "Gen 4")
        case .whoop5mg: return String(localized: "Gen 5")
        }
    }

    /// The OTHER WHOOP family to try when a service-filtered scan for this model finds nothing. A
    /// stale/missing persisted preference (after an update or a state restore) can point the scan at
    /// the wrong service, so it runs forever with the strap sitting right there; rotating to the other
    /// family (and persisting whichever one actually advertises) recovers reconnect automatically.
    var fallbackScanModel: WhoopModel {
        switch self {
        case .whoop4:   return .whoop5mg
        case .whoop5mg: return .whoop4
        }
    }

    /// The protocol-layer device family this model maps to: drives framing (CRC8 vs CRC16),
    /// characteristic UUIDs, and the CLIENT_HELLO handshake.
    public var deviceFamily: DeviceFamily {
        switch self {
        case .whoop4:   return .whoop4
        case .whoop5mg: return .whoop5
        }
    }

    /// The model the user last chose, read from the same key the pickers write
    /// (`@AppStorage("selectedWhoopModel")`). Used as the default for scans the user didn't
    /// directly trigger (BLE state restoration, power-on reconnect) so those look for the right
    /// strap after a relaunch instead of falling back to WHOOP 4.0.
    public static var persisted: WhoopModel {
        UserDefaults.standard.string(forKey: "selectedWhoopModel").flatMap(WhoopModel.init(rawValue:)) ?? .whoop4
    }

    /// The BLE service to scan for, and to discover after connecting, for this model.
    /// These mirror `BLEManager.customService` / `BLEManager.whoop5Service` (kept inline here so
    /// the enum stays nonisolated, `BLEManager` is `@MainActor`). CBUUID compares by value, so
    /// these match the manager's constants in every `switch`/scan filter.
    public var scanService: CBUUID {
        switch self {
        case .whoop4:   return CBUUID(string: "61080001-8d6d-82b8-614a-1c8cb0f8dcc6")
        case .whoop5mg: return CBUUID(string: "fd4b0001-cce1-4033-93ce-002d5875f58a")
        }
    }
}

/// LOCAL PATCH 231: a strap or device name as a person sees it. Straps advertise themselves as "WHOOP 4C0123…" and
/// the device registry stores labels such as "WHOOP 4.0"; Kern names neither brand on screen. Every name a strap or
/// the registry supplies goes through here before it is shown.
public enum StrapDisplayName {
    public static func clean(_ name: String?) -> String? {
        guard let name else { return nil }
        return clean(name)
    }

    public static func clean(_ name: String) -> String {
        PairedDevice.withoutBrand(name)   // one rule for the registry and the strap's own name
    }
}
