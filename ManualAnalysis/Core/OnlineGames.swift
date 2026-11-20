import Foundation

/// Your own games from the public chess.com, lichess and worldchess.com APIs — the
/// same endpoints and the same manners as the backend's downloaders
/// (`apps/chess/{chesscom,lichess,worldchess}/downloader.py`): a descriptive
/// User-Agent, 30 s per request, retries with backoff on transport errors and
/// 5xx, a 429 honoured (chess.com's Retry-After, lichess's full minute), 404 =
/// no such player. No login, no analysis — the PGNs exactly as the sites hand
/// them out (any `[%eval]` tags are dropped by the PGN parser).
enum OnlineGames {
    enum Site: String, CaseIterable, Identifiable, Sendable {
        case chesscom = "chess.com", lichess, worldchess = "worldchess.com"

        var id: String { rawValue }

        /// What the identifier is on this site.
        var identifierLabel: String {
            self == .worldchess ? "username or player id" : "username"
        }
    }

    struct FetchError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    typealias Progress = @MainActor (String) -> Void

    private static let userAgent = "ThinkFirst/1.0 (ManualAnalysis; personal game review of the user's own games)"
    private static let maxAttempts = 5
    private static let retryAfterCap: TimeInterval = 120
    private static let lichessRateLimitWait: TimeInterval = 60
    private static let worldchessPGNPause: TimeInterval = 0.3

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 60 * 30      // a full lichess history streams slowly
        return URLSession(configuration: c)
    }()

    // MARK: HTTP with the backend's retry policy

    private enum Outcome { case ok(Data, etag: String?), notFound, unchanged }

    /// ETags of chess.com monthly archives seen on refresh: an unchanged month answers 304.
    private static let etagsKey = "chesscomETags"
    private static var etags: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: etagsKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: etagsKey) }
    }

    private static func get(_ url: URL, accept: String, site: Site, etag: String? = nil, progress: Progress? = nil) async throws -> Outcome {
        var attempt = 0
        var lastError: Error?
        while attempt < maxAttempts {
            try Task.checkCancellation()
            attempt += 1
            var req = URLRequest(url: url)
            req.setValue(accept, forHTTPHeaderField: "Accept")
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            if let etag { req.setValue(etag, forHTTPHeaderField: "If-None-Match") }
            do {
                let (data, response) = try await session.data(for: req)
                guard let http = response as? HTTPURLResponse else { throw FetchError(message: "No response from \(site.rawValue).") }
                switch http.statusCode {
                case 200..<300:
                    return .ok(data, etag: http.value(forHTTPHeaderField: "ETag"))
                case 304:
                    return .unchanged
                case 404:
                    return .notFound
                case 429, 500...:
                    let wait: TimeInterval
                    if http.statusCode == 429, site == .lichess {
                        wait = lichessRateLimitWait
                    } else if let ra = retryAfter(http.value(forHTTPHeaderField: "Retry-After")) {
                        wait = min(ra, retryAfterCap)
                    } else {
                        wait = min(30, pow(2, Double(attempt - 1)))
                    }
                    lastError = FetchError(message: "\(site.rawValue) answered HTTP \(http.statusCode).")
                    Log.net.warning("\(site.rawValue, privacy: .public) \(http.statusCode) for \(url.absoluteString, privacy: .public) — attempt \(attempt) of \(Self.maxAttempts)")
                    guard attempt < maxAttempts else { break }
                    await progress?("\(site.rawValue) says \(http.statusCode == 429 ? "slow down" : "server error") — waiting \(Int(wait)) s (attempt \(attempt) of \(maxAttempts))…")
                    try await Task.sleep(for: .seconds(wait))
                    continue
                default:
                    throw FetchError(message: "\(site.rawValue) answered HTTP \(http.statusCode).")
                }
            } catch let e as FetchError {
                throw e
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Transport error: back off and retry.
                Log.net.warning("\(site.rawValue, privacy: .public) transport error: \(error.localizedDescription, privacy: .public)")
                lastError = FetchError(message: "Could not reach \(site.rawValue): \(error.localizedDescription)")
                guard attempt < maxAttempts else { break }
                try await Task.sleep(for: .seconds(min(30, pow(2, Double(attempt - 1)))))
            }
        }
        throw lastError ?? FetchError(message: "Could not reach \(site.rawValue).")
    }

    /// RFC 9110 Retry-After: seconds or an HTTP-date.
    static func retryAfter(_ value: String?) -> TimeInterval? {
        guard let v = value?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
        if let secs = Double(v) { return max(0, secs) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let when = f.date(from: v) { return max(0, when.timeIntervalSinceNow) }
        return nil
    }

    // MARK: Entry point

    /// The most recent `max` games (nil = the whole history) as one multi-game PGN
    /// string. `knownLinks` are games already in the library (their fingerprints),
    /// so worldchess.com's per-game PGN requests are skipped for them.
    /// `knownLinks` are game links already in the library (lowercased, no trailing
    /// slash). With `stopAtKnown`, a refresh: chess.com stops after the first month
    /// that brought nothing new, worldchess.com after such a page; lichess asks only
    /// for games created after `since`.
    static func fetchPGN(site: Site, identifier raw: String, max: Int?, knownLinks: Set<String> = [],
                         stopAtKnown: Bool = false, since: Date? = nil,
                         progress: @escaping Progress = { _ in }) async throws -> String {
        let identifier = raw.trimmingCharacters(in: .whitespaces)
        guard !identifier.isEmpty else { throw FetchError(message: "Enter your \(site.identifierLabel) in Settings first.") }
        switch site {
        case .chesscom: return try await chesscom(identifier, max: max, knownLinks: knownLinks, stopAtKnown: stopAtKnown, progress: progress)
        case .lichess: return try await lichess(identifier, max: max, since: stopAtKnown ? since : nil, progress: progress)
        case .worldchess: return try await worldchess(identifier, max: max, knownLinks: knownLinks, stopAtKnown: stopAtKnown,
                                                     since: stopAtKnown ? since : nil, progress: progress)
        }
    }

    /// One line about an identity on a site, for the Profile settings: exists, and what it holds.
    static func verify(site: Site, identifier raw: String) async throws -> String {
        let identifier = raw.trimmingCharacters(in: .whitespaces)
        guard !identifier.isEmpty else { throw FetchError(message: "Enter your \(site.identifierLabel) first.") }
        switch site {
        case .chesscom:
            let outcome = try await get(URL(string: "https://api.chess.com/pub/player/\(identifier.lowercased())/games/archives")!,
                                        accept: "application/json", site: .chesscom)
            guard case .ok(let data, _) = outcome else { throw FetchError(message: "chess.com has no player “\(identifier)”.") }
            let months = try decode(Archives.self, from: data, site: .chesscom).archives
            let span = months.isEmpty ? "no games" : "games in \(months.count) month\(months.count == 1 ? "" : "s"), latest \(months.last.map { String($0.suffix(7)).replacingOccurrences(of: "/", with: "-") } ?? "")"
            return "chess.com: \(identifier) exists, \(span)."
        case .lichess:
            let outcome = try await get(URL(string: "https://lichess.org/api/user/\(identifier)")!, accept: "application/json", site: .lichess)
            guard case .ok(let data, _) = outcome else {
                throw FetchError(message: "lichess shows no user “\(identifier)” (a new account is hidden until its email is confirmed).")
            }
            struct User: Decodable { struct Perf: Decodable { let games: Int?; let rating: Int? }; let username: String?; let perfs: [String: Perf]? }
            let u = try decode(User.self, from: data, site: .lichess)
            if let r = u.perfs?["rapid"] { return "lichess: \(u.username ?? identifier) exists, rapid \(r.rating.map(String.init) ?? "–"), \(r.games ?? 0) rapid games." }
            return "lichess: \(u.username ?? identifier) exists, no rapid games yet."
        case .worldchess:
            let p = try await worldchessResolve(identifier, progress: { _ in })
            let name = [p.firstName, p.lastName].compactMap { $0 }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            return "worldchess.com: \(p.username ?? identifier) is player \(p.id)\(name.isEmpty ? "" : " (\(name))"), games visible."
        }
    }

    static func normalizedLink(_ link: String) -> String {
        link.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    // MARK: chess.com — archive index → monthly JSON (newest months first)

    private struct Archives: Decodable { let archives: [String] }
    struct ChesscomMonth: Decodable {
        struct Game: Decodable {
            let pgn: String?; let rules: String?; let url: String?
            let timeClass: String?
            enum CodingKeys: String, CodingKey { case pgn, rules, url, timeClass = "time_class" }
        }
        let games: [Game]
    }

    private static func chesscom(_ user: String, max: Int?, knownLinks: Set<String>, stopAtKnown: Bool,
                                 progress: @escaping Progress) async throws -> String {
        let lower = user.lowercased()
        guard case .ok(let data, _) = try await get(URL(string: "https://api.chess.com/pub/player/\(lower)/games/archives")!,
                                                 accept: "application/json", site: .chesscom, progress: progress) else {
            throw FetchError(message: "chess.com has no player \"\(user)\".")
        }
        let archives = try decode(Archives.self, from: data, site: .chesscom).archives
        var pgns: [String] = []
        let months = Array(archives.reversed())
        for (i, monthURL) in months.enumerated() {
            try Task.checkCancellation()
            guard let url = URL(string: monthURL) else { continue }
            await progress("chess.com — month \(i + 1) of \(months.count), \(pgns.count.formatted()) games so far…")
            let outcome = try await get(url, accept: "application/json", site: .chesscom,
                                        etag: stopAtKnown ? etags[url.absoluteString] : nil, progress: progress)
            if case .unchanged = outcome { break }           // 304: the month is as we last saw it
            guard case .ok(let data, let tag) = outcome else { continue }
            let month = try decode(ChesscomMonth.self, from: data, site: .chesscom)
            let fresh = chesscomPGNs(month, knownLinks: knownLinks)
            pgns.append(contentsOf: fresh)
            let truncated = max.map { pgns.count > $0 } ?? false
            // Remember the month's ETag only when every game in it was taken: a 304 next
            // time then really means "nothing new", never "the games the cap dropped".
            if stopAtKnown, !truncated, let tag { etags[url.absoluteString] = tag }
            if stopAtKnown, fresh.isEmpty, !month.games.isEmpty { break }
            if let max, pgns.count >= max { break }
        }
        if let max { pgns = Array(pgns.prefix(max)) }
        return pgns.joined(separator: "\n\n")
    }

    /// Newest first; rapid only (the archive's own `time_class`), and variants
    /// (chess960, bughouse, …) are left out, as the backend does.
    static func chesscomPGNs(_ month: ChesscomMonth, knownLinks: Set<String> = []) -> [String] {
        month.games.reversed().compactMap { g in
            guard (g.rules ?? "chess") == "chess", (g.timeClass ?? AppConfig.timeClass) == AppConfig.timeClass,
                  let pgn = g.pgn, !pgn.isEmpty else { return nil }
            if let url = g.url, knownLinks.contains(normalizedLink(url)) { return nil }
            return pgn
        }
    }

    // MARK: lichess — one streamed export

    private static func lichess(_ user: String, max: Int?, since: Date?, progress: @escaping Progress) async throws -> String {
        var comps = URLComponents(string: "https://lichess.org/api/games/user/\(user)")!
        var items: [URLQueryItem] = [
            .init(name: "clocks", value: "true"),
            .init(name: "evals", value: "false"),
            .init(name: "opening", value: "true"),
            .init(name: "finished", value: "true"),
            .init(name: "perfType", value: AppConfig.timeClass),
        ]
        if let max { items.append(.init(name: "max", value: String(max))) }
        if let since { items.append(.init(name: "since", value: String(Int64(since.timeIntervalSince1970 * 1000) + 1))) }
        comps.queryItems = items
        await progress(max == nil ? "lichess — downloading your whole history (about 20 games a second)…" : "lichess — downloading…")
        let lichessOutcome = try await get(comps.url!, accept: "application/x-chess-pgn", site: .lichess, progress: progress)
        guard case .ok(let data, _) = lichessOutcome else {
            throw FetchError(message: "lichess shows no user \"\(user)\" (a new account is hidden until its email is confirmed).")
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: worldchess.com — paged listing, one PGN request per game

    struct WorldchessPage: Decodable {
        struct Profile: Decodable {
            let playerId: Int?
            let firstName: String?
            let lastName: String?
            enum CodingKeys: String, CodingKey { case playerId = "player_id", firstName = "first_name", lastName = "last_name" }
        }
        struct Entry: Decodable {
            let boardUid: String?
            let finishedAt: String?
            let result: Int?
            let whiteElo: Int?
            let blackElo: Int?
            let openingName: String?
            let timeControlName: String?
            let ratingType: String?
            let whitePlayerProfile: Profile?
            let blackPlayerProfile: Profile?
            enum CodingKeys: String, CodingKey {
                case boardUid = "board_uid", finishedAt = "finished_at", result
                case whiteElo = "white_elo", blackElo = "black_elo", openingName = "opening_name"
                case timeControlName = "time_control_name", ratingType = "rating_type"
                case whitePlayerProfile = "white_player_profile", blackPlayerProfile = "black_player_profile"
            }
        }
        let count: Int?
        let next: String?
        let results: [Entry]?
    }

    static let worldchessAPI = "https://api.worldchess.com/api"
    static func worldchessGameURL(_ uid: String) -> String { "https://worldchess.com/game/\(uid)" }

    /// The profile route: numeric id, username, names, and whether the games are hidden.
    struct WorldchessProfile: Decodable {
        let id: Int
        let username: String?
        let firstName: String?
        let lastName: String?
        let gamesHidden: Bool?
        enum CodingKeys: String, CodingKey { case id, username, firstName = "first_name", lastName = "last_name", gamesHidden = "games_hidden" }
    }

    /// worldchess.com's `{"detail": …, "code": …}` error body.
    private struct WorldchessError: Decodable { let detail: String?; let code: String? }

    static let worldchessHiddenMessage = "worldchess.com: this player has hidden their games (“Show my games to others” is off in Edit profile → Permissions). Only they can switch it on."

    /// A username (the @name in the profile URL) or a numeric id → the numeric id
    /// every other route needs. Says up front when the games are hidden.
    static func worldchessResolve(_ identifier: String, progress: @escaping Progress) async throws -> WorldchessProfile {
        let cleaned = identifier.trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
        guard !cleaned.isEmpty, cleaned.allSatisfy({ $0.isLetter || $0.isNumber || "_.-".contains($0) }) else {
            throw FetchError(message: "worldchess.com: enter your username (the @name in your profile URL) or numeric player id.")
        }
        guard case .ok(let data, _) = try await get(URL(string: "\(worldchessAPI)/gaming/players/\(cleaned)")!, accept: "*/*", site: .worldchess, progress: progress) else {
            throw FetchError(message: "worldchess.com has no player “\(cleaned)”.")
        }
        let profile = try decode(WorldchessProfile.self, from: data, site: .worldchess)
        if profile.gamesHidden == true { throw FetchError(message: worldchessHiddenMessage) }
        return profile
    }

    private static func worldchess(_ idText: String, max: Int?, knownLinks: Set<String>, stopAtKnown: Bool, since: Date?,
                                   progress: @escaping Progress) async throws -> String {
        await progress("worldchess.com — looking up \(idText)…")
        let playerId = try await worldchessResolve(idText, progress: progress).id
        let pageSize = 50
        var offset = 0
        var pgns: [String] = []
        var seen = 0
        var skipped = 0
        pages: while true {
            let fetchedBefore = pgns.count
            let url = URL(string: "\(worldchessAPI)/gaming/players/\(playerId)/games?limit=\(pageSize)&offset=\(offset)")!
            let outcome: Outcome
            do {
                outcome = try await get(url, accept: "application/json", site: .worldchess, progress: progress)
            } catch let e as FetchError where e.message.contains("HTTP 403") {
                throw FetchError(message: worldchessHiddenMessage)
            }
            guard case .ok(let data, _) = outcome else {
                throw FetchError(message: "worldchess.com has no player with id \(playerId).")
            }
            let page = try decode(WorldchessPage.self, from: data, site: .worldchess)
            let entries = page.results ?? []
            for entry in entries {
                try Task.checkCancellation()
                guard let uid = entry.boardUid, entry.finishedAt != nil else { continue }
                // The listing names the class ("Rapid 10+10"): skip the PGN request for the rest.
                if let name = entry.timeControlName?.lowercased(), !name.isEmpty, !name.hasPrefix(AppConfig.timeClass) { continue }
                seen += 1
                if knownLinks.contains(normalizedLink(worldchessGameURL(uid))) { skipped += 1; continue }
                await progress("worldchess.com — game \(seen.formatted())\(page.count.map { " of \($0.formatted())" } ?? ""), \(pgns.count.formatted()) fetched, \(skipped.formatted()) already here…")
                let pgnURL = URL(string: "\(worldchessAPI)/online/gaming/\(uid)/pgn/")!
                // worldchess answers 406 to a PGN-specific Accept; it wants */* (as the backend sends).
                if let pgnOutcome = try? await get(pgnURL, accept: "*/*", site: .worldchess, progress: progress), case .ok(let pgnData, _) = pgnOutcome {
                    let raw = String(decoding: pgnData, as: UTF8.self)
                    if raw.contains("[Event ") || raw.contains("1.") {
                        pgns.append(worldchessPGN(entry: entry, pgn: raw, me: playerId))
                    }
                }
                if let max, pgns.count >= max { break pages }
                try await Task.sleep(for: .seconds(worldchessPGNPause))
            }
            guard page.next != nil, !entries.isEmpty else { break }
            // Refresh: stop once the page reaches games older than the newest stored one (an
            // hour's margin), the backend's rule — a page of skipped games cannot hide a new one.
            if stopAtKnown, worldchessReachedKnown(entries, since: since) { break }
            if stopAtKnown, since == nil, pgns.count == fetchedBefore, skipped > 0 { break }
            offset += entries.count
        }
        return pgns.joined(separator: "\n\n")
    }

    /// True when the page's oldest finish time is before `since` minus one hour.
    static func worldchessReachedKnown(_ entries: [WorldchessPage.Entry], since: Date?) -> Bool {
        guard let since else { return false }
        let times = entries.compactMap { $0.finishedAt.flatMap(worldchessDate) }
        guard let oldest = times.min() else { return false }
        return oldest <= since.addingTimeInterval(-3600)
    }

    static func worldchessDate(_ iso: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: iso) ?? ISO8601DateFormatter.plain.date(from: iso)
    }

    /// The listing carries the metadata, the PGN the moves: rewrite / add the tags
    /// so the game reads like any other — names (yours is `me`, see `worldchessName`),
    /// ratings, result, date, opening, and a `Link` for dedup and "open on site".
    static func worldchessPGN(entry: WorldchessPage.Entry, pgn: String, me: Int) -> String {
        var fields = PGN.headers(pgn).fields
        let white = worldchessName(entry.whitePlayerProfile, me: me)
        let black = worldchessName(entry.blackPlayerProfile, me: me)
        fields["White"] = white
        fields["Black"] = black
        fields["Site"] = "worldchess.com"
        if let uid = entry.boardUid { fields["Link"] = worldchessGameURL(uid) }
        if fields["Result"] == nil || fields["Result"] == "*" {
            if let r = entry.result { fields["Result"] = [1: "1-0", 2: "1/2-1/2", 3: "0-1"][r] ?? "*" }
        }
        if let e = entry.whiteElo { fields["WhiteElo"] = String(e) }
        if let e = entry.blackElo { fields["BlackElo"] = String(e) }
        if let o = entry.openingName, !o.isEmpty, fields["Opening"] == nil { fields["Opening"] = o }
        if let tc = entry.timeControlName, !tc.isEmpty { fields["Event"] = fields["Event"].map { "\($0) · \(tc)" } ?? "worldchess.com \(tc)" }
        if fields["Date"] == nil, let iso = entry.finishedAt {
            if let d = worldchessDate(iso) {
                let df = DateFormatter()
                df.locale = Locale(identifier: "en_US_POSIX")
                df.timeZone = TimeZone(identifier: "UTC")
                df.dateFormat = "yyyy.MM.dd"
                fields["Date"] = df.string(from: d)
                df.dateFormat = "HH:mm:ss"
                fields["UTCTime"] = df.string(from: d)
            }
        }
        let order = ["Event", "Site", "Date", "Round", "White", "Black", "Result"]
        var out = ""
        for k in order { if let v = fields[k] { out += "[\(k) \"\(v)\"]\n" } }
        for k in fields.keys.sorted() where !order.contains(k) { out += "[\(k) \"\(fields[k]!)\"]\n" }
        return out + "\n" + PGN.stripHeaders(pgn).trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// Who you are in a worldchess PGN, so side detection works without a username.
    static let worldchessMe = "me (worldchess)"

    /// The backend's `opponent_label`: full name when it has a space, else name + id.
    static func worldchessName(_ p: WorldchessPage.Profile?, me: Int) -> String {
        guard let p else { return "worldchess" }
        if p.playerId == me { return AppConfig.identity.displayName }
        let name = [p.firstName, p.lastName].compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
            .replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "\\", with: "")
        if name.contains(" ") { return name }
        return "\(name.isEmpty ? "worldchess" : name) #\(p.playerId ?? 0)"
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data, site: Site) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw FetchError(message: "\(site.rawValue) sent something that is not JSON (an outage page?). Try again later.") }
    }
}
