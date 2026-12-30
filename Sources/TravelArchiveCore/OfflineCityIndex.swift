import Foundation
import Darwin

/// Bundled offline reverse-geocoding index built from GeoNames cities500
/// (worldwide populated places above 500 residents or administrative seats).
/// Coordinates are matched locally: no network request and no coordinate leave
/// the Mac. The nearest city within 150 km is returned; among cities no more
/// than 10 km farther than the closest one, the most populous is preferred so
/// a photo taken near an airport or district still gets a recognizable label.
public enum OfflineCityIndex {
    public struct City: Sendable {
        let latitude: Double
        let longitude: Double
        let population: Int
        let label: String
    }

    private struct Index: Sendable {
        let citiesByCell: [Cell: [City]]
        let cityCount: Int
    }

    private struct Cell: Hashable, Sendable {
        let latitude: Int
        let longitude: Int
    }

    private static let maximumDistanceKm = 150.0
    private static let prominenceKm = 10.0

    public static var cityCount: Int { loaded.cityCount }
    public static var isAvailable: Bool { loaded.cityCount > 0 }

    public static func lookup(_ coordinate: GeoCoordinate) -> String? {
        let index = loaded
        guard index.cityCount > 0 else { return nil }
        let latCell = Int(floor(coordinate.latitude))
        let cosLatitude = max(cos(coordinate.latitude * .pi / 180), 0.05)
        let lonRadius = Int(ceil(maximumDistanceKm / (111.0 * cosLatitude))) + 1
        var candidates: [(city: City, distance: Double)] = []
        for dLat in -2...2 {
            for dLon in -lonRadius...lonRadius {
                let cell = Cell(latitude: latCell + dLat, longitude: Int(floor(coordinate.longitude)) + dLon)
                guard let cities = index.citiesByCell[cell] else { continue }
                for city in cities {
                    let distance = Self.distanceKm(coordinate, city)
                    guard distance <= maximumDistanceKm else { continue }
                    candidates.append((city, distance))
                }
            }
        }
        guard !candidates.isEmpty else { return nil }
        let nearest = candidates.min { $0.distance < $1.distance }!
        var chosen = nearest
        for candidate in candidates where candidate.distance <= nearest.distance + prominenceKm {
            if candidate.city.population > chosen.city.population ||
                (candidate.city.population == chosen.city.population && candidate.distance < chosen.distance) {
                chosen = candidate
            }
        }
        return chosen.city.label
    }

    private static func distanceKm(_ coordinate: GeoCoordinate, _ city: City) -> Double {
        let earthRadius = 6_371.0088
        let lat1 = coordinate.latitude * .pi / 180
        let lat2 = city.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (city.longitude - coordinate.longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadius * asin(min(1, sqrt(max(0, a))))
    }

    private static let loaded: Index = {
        guard let url = resourceURL(), let text = try? String(contentsOf: url, encoding: .utf8) else {
            return Index(citiesByCell: [:], cityCount: 0)
        }
        return parse(text)
    }()

    private static func resourceURL() -> URL? {
        if let url = Bundle.main.url(forResource: "offline-cities", withExtension: "txt") { return url }
        let candidates = [
            URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .appendingPathComponent("Resources/offline-cities.txt"),
            Bundle.main.resourceURL?.appendingPathComponent("offline-cities.txt")
        ]
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func parse(_ text: String) -> Index {
        var countries: [String: String] = [:]
        var admin1: [String: String] = [:]
        var cityRows: [(latitude: Double, longitude: Double, country: String, admin1: String, population: Int, name: String)] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard !line.hasPrefix("#") else { continue }
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let kind = columns.first else { continue }
            switch kind {
            case "C" where columns.count == 3:
                countries[columns[1]] = columns[2]
            case "A" where columns.count == 3:
                admin1[columns[1]] = columns[2]
            case "F" where columns.count == 7:
                guard let latitude = Double(columns[1]), let longitude = Double(columns[2]),
                      latitude.isFinite, longitude.isFinite, (-90...90).contains(latitude),
                      (-180...180).contains(longitude), let population = Int(columns[5]), population >= 0 else { continue }
                let name = columns[6].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                cityRows.append((latitude, longitude, columns[3], columns[4], population, name))
            default:
                continue
            }
        }
        var cells: [Cell: [City]] = [:]
        for row in cityRows {
            var parts: [String] = [countries[row.country] ?? row.country]
            if !row.admin1.isEmpty, let region = admin1["\(row.country).\(row.admin1)"], !region.isEmpty {
                parts.append(region)
            }
            parts.append(row.name)
            let city = City(latitude: row.latitude, longitude: row.longitude, population: row.population,
                            label: parts.joined(separator: " · "))
            let cell = Cell(latitude: Int(floor(row.latitude)), longitude: Int(floor(row.longitude)))
            cells[cell, default: []].append(city)
        }
        return Index(citiesByCell: cells, cityCount: cityRows.count)
    }
}
