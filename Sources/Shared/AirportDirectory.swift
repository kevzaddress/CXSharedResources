import Foundation

/// Airport time zones are keyed by codes, never by display names or nearby cities.
final class AirportDirectory {
    static let shared = AirportDirectory()

    private var icaoToIATA: [String: String] = [:]
    private var knownIATA: Set<String> = []
    private var zones: [String: TimeZone] = [:]
    private var unresolved: [String: String] = [:]
    private var ambiguousICAO: Set<String> = []

    private init() {
        guard let airportsURL = resourceURL(named: "airports", extension: "json"),
              let zonesURL = resourceURL(named: "timezones", extension: "json"),
              let airportsData = try? Data(contentsOf: airportsURL),
              let zonesData = try? Data(contentsOf: zonesURL),
              let airports = try? JSONDecoder().decode([String: Airport].self, from: airportsData),
              let mapping = try? JSONDecoder().decode(ZoneFile.self, from: zonesData) else { return }
        configure(airports: airports.mapValues { $0.icao ?? "" },
                  timeZones: mapping.airports, unresolved: mapping.unresolvedAirports ?? [:])
    }

    /// Injectable catalogue for malformed-data and ambiguity regression tests.
    init(airports: [String: String], timeZones: [String: String], unresolved: [String: String] = [:]) {
        configure(airports: airports, timeZones: timeZones, unresolved: unresolved)
    }

    func timeZone(for airportCode: String) -> TimeZone? {
        guard let code = canonicalIATA(airportCode), unresolved[code] == nil else { return nil }
        return zones[code]
    }

    func timeZoneIssue(for airportCode: String) -> String? {
        guard timeZone(for: airportCode) == nil else { return nil }
        let code = Self.normalize(airportCode)
        guard let iata = canonicalIATA(code) else {
            return "Airport code \(code) is unknown or ambiguous. Check the IATA or ICAO code."
        }
        if unresolved[iata] != nil {
            return "The time zone for \(iata) is not verified. Check the airport code; if it is correct, contact support. Export is paused to protect the flight date."
        }
        return "The time zone for \(iata) is unavailable. Update the app and iOS or contact support. Export is paused to protect the flight date."
    }

    func iataCode(forICAO icao: String) -> String? {
        let code = Self.normalize(icao)
        return ambiguousICAO.contains(code) ? nil : icaoToIATA[code]
    }

    private func canonicalIATA(_ value: String) -> String? {
        let code = Self.normalize(value)
        if knownIATA.contains(code) { return code }
        return iataCode(forICAO: code)
    }

    private static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private func configure(airports: [String: String], timeZones: [String: String], unresolved: [String: String]) {
        for (iata, icao) in airports {
            let code = Self.normalize(iata)
            knownIATA.insert(code)
            let alias = Self.normalize(icao)
            guard !alias.isEmpty else { continue }
            if let existing = icaoToIATA[alias], existing != code { ambiguousICAO.insert(alias) }
            icaoToIATA[alias] = code
        }
        // Explicit unresolved status takes precedence over any stale zone entry.
        for (code, reason) in unresolved { self.unresolved[Self.normalize(code)] = reason }
        for (code, identifier) in timeZones {
            let key = Self.normalize(code)
            guard knownIATA.contains(key), let zone = TimeZone(identifier: identifier) else { continue }
            if let previous = zones[key], previous != zone {
                self.unresolved[key] = "Conflicting normalized airport codes."
            }
            zones[key] = zone
        }
    }

    private struct Airport: Decodable { let icao: String? }
    private struct ZoneFile: Decodable {
        let airports: [String: String]
        let unresolvedAirports: [String: String]?
    }

    private func resourceURL(named name: String, extension ext: String) -> URL? {
        var seen = Set<ObjectIdentifier>()
        var bundles: [Bundle] = []

        func append(_ bundle: Bundle) {
            let identifier = ObjectIdentifier(bundle)
            if !seen.contains(identifier) {
                seen.insert(identifier)
                bundles.append(bundle)
            }
        }

        append(Bundle.main)
        append(Bundle(for: Token.self))
        Bundle.allBundles.forEach(append)
        Bundle.allFrameworks.forEach(append)

        for bundle in bundles {
            if let url = bundle.url(forResource: name, withExtension: ext) {
                return url
            }
        }
        return nil
    }

    private final class Token {}
}
