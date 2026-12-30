import Foundation
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum DatabaseError: Error, LocalizedError {
    case openFailed(String)
    case executeFailed(String)
    case prepareFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let message): return "SQLite open failed: \(message)"
        case .executeFailed(let message): return "SQLite execute failed: \(message)"
        case .prepareFailed(let message): return "SQLite prepare failed: \(message)"
        }
    }
}

public final class DatabaseManager {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "io.github.akeno-yoino-myojo.sieve.database", qos: .utility)
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(path: String) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let status = sqlite3_open_v2(path, &handle, flags, nil)
        guard status == SQLITE_OK, let opened = handle else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error"
            if let handle { sqlite3_close(handle) }
            throw DatabaseError.openFailed(msg)
        }
        self.db = opened
        if path != ":memory:" {
            try execute("PRAGMA journal_mode = WAL;")
        }
        try execute("PRAGMA foreign_keys = ON;")
        try execute("PRAGMA synchronous = NORMAL;")
        try migrate()
    }

    public convenience init(url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try self.init(path: url.path)
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    private func execute(_ sql: String) throws {
        try queue.sync {
            try executeLocked(sql)
        }
    }

    private func executeLocked(_ sql: String) throws {
        guard let db else { throw DatabaseError.executeFailed("Database closed") }
        var errorMessage: UnsafeMutablePointer<CChar>?
        let status = sqlite3_exec(db, sql, nil, nil, &errorMessage)
        if status != SQLITE_OK {
            let msg = errorMessage.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(errorMessage)
            throw DatabaseError.executeFailed(msg)
        }
    }

    private func lastErrorMessageLocked() -> String {
        guard let db else { return "Database closed" }
        return String(cString: sqlite3_errmsg(db))
    }

    private func migrate() throws {
        let schema = """
        CREATE TABLE IF NOT EXISTS rules (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            pattern TEXT NOT NULL,
            include_subdomains INTEGER NOT NULL DEFAULT 1,
            is_enabled INTEGER NOT NULL DEFAULT 1,
            action TEXT NOT NULL,
            limit_mode TEXT NOT NULL,
            limit_minutes INTEGER NOT NULL,
            hourly_window_mode TEXT NOT NULL DEFAULT 'rolling60m',
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS daily_totals (
            day_key TEXT PRIMARY KEY,
            total_seconds INTEGER NOT NULL DEFAULT 0
        );

        CREATE TABLE IF NOT EXISTS daily_app_usage (
            day_key TEXT NOT NULL,
            bundle_id TEXT NOT NULL,
            app_name TEXT NOT NULL,
            seconds INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (day_key, bundle_id)
        );

        CREATE TABLE IF NOT EXISTS daily_site_usage (
            day_key TEXT NOT NULL,
            site_key TEXT NOT NULL,
            display_name TEXT NOT NULL,
            seconds INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (day_key, site_key)
        );

        CREATE TABLE IF NOT EXISTS rule_daily_usage (
            day_key TEXT NOT NULL,
            rule_id TEXT NOT NULL,
            seconds INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (day_key, rule_id)
        );

        CREATE TABLE IF NOT EXISTS rule_minute_buckets (
            rule_id TEXT NOT NULL,
            minute_epoch INTEGER NOT NULL,
            seconds INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (rule_id, minute_epoch)
        );

        CREATE INDEX IF NOT EXISTS idx_rule_minute_epoch
            ON rule_minute_buckets (minute_epoch);

        CREATE TABLE IF NOT EXISTS temporary_overrides (
            id TEXT PRIMARY KEY,
            rule_id TEXT,
            expires_at REAL NOT NULL,
            created_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS kv_settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        """
        try execute(schema)
    }

    // MARK: - Settings

    public func loadSettings() -> AppSettings {
        queue.sync {
            guard let db else { return AppSettings() }
            let sql = "SELECT value FROM kv_settings WHERE key = 'app_settings' LIMIT 1;"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_ROW,
                  let cStr = sqlite3_column_text(stmt, 0) else {
                return AppSettings()
            }
            let json = String(cString: cStr)
            guard let data = json.data(using: .utf8),
                  var settings = try? decoder.decode(AppSettings.self, from: data) else {
                return AppSettings()
            }
            settings.clamp()
            return settings
        }
    }

    public func saveSettings(_ settings: AppSettings) throws {
        var clamped = settings
        clamped.clamp()
        let data = try encoder.encode(clamped)
        guard let json = String(data: data, encoding: .utf8) else { return }

        try queue.sync {
            guard let db else { return }
            let sql = """
            INSERT INTO kv_settings (key, value) VALUES ('app_settings', ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(lastErrorMessageLocked())
            }
            sqlite3_bind_text(stmt, 1, json, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw DatabaseError.executeFailed(lastErrorMessageLocked())
            }
        }
    }

    // MARK: - Rules

    public func fetchRules() -> [BlockRule] {
        queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT id, name, pattern, include_subdomains, is_enabled, action,
                   limit_mode, limit_minutes, hourly_window_mode, created_at, updated_at
            FROM rules
            ORDER BY action DESC, created_at ASC;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                return []
            }
            var rules: [BlockRule] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idCStr = sqlite3_column_text(stmt, 0),
                      let id = UUID(uuidString: String(cString: idCStr)),
                      let nameCStr = sqlite3_column_text(stmt, 1),
                      let patternCStr = sqlite3_column_text(stmt, 2),
                      let actionCStr = sqlite3_column_text(stmt, 5),
                      let modeCStr = sqlite3_column_text(stmt, 6),
                      let windowCStr = sqlite3_column_text(stmt, 8) else {
                    continue
                }
                let rule = BlockRule(
                    id: id,
                    name: String(cString: nameCStr),
                    pattern: String(cString: patternCStr),
                    includeSubdomains: sqlite3_column_int(stmt, 3) != 0,
                    isEnabled: sqlite3_column_int(stmt, 4) != 0,
                    action: RuleAction(rawValue: String(cString: actionCStr)) ?? .block,
                    limitMode: LimitMode(rawValue: String(cString: modeCStr)) ?? .daily,
                    limitMinutes: Int(sqlite3_column_int(stmt, 7)),
                    hourlyWindowMode: HourlyWindowMode(rawValue: String(cString: windowCStr)) ?? .rolling60m,
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9)),
                    updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10))
                )
                rules.append(rule)
            }
            return rules
        }
    }

    public func upsertRule(_ rule: BlockRule) throws {
        try queue.sync {
            guard let db else { return }
            let sql = """
            INSERT INTO rules (
                id, name, pattern, include_subdomains, is_enabled, action,
                limit_mode, limit_minutes, hourly_window_mode, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                name = excluded.name,
                pattern = excluded.pattern,
                include_subdomains = excluded.include_subdomains,
                is_enabled = excluded.is_enabled,
                action = excluded.action,
                limit_mode = excluded.limit_mode,
                limit_minutes = excluded.limit_minutes,
                hourly_window_mode = excluded.hourly_window_mode,
                updated_at = excluded.updated_at;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(lastErrorMessageLocked())
            }
            sqlite3_bind_text(stmt, 1, rule.id.uuidString, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 2, rule.name, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 3, rule.pattern, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_int(stmt, 4, rule.includeSubdomains ? 1 : 0)
            sqlite3_bind_int(stmt, 5, rule.isEnabled ? 1 : 0)
            sqlite3_bind_text(stmt, 6, rule.action.rawValue, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 7, rule.limitMode.rawValue, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_int(stmt, 8, Int32(max(0, rule.limitMinutes)))
            sqlite3_bind_text(stmt, 9, rule.hourlyWindowMode.rawValue, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_double(stmt, 10, rule.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 11, rule.updatedAt.timeIntervalSince1970)

            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw DatabaseError.executeFailed(lastErrorMessageLocked())
            }
        }
    }

    public func deleteRule(id: UUID) throws {
        try queue.sync {
            guard let db else { return }
            let statements = [
                "DELETE FROM rules WHERE id = ?;",
                "DELETE FROM temporary_overrides WHERE rule_id = ?;"
            ]
            for sql in statements {
                var stmt: OpaquePointer?
                defer { sqlite3_finalize(stmt) }
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                    throw DatabaseError.prepareFailed(lastErrorMessageLocked())
                }
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    throw DatabaseError.executeFailed(lastErrorMessageLocked())
                }
            }
        }
    }

    // MARK: - Usage Tracking Increments

    public func incrementDailyTotal(dayKey: String, seconds: Int = 1) {
        queue.sync {
            guard let db else { return }
            let sql = """
            INSERT INTO daily_totals (day_key, total_seconds) VALUES (?, ?)
            ON CONFLICT(day_key) DO UPDATE SET total_seconds = total_seconds + excluded.total_seconds;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            sqlite3_bind_text(stmt, 1, dayKey, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_int(stmt, 2, Int32(seconds))
            _ = sqlite3_step(stmt)
        }
    }

    public func incrementAppUsage(dayKey: String, bundleId: String, appName: String, seconds: Int = 1) {
        queue.sync {
            guard let db else { return }
            let sql = """
            INSERT INTO daily_app_usage (day_key, bundle_id, app_name, seconds) VALUES (?, ?, ?, ?)
            ON CONFLICT(day_key, bundle_id) DO UPDATE SET
                app_name = excluded.app_name,
                seconds = seconds + excluded.seconds;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            sqlite3_bind_text(stmt, 1, dayKey, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 2, bundleId, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 3, appName, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_int(stmt, 4, Int32(seconds))
            _ = sqlite3_step(stmt)
        }
    }

    public func incrementSiteUsage(dayKey: String, siteKey: String, displayName: String, seconds: Int = 1) {
        queue.sync {
            guard let db else { return }
            let sql = """
            INSERT INTO daily_site_usage (day_key, site_key, display_name, seconds) VALUES (?, ?, ?, ?)
            ON CONFLICT(day_key, site_key) DO UPDATE SET
                display_name = excluded.display_name,
                seconds = seconds + excluded.seconds;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            sqlite3_bind_text(stmt, 1, dayKey, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 2, siteKey, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 3, displayName, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_int(stmt, 4, Int32(seconds))
            _ = sqlite3_step(stmt)
        }
    }

    public func incrementRuleUsage(dayKey: String, ruleId: UUID, minuteEpoch: Int, seconds: Int = 1) {
        queue.sync {
            guard let db else { return }
            let dailySQL = """
            INSERT INTO rule_daily_usage (day_key, rule_id, seconds) VALUES (?, ?, ?)
            ON CONFLICT(day_key, rule_id) DO UPDATE SET seconds = seconds + excluded.seconds;
            """
            var dailyStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, dailySQL, -1, &dailyStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(dailyStmt, 1, dayKey, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(dailyStmt, 2, ruleId.uuidString, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_int(dailyStmt, 3, Int32(seconds))
                _ = sqlite3_step(dailyStmt)
            }
            sqlite3_finalize(dailyStmt)

            let bucketSQL = """
            INSERT INTO rule_minute_buckets (rule_id, minute_epoch, seconds) VALUES (?, ?, ?)
            ON CONFLICT(rule_id, minute_epoch) DO UPDATE SET seconds = seconds + excluded.seconds;
            """
            var bucketStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, bucketSQL, -1, &bucketStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(bucketStmt, 1, ruleId.uuidString, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_int64(bucketStmt, 2, Int64(minuteEpoch))
                sqlite3_bind_int(bucketStmt, 3, Int32(seconds))
                _ = sqlite3_step(bucketStmt)
            }
            sqlite3_finalize(bucketStmt)
        }
    }

    public func pruneOldMinuteBuckets(olderThanMinuteEpoch minEpoch: Int) {
        queue.sync {
            guard let db else { return }
            let sql = "DELETE FROM rule_minute_buckets WHERE minute_epoch < ?;"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            sqlite3_bind_int64(stmt, 1, Int64(minEpoch))
            _ = sqlite3_step(stmt)
        }
    }

    // MARK: - Usage Queries

    public func fetchDailyTotal(dayKey: String) -> Int {
        queue.sync {
            guard let db else { return 0 }
            let sql = "SELECT total_seconds FROM daily_totals WHERE day_key = ? LIMIT 1;"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }
            sqlite3_bind_text(stmt, 1, dayKey, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
            return Int(sqlite3_column_int(stmt, 0))
        }
    }

    public func fetchDailyTotals(dayKeys: [String]) -> [String: Int] {
        guard !dayKeys.isEmpty else { return [:] }
        return queue.sync {
            guard let db else { return [:] }
            let placeholders = Array(repeating: "?", count: dayKeys.count).joined(separator: ",")
            let sql = "SELECT day_key, total_seconds FROM daily_totals WHERE day_key IN (\(placeholders));"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [:] }
            for (idx, key) in dayKeys.enumerated() {
                sqlite3_bind_text(stmt, Int32(idx + 1), key, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            }
            var result: [String: Int] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0) {
                    result[String(cString: cStr)] = Int(sqlite3_column_int(stmt, 1))
                }
            }
            return result
        }
    }

    public func fetchAppUsage(dayKey: String, limit: Int = 50) -> [AppUsageRecord] {
        queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT day_key, bundle_id, app_name, seconds
            FROM daily_app_usage
            WHERE day_key = ?
            ORDER BY seconds DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(stmt, 1, dayKey, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_int(stmt, 2, Int32(limit))
            var records: [AppUsageRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let dayCStr = sqlite3_column_text(stmt, 0),
                      let bundleCStr = sqlite3_column_text(stmt, 1),
                      let nameCStr = sqlite3_column_text(stmt, 2) else { continue }
                records.append(AppUsageRecord(
                    dayKey: String(cString: dayCStr),
                    bundleId: String(cString: bundleCStr),
                    appName: String(cString: nameCStr),
                    seconds: Int(sqlite3_column_int(stmt, 3))
                ))
            }
            return records
        }
    }

    public func fetchSiteUsage(dayKey: String, limit: Int = 50) -> [SiteUsageRecord] {
        queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT day_key, site_key, display_name, seconds
            FROM daily_site_usage
            WHERE day_key = ?
            ORDER BY seconds DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(stmt, 1, dayKey, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_int(stmt, 2, Int32(limit))
            var records: [SiteUsageRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let dayCStr = sqlite3_column_text(stmt, 0),
                      let siteCStr = sqlite3_column_text(stmt, 1),
                      let nameCStr = sqlite3_column_text(stmt, 2) else { continue }
                records.append(SiteUsageRecord(
                    dayKey: String(cString: dayCStr),
                    siteKey: String(cString: siteCStr),
                    displayName: String(cString: nameCStr),
                    seconds: Int(sqlite3_column_int(stmt, 3))
                ))
            }
            return records
        }
    }

    public func fetchRuleDailySeconds(dayKey: String, ruleId: UUID) -> Int {
        queue.sync {
            guard let db else { return 0 }
            let sql = "SELECT seconds FROM rule_daily_usage WHERE day_key = ? AND rule_id = ? LIMIT 1;"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }
            sqlite3_bind_text(stmt, 1, dayKey, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 2, ruleId.uuidString, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
            return Int(sqlite3_column_int(stmt, 0))
        }
    }

    public func fetchAllRuleDailySeconds(dayKey: String) -> [UUID: Int] {
        queue.sync {
            guard let db else { return [:] }
            let sql = "SELECT rule_id, seconds FROM rule_daily_usage WHERE day_key = ?;"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [:] }
            sqlite3_bind_text(stmt, 1, dayKey, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            var result: [UUID: Int] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0),
                   let id = UUID(uuidString: String(cString: cStr)) {
                    result[id] = Int(sqlite3_column_int(stmt, 1))
                }
            }
            return result
        }
    }

    public func fetchRuleMinuteBuckets(ruleId: UUID, fromMinuteEpoch: Int, toMinuteEpoch: Int) -> [RuleMinuteBucket] {
        queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT rule_id, minute_epoch, seconds
            FROM rule_minute_buckets
            WHERE rule_id = ? AND minute_epoch >= ? AND minute_epoch <= ?
            ORDER BY minute_epoch ASC;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(stmt, 1, ruleId.uuidString, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_int64(stmt, 2, Int64(fromMinuteEpoch))
            sqlite3_bind_int64(stmt, 3, Int64(toMinuteEpoch))
            var result: [RuleMinuteBucket] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                result.append(RuleMinuteBucket(
                    ruleId: ruleId,
                    minuteEpoch: Int(sqlite3_column_int64(stmt, 1)),
                    seconds: Int(sqlite3_column_int(stmt, 2))
                ))
            }
            return result
        }
    }

    public func fetchRecentMinuteBucketsGrouped(fromMinuteEpoch: Int, toMinuteEpoch: Int) -> [UUID: [RuleMinuteBucket]] {
        queue.sync {
            guard let db else { return [:] }
            let sql = """
            SELECT rule_id, minute_epoch, seconds
            FROM rule_minute_buckets
            WHERE minute_epoch >= ? AND minute_epoch <= ?
            ORDER BY minute_epoch ASC;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [:] }
            sqlite3_bind_int64(stmt, 1, Int64(fromMinuteEpoch))
            sqlite3_bind_int64(stmt, 2, Int64(toMinuteEpoch))
            var result: [UUID: [RuleMinuteBucket]] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idCStr = sqlite3_column_text(stmt, 0),
                      let id = UUID(uuidString: String(cString: idCStr)) else { continue }
                let bucket = RuleMinuteBucket(
                    ruleId: id,
                    minuteEpoch: Int(sqlite3_column_int64(stmt, 1)),
                    seconds: Int(sqlite3_column_int(stmt, 2))
                )
                result[id, default: []].append(bucket)
            }
            return result
        }
    }

    // MARK: - Temporary Overrides

    public func saveOverride(_ override: TemporaryOverride) throws {
        try queue.sync {
            guard let db else { return }
            let sql = """
            INSERT INTO temporary_overrides (id, rule_id, expires_at, created_at)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                rule_id = excluded.rule_id,
                expires_at = excluded.expires_at;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(lastErrorMessageLocked())
            }
            sqlite3_bind_text(stmt, 1, override.id.uuidString, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            if let ruleId = override.ruleId {
                sqlite3_bind_text(stmt, 2, ruleId.uuidString, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            } else {
                sqlite3_bind_null(stmt, 2)
            }
            sqlite3_bind_double(stmt, 3, override.expiresAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 4, override.createdAt.timeIntervalSince1970)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw DatabaseError.executeFailed(lastErrorMessageLocked())
            }
        }
    }

    public func fetchActiveOverrides(now: Date = Date()) -> [TemporaryOverride] {
        queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT id, rule_id, expires_at, created_at
            FROM temporary_overrides
            WHERE expires_at > ?
            ORDER BY expires_at DESC;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_double(stmt, 1, now.timeIntervalSince1970)
            var result: [TemporaryOverride] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idCStr = sqlite3_column_text(stmt, 0),
                      let id = UUID(uuidString: String(cString: idCStr)) else { continue }
                let ruleId: UUID?
                if sqlite3_column_type(stmt, 1) == SQLITE_NULL {
                    ruleId = nil
                } else if let ruleCStr = sqlite3_column_text(stmt, 1) {
                    ruleId = UUID(uuidString: String(cString: ruleCStr))
                } else {
                    ruleId = nil
                }
                result.append(TemporaryOverride(
                    id: id,
                    ruleId: ruleId,
                    expiresAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2)),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3))
                ))
            }
            return result
        }
    }

    public func deleteOverride(id: UUID) {
        queue.sync {
            guard let db else { return }
            let sql = "DELETE FROM temporary_overrides WHERE id = ?;"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            _ = sqlite3_step(stmt)
        }
    }

    public func pruneExpiredOverrides(now: Date = Date()) {
        queue.sync {
            guard let db else { return }
            let sql = "DELETE FROM temporary_overrides WHERE expires_at <= ?;"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            sqlite3_bind_double(stmt, 1, now.timeIntervalSince1970)
            _ = sqlite3_step(stmt)
        }
    }

    // MARK: - CSV Export

    public func exportCSV() -> String {
        queue.sync {
            guard let db else { return "type,day_key,identifier,name,seconds\n" }
            var lines = ["type,day_key,identifier,name,seconds"]

            func escape(_ value: String) -> String {
                let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
                if escaped.contains(",") || escaped.contains("\"") || escaped.contains("\n") {
                    return "\"\(escaped)\""
                }
                return escaped
            }

            func appendRows(sql: String, mapper: (OpaquePointer) -> String?) {
                var stmt: OpaquePointer?
                defer { sqlite3_finalize(stmt) }
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let line = mapper(stmt) {
                        lines.append(line)
                    }
                }
            }

            appendRows(sql: "SELECT day_key, total_seconds FROM daily_totals ORDER BY day_key DESC;") { stmt in
                guard let day = sqlite3_column_text(stmt, 0) else { return nil }
                return "pc_total,\(escape(String(cString: day))),pc,PC合計,\(sqlite3_column_int(stmt, 1))"
            }

            appendRows(sql: "SELECT day_key, bundle_id, app_name, seconds FROM daily_app_usage ORDER BY day_key DESC, seconds DESC;") { stmt in
                guard let day = sqlite3_column_text(stmt, 0),
                      let bundle = sqlite3_column_text(stmt, 1),
                      let name = sqlite3_column_text(stmt, 2) else { return nil }
                return "app,\(escape(String(cString: day))),\(escape(String(cString: bundle))),\(escape(String(cString: name))),\(sqlite3_column_int(stmt, 3))"
            }

            appendRows(sql: "SELECT day_key, site_key, display_name, seconds FROM daily_site_usage ORDER BY day_key DESC, seconds DESC;") { stmt in
                guard let day = sqlite3_column_text(stmt, 0),
                      let site = sqlite3_column_text(stmt, 1),
                      let name = sqlite3_column_text(stmt, 2) else { return nil }
                return "site,\(escape(String(cString: day))),\(escape(String(cString: site))),\(escape(String(cString: name))),\(sqlite3_column_int(stmt, 3))"
            }

            return lines.joined(separator: "\n") + "\n"
        }
    }
}
