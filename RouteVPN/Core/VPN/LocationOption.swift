// SPDX-License-Identifier: MIT

import Foundation

/// How busy a region is.
enum ServerLoad: String {
    case low, medium, high
}

/// One location: AUTO or a region from `GET /vpn/servers`.
struct LocationOption: Equatable, Identifiable {
    static let auto = LocationOption(code: RegionCode.auto, countryCode: "")

    /// AUTO or the region code sent with connect.
    let code: String
    /// ISO alpha-2 in upper case; empty for AUTO.
    let countryCode: String
    var cities: [String] = []
    /// Several regions share the country, so their names show the city.
    var withCity = false
    var load: ServerLoad?

    var id: String { code }
    var isAuto: Bool { code == RegionCode.auto }

    /// The region's cities, or its code in capitals when the Core sent none.
    var cityLabel: String {
        cities.compactMap(\.nonBlank).joined(separator: ", ").nonBlank ?? code.uppercased()
    }

    /// The first city, or nil when it is named like its country (Singapore).
    var distinctCity: String? {
        guard let city = cities.first?.nonBlank else { return nil }
        return city == Self.countryName(countryCode, Locale(identifier: "en")) ? nil : city
    }

    /// "Singapore", or "United States · New York" when `withCity`; empty for AUTO.
    func name(_ locale: Locale) -> String {
        guard !isAuto else { return "" }
        let country = Self.countryName(countryCode, locale) ?? (countryCode.nonBlank ?? code.uppercased())
        guard withCity, let city = cities.first?.nonBlank else { return country }
        return country + " · " + city
    }

    /// A remembered region the list does not contain (yet).
    static func unlisted(_ code: String) -> LocationOption {
        code == RegionCode.auto ? auto : LocationOption(code: code, countryCode: code.prefix(2).uppercased())
    }

    static func countryName(_ code: String, _ locale: Locale) -> String? {
        guard code.count == 2, let name = locale.localizedString(forRegionCode: code)?.nonBlank,
              name.uppercased() != code.uppercased() else { return nil }
        return name
    }

    /// AUTO first, then the server's regions in its order (bad or repeated codes skipped).
    static func options(_ regions: [Region]) -> [LocationOption] {
        var seen: Set<String> = []
        let usable = regions.filter {
            let code = RegionCode.normalize($0.code)
            return code != RegionCode.auto && seen.insert(code).inserted
        }
        let perCountry = Dictionary(grouping: usable) { $0.countryCode.uppercased() }
        return [auto] + usable.map { region in
            let country = region.countryCode.uppercased()
            return LocationOption(
                code: RegionCode.normalize(region.code), countryCode: country, cities: region.cities,
                withCity: (perCountry[country]?.count ?? 0) > 1, load: region.load.flatMap { ServerLoad(rawValue: $0.lowercased()) }
            )
        }
    }
}

/// One row of the location sheet.
enum LocationRow: Equatable, Identifiable {
    case auto(selected: Bool)
    case recentHeader
    case allHeader
    /// A region picked before (not the selected one).
    case recent(LocationOption)
    /// With one region the row picks it; with several it opens or closes their list.
    case country(code: String, name: String, regions: [LocationOption], expanded: Bool, selected: Bool)
    case city(LocationOption, selected: Bool)
    case noMatch(String)

    var id: String {
        switch self {
        case .auto: return "auto"
        case .recentHeader: return "header-recent"
        case .allHeader: return "header-all"
        case .recent(let option): return "recent-" + option.code
        case .country(let code, _, _, _, _): return "country-" + code
        case .city(let option, _): return "city-" + option.code
        case .noMatch: return "no-match"
        }
    }
}

/// The rows of the location sheet: AUTO, the recent regions, then the countries by name.
enum LocationList {
    static func rows(
        options: [LocationOption], selected: String, recent: [String], query: String,
        expanded: Set<String>, locale: Locale
    ) -> [LocationRow] {
        let regions = options.filter { !$0.isAuto }
        let needle = normalize(query)
        let countries = Dictionary(grouping: regions, by: \.countryCode).map { code, list in
            (code: code, name: LocationOption.countryName(code, locale) ?? code,
             regions: list.sorted { compare($0.cityLabel, $1.cityLabel, locale) })
        }.sorted { compare($0.name, $1.name, locale) }

        var rows: [LocationRow] = []
        if needle.isEmpty {
            rows.append(.auto(selected: selected == RegionCode.auto))
            let picked = recent.filter { $0 != selected }.compactMap { code in regions.first { $0.code == code } }
            if !picked.isEmpty { rows.append(.recentHeader) }
            rows += picked.map { .recent($0) }
            if !countries.isEmpty { rows.append(.allHeader) }
        }
        var found = false
        for country in countries {
            let wholeCountry = needle.isEmpty || matches(country.code, country.name, needle)
            let visible = wholeCountry ? country.regions : country.regions.filter { matches($0, needle) }
            guard !visible.isEmpty else { continue }
            found = true
            // While searching every country is open, so matching cities show.
            let open = country.regions.count > 1 && (!needle.isEmpty || expanded.contains(country.code))
            rows.append(.country(
                code: country.code, name: country.name, regions: country.regions, expanded: open,
                selected: country.regions.contains { $0.code == selected }
            ))
            if open { rows += visible.map { .city($0, selected: $0.code == selected) } }
        }
        if !needle.isEmpty && !found {
            rows.append(.noMatch(query.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        return rows
    }

    private static func compare(_ first: String, _ second: String, _ locale: Locale) -> Bool {
        first.compare(second, options: [.caseInsensitive, .diacriticInsensitive], range: nil, locale: locale) == .orderedAscending
    }

    private static func matches(_ code: String, _ name: String, _ needle: String) -> Bool {
        normalize(code) == needle || normalize(name).contains(needle)
            || normalize(LocationOption.countryName(code, Locale(identifier: "en")) ?? "").contains(needle)
    }

    private static func matches(_ option: LocationOption, _ needle: String) -> Bool {
        option.code.hasPrefix(needle) || option.cities.contains { normalize($0).contains(needle) }
    }

    private static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
