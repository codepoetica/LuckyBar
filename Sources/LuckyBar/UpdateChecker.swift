import Combine
import Foundation

enum VersionCompare {
    /// Numeric-aware segment compare: missing or non-numeric segments count as 0,
    /// so 0.10.0 > 0.9.0 and "v0.4" equals "0.4.0".
    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        func segments(_ version: String) -> [Int] {
            version.dropFirst(version.hasPrefix("v") ? 1 : 0)
                .split(separator: ".").map { Int($0) ?? 0 }
        }
        let left = segments(a), right = segments(b)
        for i in 0..<max(left.count, right.count) {
            let l = i < left.count ? left[i] : 0
            let r = i < right.count ? right[i] : 0
            if l < r { return .orderedAscending }
            if l > r { return .orderedDescending }
        }
        return .orderedSame
    }
}

/// Checks the fork's GitHub releases for a newer version. URLSession follows
/// releases/latest's 302, so the final URL's last path component is the tag —
/// the api.github.com route is rate-limited from shared IPs, and 404 just
/// means "no release yet". Every failure is silent; this check is a courtesy.
final class UpdateChecker: ObservableObject {
    @Published private(set) var newerVersion: String?
    @Published private(set) var isChecking = false

    private static let throttleKey = "lastUpdateCheck"
    private static let throttleSeconds: TimeInterval = 7 * 24 * 3600
    private static let releasesURL = URL(string: "https://github.com/codepoetica/LuckyBar/releases/latest")!

    func checkIfNeeded(now: Date = Date()) {
        guard Self.shouldCheck(last: UserDefaults.standard.double(forKey: Self.throttleKey), now: now)
        else { return }
        checkNow()
    }

    /// Throttle decision, extracted for tests.
    static func shouldCheck(last: TimeInterval, now: Date) -> Bool {
        now.timeIntervalSince1970 - last > throttleSeconds
    }

    func checkNow() {
        guard !isChecking else { return }
        isChecking = true
        var request = URLRequest(url: Self.releasesURL)
        request.timeoutInterval = 10
        URLSession.shared.dataTask(with: request) { [weak self] _, response, _ in
            DispatchQueue.main.async {
                self?.isChecking = false
                // Only a completed answer (200/404) silences the next check; a failed
                // request must not suppress update notices for a week (review Important 6).
                if let http = response as? HTTPURLResponse {
                    UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.throttleKey)
                    guard http.statusCode == 200,
                          let tag = response?.url?.path.split(separator: "/").last.map(String.init),
                          tag.hasPrefix("v") || tag.hasPrefix("V") else { return }
                    let version = String(tag.dropFirst())
                    guard let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                          VersionCompare.compare(version, current) == .orderedDescending else { return }
                    self?.newerVersion = version
                }
            }
        }.resume()
    }
}
