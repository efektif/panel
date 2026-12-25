import Foundation

/// Kept on the device: no place lookup leaves it. The Linux client's
/// `lib/cities.js` carries the same list.
public enum Cities {
    static let all: [(String, Double, Double, String)] = [
        ("Jakarta", -6.1754, 106.8272, "Asia/Jakarta"),
        ("Bandung", -6.9175, 107.6191, "Asia/Jakarta"),
        ("Bekasi", -6.2383, 106.9756, "Asia/Jakarta"),
        ("Bogor", -6.5971, 106.8060, "Asia/Jakarta"),
        ("Depok", -6.4025, 106.7942, "Asia/Jakarta"),
        ("Tangerang", -6.1783, 106.6319, "Asia/Jakarta"),
        ("Cirebon", -6.7320, 108.5523, "Asia/Jakarta"),
        ("Semarang", -6.9667, 110.4167, "Asia/Jakarta"),
        ("Surakarta", -7.5755, 110.8243, "Asia/Jakarta"),
        ("Yogyakarta", -7.7956, 110.3695, "Asia/Jakarta"),
        ("Surabaya", -7.2575, 112.7521, "Asia/Jakarta"),
        ("Malang", -7.9666, 112.6326, "Asia/Jakarta"),
        ("Serang", -6.1201, 106.1503, "Asia/Jakarta"),
        ("Bandar Lampung", -5.3971, 105.2668, "Asia/Jakarta"),
        ("Palembang", -2.9761, 104.7754, "Asia/Jakarta"),
        ("Padang", -0.9471, 100.4172, "Asia/Jakarta"),
        ("Pekanbaru", 0.5071, 101.4478, "Asia/Jakarta"),
        ("Batam", 1.1301, 104.0529, "Asia/Jakarta"),
        ("Medan", 3.5952, 98.6722, "Asia/Jakarta"),
        ("Banda Aceh", 5.5483, 95.3238, "Asia/Jakarta"),
        ("Pontianak", -0.0263, 109.3425, "Asia/Pontianak"),
        ("Banjarmasin", -3.3186, 114.5944, "Asia/Makassar"),
        ("Balikpapan", -1.2379, 116.8529, "Asia/Makassar"),
        ("Samarinda", -0.5022, 117.1536, "Asia/Makassar"),
        ("Denpasar", -8.6705, 115.2126, "Asia/Makassar"),
        ("Mataram", -8.5833, 116.1167, "Asia/Makassar"),
        ("Kupang", -10.1772, 123.6070, "Asia/Makassar"),
        ("Makassar", -5.1477, 119.4327, "Asia/Makassar"),
        ("Manado", 1.4748, 124.8421, "Asia/Makassar"),
        ("Palu", -0.8917, 119.8707, "Asia/Makassar"),
        ("Ambon", -3.6954, 128.1814, "Asia/Jayapura"),
        ("Jayapura", -2.5337, 140.7181, "Asia/Jayapura"),
        ("Kuala Lumpur", 3.1390, 101.6869, "Asia/Kuala_Lumpur"),
        ("Singapore", 1.3521, 103.8198, "Asia/Singapore"),
        ("Brunei", 4.9031, 114.9398, "Asia/Brunei"),
        ("Bangkok", 13.7563, 100.5018, "Asia/Bangkok"),
        ("Tokyo", 35.6762, 139.6503, "Asia/Tokyo"),
        ("Seoul", 37.5665, 126.9780, "Asia/Seoul"),
        ("Hong Kong", 22.3193, 114.1694, "Asia/Hong_Kong"),
        ("Sydney", -33.8688, 151.2093, "Australia/Sydney"),
        ("Melbourne", -37.8136, 144.9631, "Australia/Melbourne"),
        ("Dhaka", 23.8103, 90.4125, "Asia/Dhaka"),
        ("Delhi", 28.7041, 77.1025, "Asia/Kolkata"),
        ("Karachi", 24.8607, 67.0011, "Asia/Karachi"),
        ("Makkah", 21.3891, 39.8579, "Asia/Riyadh"),
        ("Madinah", 24.5247, 39.5692, "Asia/Riyadh"),
        ("Riyadh", 24.7136, 46.6753, "Asia/Riyadh"),
        ("Dubai", 25.2048, 55.2708, "Asia/Dubai"),
        ("Doha", 25.2854, 51.5310, "Asia/Qatar"),
        ("Cairo", 30.0444, 31.2357, "Africa/Cairo"),
        ("Istanbul", 41.0082, 28.9784, "Europe/Istanbul"),
        ("Berlin", 52.5200, 13.4050, "Europe/Berlin"),
        ("Amsterdam", 52.3676, 4.9041, "Europe/Amsterdam"),
        ("Paris", 48.8566, 2.3522, "Europe/Paris"),
        ("London", 51.5072, -0.1276, "Europe/London"),
        ("New York", 40.7128, -74.0060, "America/New_York"),
        ("Toronto", 43.6532, -79.3832, "America/Toronto"),
        ("Chicago", 41.8781, -87.6298, "America/Chicago"),
        ("Los Angeles", 34.0522, -118.2437, "America/Los_Angeles"),
    ]

    /// Matches a city name, or "latitude, longitude" for anywhere else, which
    /// uses this device's time zone.
    public static func search(_ query: String, zone: String = TimeZone.current.identifier) -> [PrayerLocation] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        let numbers = q.split(whereSeparator: { $0 == "," || $0 == " " }).map { Double($0) }
        if numbers.count == 2, let latitude = numbers[0], let longitude = numbers[1] {
            guard abs(latitude) <= 90, abs(longitude) <= 180 else { return [] }
            return [PrayerLocation(city: "\(latitude), \(longitude)", latitude: latitude, longitude: longitude, timezone: zone)]
        }
        func offset(_ name: String) -> Int? {
            let lower = name.lowercased()
            return lower.range(of: q).map { lower.distance(from: lower.startIndex, to: $0.lowerBound) }
        }
        return all.compactMap { city in offset(city.0).map { (at: $0, city: city) } }
            .enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }
            .prefix(4)
            .map { PrayerLocation(city: $0.element.city.0, latitude: $0.element.city.1, longitude: $0.element.city.2, timezone: $0.element.city.3) }
    }
}
